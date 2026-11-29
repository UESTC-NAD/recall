import Foundation

/// 把一份资料读成知识点。
///
/// **模型只负责提炼，绝不写题。** 它擅长的是把一段话浓缩成「这句是考点、
/// 里面这个词是关键」，不擅长写像样的干扰项 —— 判断题和选择题由 `ItemFactory`
/// 照着要点拼，规则是死的，出来的题稳定。
///
/// 审核也因此发生在**知识点**这一层：几十条，你翻得完；
/// 要是让它直接写几百道题，你根本审不动，等于没审。
enum AIExtractor {

    /// 一段材料抽一次。长材料切成几段分别抽 —— 模型一次能吐的字数有上限，
    /// 硬塞一整章的结果是后半截被截断，而截断的 JSON 是废的。
    ///
    /// **3500 降到 2000 是跟着「一条只装一件事」一起改的**：同样的字数要吐出
    /// 两三倍的条数，段不切小就会顶到回答上限。文字这条路的调用便宜，多跑几趟无所谓。
    static let chunkSize = 2000
    /// 每段最多抽几条。
    ///
    /// **这个数改过方向，别再调回去。** 原来是 8，注释写的是
    /// 「免得它为了『抽得多』把一句话拆成三条」—— 挡的是**拆太碎**。
    /// 可实测在高数教辅上，它挡出来的是反方向的毛病：两页纸上远不止 8 件要背的事，
    /// 模型于是**打包** —— 「几个常用的泰勒公式」一条里装了五个公式，
    /// 而且抄的时候还漏了一个（sin x），漏了谁也发现不了。
    ///
    /// 现在它是个**天花板，不是目标**：提示词里明说「资料上有几件事就给我几条」，
    /// 拆太碎改由「一条知识点要离开任何一道题也成立」那条规格挡。
    static let maxPerChunk = 25

    /// 抽什么。
    ///
    /// 两种材料要的东西完全不同：课件讲义要**提炼**，
    /// 带答案的题目要**原样搬运** —— 教辅作者写的干扰项和解析，
    /// 比任何模型现编的都像真的，动它一个字都是损失。
    /// 一趟抽取要用的三段话。都从 `AIStore` 来 —— 用户改过就是改过的那份。
    struct Prompts {
        var system: String
        var body: String
        /// 追加在正文最后、标成「优先级最高」的那几句。空着就是不额外要求。
        var note: String
        /// 标记的规矩。只有 `Marks` 不是 `.free` 时才发。
        var marks: String = PromptSlot.extractMarks.fallback
        /// 自查那一段。只有打开了自查才发。
        var review: String = PromptSlot.extractReview.fallback
        /// 补充的规矩。只有「两套都要」才发。
        var supplement: String = PromptSlot.extractSupplement.fallback
    }

    /// 知识点从哪儿收：只收他标的、模型自己挑、还是两个都要。
    ///
    /// 用户要求两套都留着、让他选（原话：「一套是大模型自行提取，另一套是只提取划线部分。
    /// 同时也可以两个模式都选择，即让大模型提取划线部分后，利用剩余部分进行补充」）。
    /// **书上的题三种都照收**，这个开关只管知识点。
    enum Scope: Equatable {
        /// 只收他标记过的（默认，也是他最早定的规矩）。
        case marked
        /// 模型自己挑 —— 标记不管用，跟没标一样全抽。
        case own
        /// 标记的照收，没标记的再补一些，补的带记号（`Basis.supplement`）。
        case both
    }

    /// 这一段 / 这一页资料上，他有没有标记。
    ///
    /// **标没标由软件说了算，不让模型猜**：iPad 上标的高亮在 PDF 里是一条条批注，
    /// 数得出来（`MaterialReader.marks(on:)`）。让模型自己判断「这页有没有标记」，
    /// 它判断错一次，你标的那几处就一声不响地没了 —— 而你不会逐页回去核对。
    enum Marks: Equatable {
        /// 粘贴的文字：你贴进来的就是你挑过的，照原来全抽。
        case free
        /// 这一页上**有**他标的地方（数出来的，准）。
        case some
        /// 这一页他**一处都没标**：只收题，不给知识点。
        /// 走字那条路的 PDF 也是这个 —— 有标记的 PDF 界面上不许走字（字里看不见标记）。
        case none
        /// 发的是照片，批注数不出来（纸上的记号笔只在图里）：让模型自己看。
        case look

        /// 补在规矩后面的那一句。
        ///
        /// 「两套都要」时没标记的页面不再是「只有题」—— 那一页的知识点全算补充的。
        ///
        /// - Parameter frames: 软件在这一页上框了几处、哪几处是手写（`MaterialReader.regions`）。
        ///   **数出来的事实，由代码说**：模型最大的毛病是看不准标在哪儿，
        ///   告诉它「一共几处」，它就知道漏没漏。
        func line(supplement: Bool = false, frames: [MarkRegion] = []) -> String? {
            switch self {
            case .free: return nil
            case .some:
                guard !frames.isEmpty else { return "**这一页上有他的标记。**" }
                let written = frames.indices.filter { frames[$0].kind == .handwriting }.map { String($0 + 1) }
                return "**这一页上有他的标记，软件已经用红框框出来、编了号：一共 \(frames.count) 处**"
                    + (written.isEmpty ? "。" : "，其中第 \(written.joined(separator: "、")) 处（虚线框）是他的手写。")
            case .none:
                return supplement
                    ? "**这一页他一处都没标记** —— 这一页的知识点全是补充的。"
                    : "**这一页他一处都没标记** —— 结果里只有题，没有知识点。"
            case .look:
                return supplement
                    ? "这一页有没有标记，看图：荧光笔、下划线、圈、手写都算。"
                    : "这一页有没有标记，看图：荧光笔、下划线、圈、手写都算。一处都没有的话，结果里只有题。"
            }
        }

        /// 一页图的标记状况 → 发给模型时的那一种。
        init(page marked: Bool?) {
            switch marked {
            case true?: self = .some
            case false?: self = .none
            case nil: self = .look
            }
        }
    }

    /// 一趟抽取的结果：待审条目 + **整趟层面的话**。
    ///
    /// 整趟的话不能塞进某一条待审里 —— 试过，得造一个假的知识点来装它，
    /// 而那东西在界面上长得跟真知识点一模一样，**能被「收下」**，
    /// 一按就往题库里塞了条垃圾。宁可多一个字段。
    struct Outcome {
        var pending: [Pending] = []
        var problems: [String] = []
    }

    struct Progress {
        var done: Int
        var total: Int
        var found: Int
    }

    /// 抽。返回的是待审队列里的条目 —— **不进题库**。
    static func extract(
        text: String,
        subject: String,
        chapter: String,
        prompts: Prompts,
        provider: AIProvider,
        origin: String,
        /// 整份资料有没有标记。粘贴的文字是 `.free`；走字的 PDF 只可能是 `.none`。
        marks: Marks = .free,
        /// 知识点从哪儿收。`.own` 等于不管标记。
        scope: Scope = .marked,
        /// 抽完每一段再自查一遍（多一趟调用）。
        review: Bool = false,
        /// 只有探针用：不想让它去翻钥匙串的时候，从这儿把 key 递进来。
        key: String? = nil,
        onProgress: @MainActor @escaping (Progress) -> Void
    ) async throws -> Outcome {
        let chunks = split(text)
        let effective = scope == .own ? Marks.free : marks
        var checked = Checked()
        let batch = UUID()
        var replies: [String] = []
        var trouble = Trouble()

        for (index, chunk) in chunks.enumerated() {
            await onProgress(Progress(done: index, total: chunks.count, found: replies.count))
            let user = userPrompt(prompts, chunk: chunk, subject: subject, chapter: chapter, marks: effective,
                                  supplement: scope == .both)
            do {
                let first = try await retryingEmpty {
                    try await AIClient.complete(
                        provider,
                        system: prompts.system,
                        user: user,
                        // **保底 8000**，哪怕设置里的回答上限更低：JSON 截一半，
                        // 这一趟花的钱就全打水漂了。跟「坏的那条跳过、别整批全丢」是同一条。
                        answerFloor: 8000,
                        key: key
                    )
                }
                replies.append(review
                    ? await checked.run(first, user: user, prompts: prompts, provider: provider,
                                        images: [], batch: index + 1, key: key)
                    : first)
            } catch {
                trouble.note(error, batch: index + 1, size: "\(chunk.count) 字")
            }
        }
        try trouble.throwIfNothingCameBack(replies)
        var result = landed(replies, subject: subject, chapter: chapter, batch: batch, origin: origin)
        checked.report(into: &result)
        stamp(&result, marks: effective != .free)
        result.problems += trouble.lines
        await onProgress(Progress(done: chunks.count, total: chunks.count, found: result.pending.count))
        return result
    }

    /// 发一趟，**空回复重试一次**。
    ///
    /// 「模型只顾着想，正文一个字都没说」是个**碰运气**的坏 —— 同样的一张图，
    /// 这次想三万字把额度用光，下次可能想一万字就够了。实测发三张连着的教辅图，
    /// 有一张栽了，重发就好了。
    ///
    /// **只对空回复重试。** 钥匙不对、余额不够、模型名写错，重试一百遍也是一样的，
    /// 纯属多花一份钱 —— 那些错该原样冒出去。
    private static func retryingEmpty(_ send: () async throws -> String) async throws -> String {
        do {
            return try await send()
        } catch AIClient.Failure.empty {
            return try await send()
        }
    }

    /// 按标记收的那几趟，没写来源的知识点就是「他标的」。
    ///
    /// 模型只在补充的、手写的那几条上写 `from`（提示词里就是这么要的），
    /// 剩下的按标记收进来，就是他标的。**只有一个名字的不算** —— 那是题的归档标签，
    /// 不是他标的东西。
    private static func stamp(_ result: inout Outcome, marks: Bool) {
        guard marks else { return }
        for index in result.pending.indices where result.pending[index].atom.basis == nil {
            let atom = result.pending[index].atom
            if !atom.points.isEmpty || atom.formula != nil { result.pending[index].atom.basis = .marked }
        }
    }

    /// 自查的账：每一页补了什么、拿掉了什么。
    ///
    /// **自查栽了不许连累第一遍**：第二趟报错、读不出来，一律照用第一遍的结果，
    /// 只记一句「第 n 批没查成」。第一遍那一趟的钱已经花了，东西不能因为第二趟丢。
    struct Checked {
        private(set) var added: [String] = []
        private(set) var removed: [String] = []
        private(set) var failed: [Int] = []

        mutating func run(_ first: String, user: String, prompts: Prompts, provider: AIProvider,
                          images: [ImageEncoder.Encoded], batch: Int, key: String?) async -> String {
            // 第一遍读都读不出来，没什么可对的 —— 照原样交给 `landed`，它会报。
            guard let raw = try? AIClient.extractJSON(first),
                  let firstData = AIClient.isWellFormed(raw) ? raw : AIClient.salvage(raw)
            else { return first }
            let firstText = String(decoding: firstData, as: UTF8.self)
            do {
                let reply = try await retryingEmpty {
                    try await AIClient.complete(
                        provider, system: prompts.system,
                        user: user + "\n\n" + prompts.review.trimmed + "\n\n# 第一遍的结果\n\n" + firstText,
                        images: images, answerFloor: 8000, key: key)
                }
                guard let fix = try? AIClient.extractJSON(reply),
                      let fixData = AIClient.isWellFormed(fix) ? fix : AIClient.salvage(fix),
                      let change = AIReview.merge(firstData, correction: fixData)
                else { failed.append(batch); return firstText }
                added += change.added
                removed += change.removed
                return String(decoding: change.merged, as: UTF8.self)
            } catch {
                failed.append(batch)
                return firstText
            }
        }

        /// 补进来的那几条，在待审里当面说一句；拿掉的一条条报名字。
        func report(into result: inout Outcome) {
            let addedSet = Set(added)
            for index in result.pending.indices where addedSet.contains(result.pending[index].atom.title) {
                result.pending[index].problems.append("自查补进来的 —— 第一遍漏了这条")
            }
            if !added.isEmpty || !removed.isEmpty {
                var line = "自查补了 \(added.count) 条、拿掉了 \(removed.count) 条"
                if !removed.isEmpty {
                    line += "。拿掉的是（它认为不该收；带着原题的只拿掉了知识点，题还在）："
                        + removed.joined(separator: "、")
                }
                result.problems.append(line)
            }
            if !failed.isEmpty {
                result.problems.append("第 \(failed.map(String.init).joined(separator: "、")) 批的自查没做成，用的是第一遍的结果")
            }
        }
    }

    /// 一趟里某几批栽了的账。
    ///
    /// **一批栽了不许把前面几批的成果一起扔掉。** 十几页的一趟，第四页撞上一个
    /// 「模型什么都没说」，原来的写法是整个 `throw` 出去 —— 前三页抽好的东西
    /// 连同那几页的钱一起没了。这跟「坏的那条跳过，别整批全丢」是同一条铁律，
    /// 只是层次高一级。
    struct Trouble {
        private(set) var lines: [String] = []
        private var first: Error?

        mutating func note(_ error: Error, batch: Int, size: String) {
            if first == nil { first = error }
            lines.append("第 \(batch) 批（\(size)）没抽成：\(error.localizedDescription)")
        }

        /// **全军覆没才整趟失败。** 那多半是 key、地址、模型名不对 ——
        /// 这种时候把服务商那句原话原样抛出去，比在待审里摆十条一模一样的抱怨有用。
        func throwIfNothingCameBack(_ replies: [String]) throws {
            if replies.isEmpty, let first { throw first }
        }
    }

    /// 直接把图发给模型，跳过本地识别。
    ///
    /// 什么时候该走这条：**公式、表格、手写、排版复杂的版面** ——
    /// 本地识别只认字不认结构，一个分式会被拍扁成一行乱码。
    /// 代价是慢和贵，所以默认还是本地识别，这条留给它啃不动的。
    ///
    /// 一次发几张。
    ///
    /// **2 改成 1，是实测顶到天花板改的。** 用户的资料是手机拍的书，
    /// **一张图就是一个对开跨页 = 两页书**；一趟发两张就是四页密密麻麻的高数。
    /// 拿他那本《高等数学 基础篇》真调过：
    ///
    /// | 一趟发几张 | 吐了多少 token（上限 18000） |
    /// |---|---|
    /// | 1 张 | 12518 |
    /// | 2 张 | **17634**，同样的两张再跑一次直接**一个字都没回来** |
    ///
    /// DeepSeek 的「思考」是不受 `budget_tokens` 管的（那个数它忽略，见
    /// 「让它想一会儿」那一节），一趟能想上三万字 —— 思考和正文共用同一个上限，
    /// 于是正文被挤没了。表现是 `AIClient.Failure.empty`，**整趟白花钱**。
    ///
    /// 改成 1 张几乎不多花钱：图的 token 总数一样（就是分几趟发的问题），
    /// 提示词那几千字每趟都命中缓存（实测 `cache_read` 3200）。
    /// 答案配对也不受影响 —— 配对是在**整趟**做完之后按题号算的（见 `landed`），
    /// 从来就不要求题和答案挤进同一次调用。
    static let pagesPerCall = 1

    static func extractFromImages(
        urls: [URL],
        subject: String,
        chapter: String,
        prompts: Prompts,
        provider: AIProvider,
        origin: String,
        /// 每张图有没有标记，跟 `urls` 一一对应（`MaterialReader.Read.marks`）。
        /// 对不上的（旧调用、少给了）按 `nil` 算 —— 让模型自己看。
        marks: [Bool?] = [],
        /// 每张图的带框版（`MaterialReader.Read.framed`）。按标记收时发它，模型自己挑时发原图。
        framed: [URL?] = [],
        /// 每张图上框了哪几处（`MaterialReader.Read.regions`）。
        regions: [[MarkRegion]] = [],
        /// 知识点从哪儿收。`.own` 等于不管标记。
        scope: Scope = .marked,
        /// 抽完每一页再自查一遍（多一趟调用）。
        review: Bool = false,
        /// 只有探针用：不想让它去翻钥匙串的时候，从这儿把 key 递进来。
        key: String? = nil,
        onProgress: @MainActor @escaping (Progress) -> Void
    ) async throws -> Outcome {
        var checked = Checked()
        /// 每页没对上的框、没说来自哪号框的页，抽完一起报。
        var missed: [String] = []
        var unattributed: [Int] = []
        // **按调用方给的顺序发，不在这儿重排。**
        //
        // 原来这儿按文件名排过一次，那是错的：每份 PDF 拆出来的页都叫
        // `页-001.jpg`，各自躺在自己的临时文件夹里。同时选「题目.pdf」和「答案.pdf」时，
        // 两个 `页-001.jpg` 在排序里**并列**，谁前谁后全看运气（Swift 的排序不保证稳定）。
        // 接着又按 `pagesPerCall` 两张两张发出去 —— 于是题和它的答案能不能凑进同一趟，
        // 也全看运气。而这恰恰是用户的用法：题在正文，答案在书后面一百多页。
        //
        // 顺序改由界面那头定死：先按文件名把**选中的文件**排好，
        // 每份文件内部的页本来就是按页码出来的（`rasterize` 补过零）。
        // 按标记收的时候，有带框版就发带框版：红框就是在告诉它「标记在这儿」。
        let sorted = scope == .own ? urls : urls.indices.map { index in
            (framed.indices.contains(index) ? framed[index] : nil) ?? urls[index]
        }
        let groups = stride(from: 0, to: sorted.count, by: pagesPerCall).map {
            Array(sorted[$0..<min($0 + pagesPerCall, sorted.count)])
        }
        // 一趟几张图里只要有一张标过，这一趟就算「有标记」；
        // 全都数得出来、全都没标，才算「没标」。现在一趟一张，这条只是防以后改回多张。
        let pageMarks: [Marks] = scope == .own
            ? Array(repeating: .free, count: groups.count)
            : stride(from: 0, to: sorted.count, by: pagesPerCall).map { start in
            let flags = (start..<min(start + pagesPerCall, sorted.count))
                .map { marks.indices.contains($0) ? marks[$0] : nil }
            if flags.contains(true) { return .some }
            if flags.allSatisfy({ $0 == false }) { return .none }
            return .look
        }
        let batch = UUID()
        var replies: [String] = []
        var trouble = Trouble()
        let vision = provider.forVision

        for (index, group) in groups.enumerated() {
            await onProgress(Progress(done: index, total: groups.count, found: replies.count))
            do {
                let encoded = try group.map { try ImageEncoder.encode($0) }
                // 一趟一张图（`pagesPerCall`），这一趟的框就是那一页的框。
                let start = index * pagesPerCall
                let frames = pagesPerCall == 1 && regions.indices.contains(start) ? regions[start] : []
                let user = userPrompt(prompts, chunk: "（资料在图片里。）",
                                      subject: subject, chapter: chapter, marks: pageMarks[index],
                                      supplement: scope == .both, frames: frames)
                let first = try await retryingEmpty {
                    try await AIClient.complete(
                        vision,
                        system: prompts.system,
                        user: user,
                        images: encoded,
                        // **保底 8000**，哪怕设置里的回答上限更低：JSON 截一半，
                        // 这一趟花的钱就全打水漂了。跟「坏的那条跳过、别整批全丢」是同一条。
                        answerFloor: 8000,
                        key: key
                    )
                }
                var reply = review
                    ? await checked.run(first, user: user, prompts: prompts, provider: vision,
                                        images: encoded, batch: index + 1, key: key)
                    : first
                // 跟软件画的框对上：哪条来自手写、哪个框一条都没对上。
                if !frames.isEmpty, scope != .own,
                   let raw = try? AIClient.extractJSON(reply),
                   let data = AIClient.isWellFormed(raw) ? raw : AIClient.salvage(raw) {
                    let match = AIReview.attribute(data, regions: frames)
                    reply = String(decoding: match.data, as: UTF8.self)
                    if match.unmarked { unattributed.append(index + 1) }
                    if !match.uncovered.isEmpty {
                        let written = match.uncovered.filter { frames[$0 - 1].kind == .handwriting }
                        missed.append("第 \(index + 1) 页第 \(match.uncovered.map(String.init).joined(separator: "、")) 处"
                                      + (written.isEmpty ? "" : "（第 \(written.map(String.init).joined(separator: "、")) 处是手写）"))
                    }
                }
                replies.append(reply)
            } catch {
                trouble.note(error, batch: index + 1, size: "\(group.count) 页")
            }
        }
        try trouble.throwIfNothingCameBack(replies)
        var result = landed(replies, subject: subject, chapter: chapter, batch: batch, origin: origin)
        checked.report(into: &result)
        // 有框的时候来源全靠框号对（`AIReview.attribute`），不再按「有没有要点」猜。
        stamp(&result, marks: scope != .own && regions.allSatisfy(\.isEmpty))
        if !missed.isEmpty {
            result.problems.append("这几处标记没有对应的知识点，可能漏了，回原页看一眼：" + missed.joined(separator: "；"))
        }
        if !unattributed.isEmpty {
            result.problems.append("第 \(unattributed.map(String.init).joined(separator: "、")) 页模型没说每条来自第几处标记，"
                                   + "这几页漏没漏、哪条来自你的手写，都没法核对")
        }
        result.problems += trouble.lines
        await onProgress(Progress(done: groups.count, total: groups.count, found: result.pending.count))
        return result
    }

    /// 把这一趟所有的回复变成待审条目。文字和图片两条路共用。
    ///
    /// **要等这一趟全部回来了再一起落地**，不能收一段落一段。
    /// 因为答案是分开抄回来的：题在教辅正文、答案在书后面一百多页，
    /// 一趟发不完，模型只能各抄各的，**配对是这儿的活**。
    /// 所以先把所有回复过一遍收齐答案表，再回头重新解析一次，把答案补进题里。
    /// 解析不花钱，来回两遍没有代价。
    private static func landed(_ replies: [String], subject: String, chapter: String,
                               batch: UUID, origin: String) -> Outcome {
        // **读不出来的必须报出来。** 原来这儿是一句 `compactMap { try? … }` ——
        // 回答被截断时切出来的是废 JSON，一声不响地消失，屏幕上一个字都没有，
        // 而那一趟的钱是花掉了的。实测撞过：两页一起发，模型顾着想，正文一个字没回来。
        var sheets: [Data] = []
        var salvaged = 0
        var unreadable = 0
        for reply in replies {
            guard let data = try? AIClient.extractJSON(reply) else { unreadable += 1; continue }
            if AIClient.isWellFormed(data) { sheets.append(data); continue }
            // 写到一半断了：把已经写完的那几条捞出来，别整段扔掉。
            if let rescued = AIClient.salvage(data) { sheets.append(rescued); salvaged += 1; continue }
            unreadable += 1
        }

        // 第一遍：只为收答案表。
        var answers: [String: Importer.AnswerSheet] = [:]
        for data in sheets {
            guard let parsed = try? Importer.parse(data) else { continue }
            answers.merge(parsed.answers) { old, _ in old }
        }

        // 第二遍：带着答案表重新解析，题上缺的答案按题号补进去。
        var result = Outcome()
        var used: Set<String> = []
        for data in sheets {
            // 走跟「导入文件」同一个解析器：宽容、一条坏的只丢一条、毛病照实报出来。
            guard let parsed = try? Importer.parse(data, answers: answers) else { continue }
            used.formUnion(parsed.usedAnswers)
            // 整页都是答案的那几趟，一条知识点都没有 —— 报出来的话归到整趟名下。
            if parsed.atoms.isEmpty {
                result.problems += parsed.problems
                continue
            }
            result.pending += parsed.atoms.map { atom in
                var fixed = atom
                // 科目和章节由界面说了算，不听模型的 —— 它经常自作主张改个名字，
                // 名字一变就认不出是老朋友，进度就断了。
                fixed.subject = subject
                fixed.chapter = chapter
                return Pending(
                    atom: fixed,
                    items: parsed.items.filter { $0.atomID == atom.id },
                    batch: batch,
                    origin: origin,
                    problems: parsed.problems.filter { $0.hasPrefix(atom.title) },
                    droppedItems: parsed.droppedItems[atom.title]
                )
            }
        }

        // 题号断了一截 = 多半漏抄了。数得出来的事不交给模型（见 `AIReview.numberGaps`）。
        let numbers = sheets.flatMap { data -> [String] in
            let bundle = try? JSONDecoder().decode(Importer.Bundle.self, from: data)
            return (bundle?.atoms ?? []).compactMap(\.value).flatMap { ($0.items ?? []).compactMap(\.value?.number) }
        }
        result.problems += AIReview.numberGaps(numbers)

        // 整趟的账在这儿算：抄回来的答案里，有哪些从头到尾没配上任何一道题。
        result.problems += Importer.orphanReport(answers.keys, used: used, skip: answers.isEmpty)
        if salvaged > 0 {
            result.problems.append(
                "有 \(salvaged) 段回答写到一半被截断了。已经写完的那几条救回来了，"
                + "断在后面的那些没了 —— 一次少发几页，或者到设置里把「回答上限」调高。")
        }
        if unreadable > 0 {
            result.problems.append(
                "有 \(unreadable) 段回答整段读不出来（多半是断得太靠前，一条完整的都没有）。"
                + "那几页的东西全没了，把它们单独再抽一趟。")
        }
        return result
    }

    // MARK: - 切段

    /// 按段落切，尽量不把一句话劈成两半。
    static func split(_ text: String, size: Int = chunkSize) -> [String] {
        let paragraphs = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !paragraphs.isEmpty else { return [] }

        var chunks: [String] = []
        var current = ""
        for paragraph in paragraphs {
            if current.count + paragraph.count > size, !current.isEmpty {
                chunks.append(current)
                current = ""
            }
            // 单段就超长（整页没换行的 PDF）：硬切，总比丢了强。
            if paragraph.count > size {
                var rest = Substring(paragraph)
                while rest.count > size {
                    chunks.append(String(rest.prefix(size)))
                    rest = rest.dropFirst(size)
                }
                current = String(rest)
            } else {
                current += (current.isEmpty ? "" : "\n") + paragraph
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    // MARK: - 拼出真正发出去的那段话

    /// 顺序：正文 → 标记的规矩 + 这一页标没标 → 你的额外要求 → 资料原文。
    ///
    /// 额外要求放在正文**后面**而不是前面：模型对最后看到的指令更上心，
    /// 而且标上「优先级最高」之后，它跟正文打架时你那句说了算。
    static func userPrompt(_ prompts: Prompts, chunk: String,
                           subject: String, chapter: String, marks: Marks = .free,
                           supplement: Bool = false, frames: [MarkRegion] = []) -> String {
        var prompt = prompts.body

        if let line = marks.line(supplement: supplement, frames: frames) {
            prompt += "\n\(prompts.marks.trimmed)\n"
            if supplement { prompt += "\n\(prompts.supplement.trimmed)\n" }
            prompt += "\n\(line)\n"
        }

        if !prompts.note.trimmed.isEmpty {
            prompt += "\n# 额外要求（这一条优先级最高）\n\n\(prompts.note.trimmed)\n"
        }

        prompt += """

        # 资料原文（科目：\(subject.isEmpty ? "未指定" : subject)，章节：\(chapter.isEmpty ? "未指定" : chapter)）

        \(chunk)
        """
        return prompt
    }

    // 提示词的正文全在 `AIPrompts.swift`（`PromptSlot`）里 —— 设置界面也是从那儿读的。


}
