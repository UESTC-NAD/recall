import SwiftUI
import UniformTypeIdentifiers

/// 「从资料抽知识点」。
///
/// 一屏四步：抽什么 → 资料从哪儿来 → 归到哪门课哪一章 → 抽。
/// 抽出来的东西**一律进待审**，这一屏不会往题库里写一个字。
struct ExtractView: View {
    @Environment(Library.self) private var library
    @Environment(AIStore.self) private var ai
    @Environment(Inbox.self) private var inbox
    @Environment(\.dismiss) private var dismiss

    @State private var subject = ""
    @State private var chapter = ""
    @State private var material = ""
    @State private var images: [URL] = []
    /// 直接把图发给模型，不用本地识别出来的文字。
    @State private var sendImages = false
    @State private var origin = "粘贴的文字"
    @State private var picking = false
    @State private var working = false
    /// 正在本地认字。认字要跑好几秒，界面得让人看见它在动。
    @State private var reading = false
    /// 字是 PDF 自带文字层给的，没经过本机识别 —— 得给一条免费的退路。
    @State private var textLayerOnly = false
    /// 自带的文字层当场验出来是坏的。这时候**默认直接发图**，
    /// 而不是把那堆坏字摆出来 —— 它看着像模像样，人不会逐字回去跟书对。
    @State private var textLayerBroken = false
    /// 每张图上有没有他标的线，跟 `images` 一一对应（`nil` = 照片，数不出来）。
    @State private var imageMarks: [Bool?] = []
    /// 每张图的带框版、框了哪几处，跟 `images` 一一对应。按标记收时发带框版。
    @State private var imageFramed: [URL?] = []
    @State private var imageRegions: [[MarkRegion]] = []
    /// 走字那条路时整份资料算哪一种。选进来的全是 PDF 就是 `.none`
    /// （有标记的 PDF 不许走字，见 `markedPages`）；有粘贴的、有照片就是 `.free`。
    @State private var textMarks: AIExtractor.Marks = .free
    /// 抽完每一页再让模型对一遍。**默认开着**，这是用户要的。
    ///
    /// 中间关过一阵：没有红框的时候，自查补进来的几乎全是他**没标**的
    /// （一遍补 17 条，把「常见的偶函数」拆成一条条「y=c 是偶函数」）——模型看不准标记在哪儿，
    /// 让它「找漏的」，它就把没收的都当成漏的。软件把标记框出来之后重测两遍：
    /// **一条没标的书上内容都没多收**（之前每遍 1～5 条），还补回了一条第一遍真漏的。
    /// 代价是慢一倍、贵一倍（3 页从两分钟到三到六分钟），开关底下写明。
    @State private var review = true
    /// 知识点从哪儿收。两个勾都打上 = 标记的照收，没标记的再补一些（补的带记号）。
    /// **默认只收标记的**：这是他最早定的规矩（「没标的不进刷」）。
    @State private var pickMarked = true
    @State private var pickOwn = false
    private var scope: AIExtractor.Scope {
        switch (pickMarked, pickOwn) {
        case (true, true): return .both
        case (false, true): return .own
        default: return .marked
        }
    }
    @State private var progress: AIExtractor.Progress?
    @State private var message: String?
    @State private var failed = false

    private var chunks: Int { AIExtractor.split(material).count }
    private var usingVision: Bool { sendImages && !images.isEmpty }
    /// 标过的有几页。**大于 0 就只能发图**：字里看不见标记，
    /// 走字那条路等于把他标的全扔了、刷里一条都不会多。
    private var markedPages: Int { imageMarks.filter { $0 == true }.count }
    /// 标记只有发图才看得见 —— 可「模型自己挑」根本不管标记，那就不用锁。
    private var marksNeedImages: Bool { markedPages > 0 && scope != .own }
    private var hasPhotos: Bool { imageMarks.contains { $0 == nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            whereItGoes
            materialBox
            Spacer(minLength: 0)
            footer
        }
        .padding(20)
        .windowSize(width: 640, height: 680)
        .background(Palette.inkSoft)
        .fileImporter(isPresented: $picking,
                      allowedContentTypes: [.pdf, .plainText, .html, .json, .rtf, .image,
                                            UTType(filenameExtension: "md") ?? .plainText],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): take(urls)
            case .failure(let error):
                message = error.localizedDescription
                failed = true
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("从资料抽题和知识点").font(.title2.bold()).foregroundStyle(Palette.text)
            Text("资料里印着的**题**照搬进「练」；讲解里**你标过的地方**整理成知识点进「刷」。\n抽出来的先进「待审」，你一条条看过、点头，才进题库。")
                .font(.caption).foregroundStyle(Palette.textDim)
        }
    }

    private var whereItGoes: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("科目").font(.caption).foregroundStyle(Palette.textDim)
                TextField("网络安全", text: $subject).textFieldStyle(.roundedBorder)
                if !library.subjects.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(library.subjects.filter { !$0.isEmpty }, id: \.self) { name in
                            Button(name) { subject = name }
                                .buttonStyle(.plain).font(.caption2).foregroundStyle(Palette.violet)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("章节").font(.caption).foregroundStyle(Palette.textDim)
                TextField("第 5 章 · 访问控制", text: $chapter).textFieldStyle(.roundedBorder)
                if !subject.isEmpty, !library.chapters(in: subject).isEmpty {
                    HStack(spacing: 6) {
                        ForEach(library.chapters(in: subject).prefix(3), id: \.self) { name in
                            Button(name) { chapter = name }
                                .buttonStyle(.plain).font(.caption2).foregroundStyle(Palette.violet)
                        }
                    }
                }
            }
        }
    }

    private var materialBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("资料").font(.caption).foregroundStyle(Palette.textDim)
                Spacer()
                Button("选文件 / 照片…") { picking = true }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.violet)
                    .disabled(reading)
                if reading { ProgressView().controlSize(.small) }
                if !material.isEmpty || !images.isEmpty {
                    Text(usingVision ? "\(images.count) 张图 · 分 \((images.count + AIExtractor.pagesPerCall - 1) / AIExtractor.pagesPerCall) 批"
                                     : "\(material.count) 字 · 分 \(chunks) 段")
                        .font(.caption2).foregroundStyle(Palette.textFaint)
                    Button("清空") { clear() }
                        .buttonStyle(.plain).font(.caption2).foregroundStyle(Palette.bad)
                }
            }

            if !images.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    marksNotice
                    Divider().overlay(Palette.hairline)
                    if textLayerBroken {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("⚠️ 这个 PDF 自带的字是坏的，已经替你改成发图")
                                .font(.caption.bold()).foregroundStyle(Palette.bad)
                            // 拼起来的字串不认 `**`，得显式包成 LocalizedStringKey，否则星号原样露在屏幕上。
                            Text(LocalizedStringKey("下面那些字是扫描软件塞进 PDF 里的，认错得很厉害。\n"
                                 + "**别拿它去抽** —— 模型读不出来的地方会自己编，编出来的题看着跟原题一模一样，进了库你分不出来。\n"
                                 + "想省钱可以先按下面的「改用本机认字」看看能不能救回来；公式多的页面多半救不回来。"))
                                .font(.caption2).foregroundStyle(Palette.textFaint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Divider().overlay(Palette.hairline)
                    }
                    if textLayerOnly {
                        // 自带文字层错得离谱时的第一出路，**而且不花钱**。
                        // 放在收费那条之前：能免费解决就别让人先想到花钱。
                        VStack(alignment: .leading, spacing: 3) {
                            Button("上面的字不对？改用本机认字（免费）") { reOCR() }
                                .buttonStyle(.plain)
                                .font(.caption)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(Palette.surfaceStrong))
                                .foregroundStyle(Palette.cyan)
                                .disabled(reading)
                            Text("这个 PDF 自带的文字层是别的软件认的，经常错得离谱。\n系统自带的识别多半更准，而且一样不花钱。")
                                .font(.caption2).foregroundStyle(Palette.textFaint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Divider().overlay(Palette.hairline)
                    }
                    Toggle(isOn: $sendImages) {
                        Text("直接把 \(images.count) 张图发给模型，不用下面认出来的字")
                            .font(.caption)
                    }
                    .checkboxStyle()
                    // 有标记就锁死在发图上：关掉它，模型看不见你标的线，这些线就白标了。
                    .disabled(marksNeedImages)
                    Text(sendImages
                         ? "公式、表格、手写、排版复杂的版面走这条。一页图大约顶一页文字的钱，钱主要花在模型写回来的那些字上。"
                         : "下面是系统在本地认出来的字，**不花钱**。认错的地方直接改，改完再抽。")
                        .font(.caption2).foregroundStyle(sendImages ? Palette.gold : Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                    // 花钱之前先拦一句。**大多数模型根本不认图片** ——
                    // 发过去只会换回一个看不懂的状态码，还白等半分钟。
                    if sendImages, ai.provider.visionModel.trimmed.isEmpty {
                        Text("⚠️ 设置里「看图的模型」是空的，图会发给「\(ai.provider.model)」。\n它要是不认图片，这一趟就是白跑 —— 先去设置里按「测一下」。")
                            .font(.caption2).foregroundStyle(Palette.bad)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(radius: 10)
            }

            TextEditor(text: $material)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
                .frame(maxHeight: .infinity)
                .opacity(usingVision ? 0.4 : 1)

            Text("直接粘贴文字，或者选 PDF / 网页 / txt，**也可以选一叠照片**（拍的纸质教辅）。\n照片会先用系统自带的文字识别认成字 —— 本地认，不花钱、不上传。\n**扫描件 PDF**（整页是图、一个字都复制不出来的那种）会自动拆成一页一张图再认。")
                .font(.caption2).foregroundStyle(Palette.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 这份资料有没有标记，**花钱之前**说清楚。
    ///
    /// 「刷只收标过的」这条规矩的后果得当面摆出来：一份没标记的 PDF 抽完，
    /// 刷里一条都不多 —— 不说的话，人会以为抽坏了。
    @ViewBuilder private var marksNotice: some View {
        VStack(alignment: .leading, spacing: 3) {
            // 两套收法，用户要求都留着、让他自己选。书上的题三种都照收。
            HStack(spacing: 14) {
                Toggle(isOn: $pickMarked) { Text("只收我标记的").font(.caption) }
                    .checkboxStyle()
                Toggle(isOn: $pickOwn) { Text("模型自己挑").font(.caption) }
                    .checkboxStyle()
            }
            .onChange(of: scope) { if marksNeedImages { sendImages = true } }
            Text(scopeHint)
                .font(.caption2).foregroundStyle(pickMarked || pickOwn ? Palette.textFaint : Palette.bad)
                .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(Palette.hairline)
            if markedPages > 0 {
                Text("✎ \(markedPages) 页上有你标记的地方")
                    .font(.caption.bold()).foregroundStyle(Palette.violet)
                Text(scope == .own
                     ? "「模型自己挑」不管标记，跟没标一样全抽。"
                     : "标的那几个词就是挖空的词。有标记就得发图 —— 认出来的字里看不见标记，所以下面那个勾锁上了。")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else if hasPhotos {
                Text("照片上的记号笔，软件数不出来")
                    .font(.caption.bold()).foregroundStyle(Palette.textDim)
                Text("发图的话，模型会自己看哪儿标过：标过的收进刷，没标的只收题。走字那条路看不见标记，照原来全抽。")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("这份 PDF 上一处标记都没有")
                    .font(.caption.bold()).foregroundStyle(Palette.gold)
                Text(scope == .marked
                     ? LocalizedStringKey("只收标记的话，这一趟**只收书上的题**（进练），刷里不会多东西。\n"
                                          + "要背的还没标？先去平板上标完，或者勾上「模型自己挑」。")
                     : LocalizedStringKey("没标记，知识点全由模型挑" + (scope == .both ? "，每条都带「补充的」记号。" : "。")))
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 三种收法各一句话说清后果。一个都不勾的话「开抽」是灰的，得说为什么。
    private var scopeHint: String {
        switch (pickMarked, pickOwn) {
        case (true, true): return "你标的照收；没标的讲解里值得背的，模型再补一些 —— 补的带「补充的」记号，刷的时候分得清。"
        case (true, false): return "刷只收你标过的地方，没标的讲解不收。书上的题照旧全收进练。"
        case (false, true): return "不管标记，讲解里的知识点由模型自己挑，跟没标一样。书上的题照旧全收。"
        case (false, false): return "两个至少勾一个 —— 不然知识点从哪儿来？"
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress, working {
                VStack(alignment: .leading, spacing: 4) {
                    ProgressView(value: Double(progress.done), total: Double(max(1, progress.total)))
                        .tint(Palette.violet)
                    Text("第 \(min(progress.done + 1, progress.total)) / \(progress.total) 批 · 已经抽到 \(progress.found) 条")
                        .font(.caption2).foregroundStyle(Palette.textDim)
                }
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(failed ? Palette.bad : Palette.good)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Toggle(isOn: $review) {
                    Text("抽完让模型自查一遍").font(.caption)
                }
                .checkboxStyle()
                Text(review
                     ? "每一页多发一趟：时间和钱大约多一倍。漏的补上、不该有的拿掉 —— 拿掉了哪几条会列出来给你看。"
                     : "每一页只发一趟。实测每页常漏一两处、多收一两条，要在待审里自己对。")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if !ai.provider.hasKey {
                    Text("还没填 API key，先去设置里填一把").font(.caption).foregroundStyle(Palette.gold)
                }
                Spacer()
                Button("关掉") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                // 用 ⌘回车 而不是回车：旁边就是科目和章节两个输入框，
                // 打完字顺手一敲回车就开始花钱，这种误触不该存在。
                Button(working ? "抽着呢…" : "开抽") { run() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(working || reading || !ai.provider.isUsable || !(pickMarked || pickOwn)
                              || (usingVision ? images.isEmpty : material.trimmed.isEmpty))
            }
        }
    }

    // MARK: - 动作

    /// 选进来的东西：图片走本地识别，其余直接取字。
    ///
    /// 图片**不管走哪条路都先认一遍** —— 认出来的字摆在眼前，
    /// 你才判断得了「这页值不值得花钱发给模型」。
    private func take(_ urls: [URL]) {
        let picked = urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        origin = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) 个文件"
        images = []
        reading = true
        failed = false
        message = "读着呢…"

        Task {
            // **读文件必须离开主线程。** 认一页字一两秒，扫描件 PDF 还要先一页一页画出来；
            // 搁在主线程上整个窗口会僵住不动，看着跟死机一样 ——
            // 而这偏偏是人第一次用这个功能碰到的第一步。
            let outcome = await Task.detached(priority: .userInitiated) {
                var pieces: [String] = []
                var pages: [URL] = []
                var notes: [String] = []
                var problems: [String] = []
                var marks: [Bool?] = []
                var framed: [URL?] = []
                var regions: [[MarkRegion]] = []
                var allPDF = true
                var fromLayer = false
                var broken = false
                // **先把选中的文件按名字排好再读。** 页面图的顺序从此是定死的：
                // 文件按名字排，每份文件内部按页码排。发图那头不再重排
                // （它按文件名排会让两份 PDF 的「页-001」并列，谁前谁后看运气）。
                for url in picked.sorted(by: {
                    $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
                }) {
                    do {
                        let read = try MaterialReader.read(from: url)
                        if !read.text.isEmpty { pieces.append(read.text) }
                        pages += read.images
                        // 对不上就按「不知道」补齐 —— 宁可让模型自己看，也别错位到别的页上。
                        marks += read.marks.count == read.images.count
                            ? read.marks : Array(repeating: nil, count: read.images.count)
                        framed += read.framed.count == read.images.count
                            ? read.framed : Array(repeating: nil, count: read.images.count)
                        regions += read.regions.count == read.images.count
                            ? read.regions : Array(repeating: [], count: read.images.count)
                        if url.pathExtension.lowercased() != "pdf" { allPDF = false }
                        if read.fromTextLayer { fromLayer = true }
                        if read.textLayerIsJunk { broken = true }
                        if !read.note.isEmpty { notes.append(read.note) }
                    } catch {
                        // 一个文件读不了不该毁掉整批 —— 报出来，其余照读。
                        problems.append(error.localizedDescription)
                    }
                }
                return (text: pieces.joined(separator: "\n\n"), images: pages, marks: marks,
                        framed: framed, regions: regions,
                        allPDF: allPDF && !picked.isEmpty,
                        notes: notes, problems: problems, fromLayer: fromLayer, broken: broken)
            }.value

            material = outcome.text
            images = outcome.images
            imageMarks = outcome.marks
            imageFramed = outcome.framed
            imageRegions = outcome.regions
            textMarks = outcome.allPDF ? .none : .free
            textLayerOnly = outcome.fromLayer && !outcome.images.isEmpty
            textLayerBroken = outcome.broken && !outcome.images.isEmpty
            // 验出来是坏的就**直接改成发图**，不等人自己发现。
            // 实测那堆坏字喂进去，模型会把读不出来的题**编出来**，编得像模像样 ——
            // 而编出来的题混进库里，你是看不出来的。
            if textLayerBroken { sendImages = true }
            // 标过就只能发图：字里看不见标记（「模型自己挑」除外，它不管标记）。
            if outcome.marks.contains(true), scope != .own { sendImages = true }
            failed = outcome.text.isEmpty && outcome.images.isEmpty
            var lines: [String] = []
            if !outcome.text.isEmpty || !outcome.images.isEmpty {
                lines.append("读进来 \(outcome.text.count) 个字"
                             + (outcome.images.isEmpty ? "" : " · \(outcome.images.count) 张图"))
            }
            lines += outcome.notes
            lines += outcome.problems
            message = lines.isEmpty ? nil : lines.joined(separator: "\n")
            // 拆出图来了却一个字都没认出来：发图是唯一的出路，直接替他勾上。
            if outcome.text.isEmpty, !outcome.images.isEmpty { sendImages = true }
            reading = false
        }
    }

    private func clear() {
        material = ""
        images = []
        imageMarks = []
        imageFramed = []
        imageRegions = []
        textMarks = .free
        sendImages = false
        textLayerOnly = false
        origin = "粘贴的文字"
        message = nil
    }

    /// 拿拆出来的页面图重认一遍，覆盖掉 PDF 自带的那份烂文字。
    ///
    /// 这条路**不花一分钱**，所以它排在「直接发图给模型」前面：
    /// 自带文字层错得离谱时，多数情况系统自带的识别就能救回来。
    private func reOCR() {
        let pages = images
        guard !pages.isEmpty else { return }
        reading = true
        failed = false
        message = "本机认字中（\(pages.count) 页）…"

        Task {
            let text = await Task.detached(priority: .userInitiated) {
                var pieces: [String] = []
                for page in pages {
                    if let piece = try? TextRecognizer.text(from: page), !piece.isEmpty {
                        pieces.append(piece)
                    }
                }
                return pieces.joined(separator: "\n\n")
            }.value

            if text.isEmpty {
                failed = true
                message = "一个字都没认出来，多半扫得太糊。只剩「直接把图发给模型」这条路了。"
            } else {
                material = text
                textLayerOnly = false
                message = "本机认出 \(text.count) 个字。错字直接在上面改，改完再抽。"
            }
            reading = false
        }
    }

    /// 抽完摆一行账。
    ///
    /// 原来只说「抽到 39 条」，说的是知识点，**一个字都没提题**。
    /// 实测一趟抽取抄回 73 道原题、在门口丢掉 60 道，屏幕上照样只有那句
    /// 「抽到 39 条」—— 丢掉六成你完全看不出来。花了钱的东西没了，
    /// 至少得当场说一声。
    private func account(of outcome: AIExtractor.Outcome) -> String {
        let found = outcome.pending
        let questions = found.reduce(0) { $0 + $1.items.count }
        let dropped = found.reduce(0) { $0 + ($1.droppedItems ?? 0) }
        let flawed = found.reduce(0) { $0 + $1.problems.count }

        var parts = ["知识点 \(found.count) 条"]
        if questions > 0 { parts.append("原题 \(questions) 道") }
        // 这行账是普通字串摆出来的，不认 `**` —— 写了星号会原样露出来。
        if dropped > 0 { parts.append("丢了 \(dropped) 道题") }
        var line = "这一趟：" + parts.joined(separator: " · ")
        if flawed > 0 { line += "\n有 \(flawed) 处毛病，去「待审」里点开那一条就能看见为什么。" }
        line += flawed > 0 ? "" : "\n都在「待审」里等你点头。"
        // 整趟层面的话（比如「有几道题的答案配不上题」）直接摆出来 ——
        // 它不属于任何一条知识点，进不了「待审」那一屏。
        for problem in outcome.problems { line += "\n⚠︎ \(problem)" }
        return line
    }

    private func run() {
        working = true
        message = nil
        failed = false
        let prompts = ai.prompts()
        let provider = ai.provider
        let payload = material
        let picked = images
        let vision = usingVision
        let marks = imageMarks
        let framed = imageFramed
        let regions = imageRegions
        let wholeMarks = textMarks
        let review = self.review
        let scope = self.scope
        let subject = self.subject.trimmed
        let chapter = self.chapter.trimmed
        let origin = self.origin

        Task {
            do {
                let found: AIExtractor.Outcome
                if vision {
                    found = try await AIExtractor.extractFromImages(
                        urls: picked, subject: subject, chapter: chapter,
                        prompts: prompts, provider: provider, origin: origin,
                        marks: marks, framed: framed, regions: regions, scope: scope, review: review,
                        onProgress: { progress = $0 })
                } else {
                    found = try await AIExtractor.extract(
                        text: payload, subject: subject, chapter: chapter,
                        prompts: prompts, provider: provider, origin: origin,
                        marks: wholeMarks, scope: scope, review: review,
                        onProgress: { progress = $0 })
                }
                inbox.add(found.pending)
                failed = false
                // 空着回来要说清是哪一种空：一份没标记的 PDF 抽完什么都没有，
                // 是规矩（刷只收标过的），不是抽坏了。
                let unmarked = scope == .marked
                    && (vision ? !marks.isEmpty && marks.allSatisfy { $0 == false } : wholeMarks == .none)
                message = found.pending.isEmpty && found.problems.isEmpty
                    ? (unmarked
                       ? "一条都没收：这份资料上没标记，也没印着题。刷只收你标过的地方 —— 先去平板上标完再来抽。"
                       : "一条都没抽出来。多半是这段资料里没什么能单独考的东西，或者模型没按格式吐。")
                    : account(of: found)
            } catch {
                failed = true
                message = error.localizedDescription
            }
            working = false
        }
    }
}
