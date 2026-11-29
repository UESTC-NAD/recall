import Foundation

/// 题库导入。
///
/// **导入格式和存储格式是两回事，故意分开。**
///
/// `knowledge.json` 是 App 自己写的，字段齐全、结构严格；
/// 导入文件是人手写的、脚本抽的、以后是模型生成的 —— 它必须宽容：
/// 缺字段给缺省值、写错一条只丢这一条并报出来，不能因为少个 `stage`
/// 就整份导不进来。
///
/// 格式说明见 `题库/格式.md`。
enum Importer {

    /// 一条题的毛病。带着话说清楚，导入界面原样显示。
    struct Issue: LocalizedError {
        var why: String
        var errorDescription: String? { why }
    }

    /// 答案表里的一条。
    struct AnswerSheet {
        var answer: String
        var note: String
    }

    struct Result {
        var atoms: [Atom] = []
        var items: [Item] = []
        /// 哪几条有毛病、毛病在哪。导入界面要原样显示给人看 ——
        /// 悄悄丢掉几条题，比报错更糟。
        var problems: [String] = []
        /// 这份资料里的**答案表**：题号 → 答案 + 解析。
        ///
        /// 教辅的答案印在书后面（用户那本是第 55 页出题、第 183 页给答案），
        /// **不可能跟题塞进同一趟**发给模型。所以答案单独抄回来一张表，
        /// 靠题号配回去 —— 题号是书自己印的，天然的钥匙。
        var answers: [String: AnswerSheet] = [:]
        /// 这一份资料里，**真的配上了题**的那些题号。
        ///
        /// 配对是在整趟的层面上算的（十几页题 + 两三页答案），
        /// 所以「哪些答案落了空」不能在这儿下结论 —— 这一页用不上的答案，
        /// 多半是隔壁那一页的。这儿只如实汇报用掉了哪些。
        var usedAnswers: Set<String> = []
        /// 有几道原题在门口就被丢了，按知识点标题分开记。
        ///
        /// 光有 `problems` 不够：一次抽取报出来几十条，人是不会一条条读的。
        /// 得有个**数**摆在最后 ——「这一趟丢了 60 道」跟「这一趟丢了 3 道」
        /// 是两件完全不同的事，而原来两种情况看上去一模一样。
        var droppedItems: [String: Int] = [:]
    }

    /// - Parameter answers: 别处抄回来的答案表（题号 → 答案）。
    ///   这一份资料里的题缺答案时，拿题号去这张表里找。
    ///   **分开传是必须的**：题在正文、答案在书后面一百多页，一趟发不完。
    static func parse(_ data: Data, answers: [String: AnswerSheet] = [:]) throws -> Result {
        // 只有「最外层就不是那个形状」才整份失败。Foundation 那句
        // 「数据格式不正确」对着屏幕的人毫无意义，换成说得清的话。
        guard let bundle = try? JSONDecoder().decode(Bundle.self, from: data),
              let drafts = bundle.atoms else {
            throw Issue(why: "这份 JSON 读不出来。最外层得是 {\"atoms\": [ … ]}。")
        }
        var result = Result()
        for sheet in (bundle.answers ?? []).compactMap(\.value) {
            guard let number = sheet.number, !numberKey(number).isEmpty else { continue }
            result.answers[numberKey(number)] = AnswerSheet(answer: sheet.answer ?? "",
                                                            note: sheet.note ?? "")
        }
        var usedAnswers: Set<String> = []

        for (index, wrapper) in drafts.enumerated() {
            // **一条坏的不许毁掉整批。** 这是这个仓库的铁律：
            // 模型随手把数字写成字符串，整份就解不出来 —— 那一趟钱就白花了。
            guard let draft = wrapper.value else {
                result.problems.append("第 \(index + 1) 条读不出来（多半是某个字段的类型不对），跳过")
                continue
            }
            let label = draft.title ?? "第 \(index + 1) 条"
            guard let title = draft.title, !title.isEmpty else {
                result.problems.append("\(label)：没有 title，跳过")
                continue
            }
            var atom = Atom(title: title)
            atom.kind = AtomKind(rawValue: draft.kind ?? "") ?? .concept
            atom.statement = draft.statement ?? ""
            atom.subject = draft.subject ?? bundle.subject ?? ""
            atom.chapter = draft.chapter ?? bundle.chapter ?? ""
            atom.section = (draft.section ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            atom.phonetic = (draft.phonetic ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            atom.example = (draft.example ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            atom.tags = draft.tags ?? []
            atom.basis = draft.from.flatMap(Basis.init(loose:))
            atom.prep = draft.prep.flatMap(Prep.init(loose:))
            if let source = draft.source {
                atom.source = AtomSource(label: source.label ?? "", path: source.path ?? "", anchor: source.anchor ?? "")
            }

            for point in (draft.points ?? []).compactMap(\.value) {
                guard let text = point.text, !text.isEmpty else { continue }
                var keyword = point.keyword ?? ""
                if !keyword.isEmpty, !text.contains(keyword) {
                    // 关键词不在要点里就挖不了空、也做不出干扰项，
                    // 这种多半是抄写时写串了，报一句让人回去改。
                    result.problems.append("\(title)：要点「\(text)」里找不到关键词「\(keyword)」，这条只能用来自述")
                    keyword = ""
                }
                let made = KeyPoint(text: text, keyword: keyword, distractors: point.distractors ?? [])
                // 报出来而不是悄悄丢：这些要点还能用来做自述题，只是出不了判断和选择。
                // 不说的话，人会纳闷「这条知识点怎么一道题都不出」。
                if !keyword.isEmpty, !made.standsAlone {
                    result.problems.append("\(title)：要点「\(text)」是解题步骤，单独拎出来不成立 —— 出不了判断题和选择题，只能用来自述")
                } else if !keyword.isEmpty, !made.keywordIsValue {
                    result.problems.append("\(title)：要点「\(text)」的关键词「\(keyword)」是个名头不是答案（后面紧跟着「为」），该挖的是后面那个值")
                }
                atom.points.append(made)
            }

            if let formula = draft.formula {
                atom.formula = FormulaSpec(
                    latex: formula.latex ?? "",
                    reading: formula.reading ?? "",
                    symbols: (formula.symbols ?? []).compactMap { symbol in
                        guard let name = symbol.symbol, let meaning = symbol.meaning else { return nil }
                        return FormulaSpec.Symbol(symbol: name, meaning: meaning, unit: symbol.unit ?? "")
                    },
                    variants: formula.variants ?? []
                )
            }

            // **打包了就当场说。** 提示词里已经明说「一条只装一件事」，
            // 可它偶尔还是会把书上那个方框整个搬过来。进了刷的后果是：
            // 这一条整条一起排复习，一次考你好几个，其中早会了的也得陪着重来 ——
            // 而且抄漏一个谁都发现不了（实测那条「几个常用的泰勒公式」漏了 sin x）。
            if atom.packedThings >= 2 {
                result.problems.append(
                    "\(title)：这条像是把 \(atom.packedThings) 件事装在一起了 —— "
                    + "进了刷会一次考你 \(atom.packedThings) 个。把这一段重抽一趟。")
            }

            // 出题老师写的题：跟原题同一个解析器，只收判断和选择 ——
            // 回忆和自述照旧由代码拿陈述、要点拼，那两种没什么可「出」的。
            for (quizIndex, quizDraft) in (draft.quiz ?? []).compactMap(\.value).enumerated() {
                let label = "\(title) 刷的第 \(quizIndex + 1) 道\(excerpt(of: quizDraft))"
                if quizDraft.kind == ItemKind.judge.rawValue, quizDraft.isTrue == nil {
                    result.problems.append("\(label)：没说这句是对是错，先当成「对」了，收下之前自己看一眼")
                }
                switch item(from: quizDraft, atomID: atom.id) {
                case .success(let made) where made.kind == .judge || made.kind == .choice:
                    atom.quizzes.append(Quiz(kind: made.kind, payload: made.payload, note: made.note))
                case .success(let made):
                    result.problems.append("\(label)：刷只收判断题和选择题，这道是\(made.kind.label)题，没收")
                case .failure(let issue):
                    result.problems.append("\(label)：\(issue.why)")
                }
            }

            // **只是原题归档标签的那种，出题老师的题不收。** 那种条目只有一个名字，
            // 是书上例题挂的钩子，不是他标的东西 —— 实测模型会顺手给「求反函数（例 10）」
            // 出两道，收下就等于把没标的例题塞进了刷。
            // 单词只刷闪卡（见 `AtomKind.word`），写了题也用不上，不收。
            if atom.kind == .word { atom.quizzes = [] }
            if atom.points.isEmpty, atom.formula == nil, !atom.quizzes.isEmpty {
                result.problems.append("\(title)：只是书上题目的名字，出题老师给它出的 \(atom.quizzes.count) 道没收（刷只收你标的）")
                atom.quizzes = []
            }

            for spec in (draft.numeric ?? []).compactMap(\.value) {
                guard let prompt = spec.prompt, let value = spec.value?.value else {
                    result.problems.append("\(title)：计算题缺题面或答案，跳过")
                    continue
                }
                let answer = NumericAnswer(value: value, unit: spec.unit ?? "",
                                           tolerance: spec.tolerance?.resolved ?? .relative(0.01),
                                           alternates: spec.alternates ?? [],
                                           literal: spec.literal ?? "")
                atom.numeric.append(NumericSpec(prompt: prompt, answer: answer, solution: spec.solution ?? ""))
            }

            for (itemIndex, itemDraft) in (draft.items ?? []).compactMap(\.value).enumerated() {
                // 报错要说清是**哪道题** —— 只说「第 3 道」，一批几十道的时候
                // 等于什么都没说，你没法回去对照原文。实测一次抽取丢掉 60 道，
                // 报出来的全是「第 N 道题：正确答案对不上任何一个选项」，
                // 看完还是不知道丢的是哪几道。
                var itemDraft = itemDraft
                // 拿题号去答案表里找。**找到了就算这条答案有主**，
                // 哪怕这道题自己已经带着答案了 —— 题和答案碰巧落在同一趟里时，
                // 模型会直接把答案填进题里，这时候那张表看着像没人用，
                // 于是「答案配不上题」的警告会对着三道明明配好了的题乱叫。（实测撞过。）
                if let number = itemDraft.number {
                    let key = numberKey(number)
                    if let sheet = answers[key] ?? result.answers[key] {
                        usedAnswers.insert(key)
                        if itemDraft.answer?.trimmed.isEmpty ?? true {
                            itemDraft.answer = sheet.answer
                            if itemDraft.note?.trimmed.isEmpty ?? true { itemDraft.note = sheet.note }
                        }
                    }
                }
                let number = itemDraft.number.map { "第 \($0) 题" } ?? "第 \(itemIndex + 1) 道题"
                let label = "\(title) \(number)\(excerpt(of: itemDraft))"
                if itemDraft.kind == ItemKind.judge.rawValue, itemDraft.isTrue == nil {
                    // 漏了字段和它真觉得这句是对的，是两件事。默认当「对」照旧，
                    // 但得说一声 —— 判断题的对错猜错了，题就是反的。
                    result.problems.append("\(label)：没说这句是对是错，先当成「对」了，收下之前自己看一眼")
                }
                switch item(from: itemDraft, atomID: atom.id) {
                case .success(let made): result.items.append(made)
                case .failure(let issue):
                    result.problems.append("\(label)：\(issue.why)")
                    result.droppedItems[title, default: 0] += 1
                }
            }

            result.atoms.append(atom)
        }

        result.usedAnswers = usedAnswers
        // **这一份文件里自带的**答案，配不上这份文件里的题 —— 那就是真落空了。
        // （从别处传进来的答案表不在这儿算账：整趟十几页，这一页用不上的
        // 多半是隔壁那一页的，逐页报会把人吓死。整趟的账在 `AIExtractor` 那头算。）
        result.problems.append(contentsOf: orphanReport(result.answers.keys, used: usedAnswers,
                                                        skip: drafts.isEmpty))
        return result
    }

    /// 答案抄回来了却配不上任何一道题 —— 多半是题那几页没跟着传。
    /// 不说的话，你会以为答案已经补上了，做题时才发现是空的。
    static func orphanReport(_ all: some Collection<String>, used: Set<String>, skip: Bool) -> [String] {
        guard !skip else { return [] }
        let orphans = all.filter { !used.contains($0) }.sorted()
        guard !orphans.isEmpty else { return [] }
        return ["有 \(orphans.count) 道题的答案配不上题（第 \(orphans.prefix(8).joined(separator: "、")) 题"
                + "\(orphans.count > 8 ? "…" : "")）—— 多半是这几道题所在的页没跟着一起传"]
    }

    /// 题号拿来当钥匙之前先揉平：去空格、全角转半角。
    /// 书上印「161」，模型可能抄成「１６１」或者「161.」。
    static func numberKey(_ raw: String) -> String {
        let half = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
        return half.filter { !$0.isWhitespace && $0 != "." && $0 != "、" }
    }

    /// 手写的原题。老师给的题、往年真题、课本习题 —— 这些比生成的题金贵，
    /// 标成 `.manual`，出题时永远优先用。
    private static func item(from draft: ItemDraft, atomID: UUID) -> Swift.Result<Item, Issue> {
        bare(from: draft, atomID: atomID).map { item in
            var item = item
            item.figure = draft.figure
            let uses = (draft.uses?.values ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            item.usesTitles = uses.isEmpty ? nil : uses
            return item
        }
    }

    private static func bare(from draft: ItemDraft, atomID: UUID) -> Swift.Result<Item, Issue> {
        guard let kindName = draft.kind, let kind = ItemKind(rawValue: kindName) else {
            return .failure(Issue(why: "题型「\(draft.kind ?? "空")」不认识"))
        }
        // 解析开头的「B。」在这儿就剥掉：选项每次出题都会重洗，字母留着会指错人。
        let note = PromptText.stripAnswerLetter(draft.note ?? "")
        switch kind {
        case .choice:
            guard let prompt = draft.prompt, let options = draft.options, options.count >= 2 else {
                return .failure(Issue(why: "选择题缺题面或选项"))
            }
            var index = draft.answerIndex?.value ?? -1
            if !options.indices.contains(index), let answer = draft.answer {
                index = answerIndex(of: answer, in: options) ?? -1
            }
            guard options.indices.contains(index) else {
                // 两种情况分开说。「没给答案」多半是答案页没跟着扫进来，
                // 说成「对不上选项」会让人回去翻半天题面。
                guard let said = draft.answer?.trimmed, !said.isEmpty else {
                    return .failure(Issue(why: "没给答案，没收 —— **答案那几页要跟题一起传**，一趟里有了答案表就能自动配上"))
                }
                return .failure(Issue(why: "答案「\(said)」对不上任何一个选项（一共 \(options.count) 个）"))
            }
            return .success(Item(atomID: atomID, kind: .choice, origin: .manual,
                                 payload: .choice(prompt: prompt, options: options, answerIndex: index),
                                 note: note))
        case .judge:
            guard let statement = draft.statement ?? draft.prompt else { return .failure(Issue(why: "判断题缺陈述")) }
            let isTrue = draft.isTrue?.value ?? true
            return .success(Item(atomID: atomID, kind: .judge, origin: .manual,
                                 payload: .judge(statement: statement, isTrue: isTrue,
                                                 correction: draft.correction ?? statement),
                                 note: note))
        case .numeric:
            guard let prompt = draft.prompt, let value = draft.value?.value else { return .failure(Issue(why: "计算题缺题面或答案")) }
            let answer = NumericAnswer(value: value, unit: draft.unit ?? "",
                                       tolerance: draft.tolerance?.resolved ?? .relative(0.01))
            return .success(Item(atomID: atomID, kind: .numeric, origin: .manual,
                                 payload: .numeric(prompt: prompt, answer: answer,
                                                   solution: draft.solution ?? ""), note: note))
        case .recall:
            guard let prompt = draft.prompt, let answer = draft.answer else { return .failure(Issue(why: "回忆题缺题面或答案")) }
            return .success(Item(atomID: atomID, kind: .recall, origin: .manual,
                                 payload: .recall(prompt: prompt, answer: answer), note: note))
        case .free:
            guard let prompt = draft.prompt else { return .failure(Issue(why: "自述题缺题面")) }
            return .success(Item(atomID: atomID, kind: .free, origin: .manual,
                                 payload: .free(prompt: prompt, pointIDs: []), note: note))
        }
    }

    // MARK: - 「正确答案是哪个选项」

    /// 把模型回的那个答案对到选项上。
    ///
    /// 原来只有一层：**一字不差**地在选项里找。而模型十次有八次回的是
    /// 「B」——选项里当然没有一个叫「B」的东西，于是整道题被丢掉。
    /// 实测一份 12 页的教辅，73 道题里 **60 道就是这么没的**，
    /// 而且丢得悄无声息。跟「坏的那条跳过、别整批全丢」是同一条规矩：
    /// 一趟抽取是花了钱的，认得出来就别丢。
    ///
    /// 四层，**顺序不能反**（下面每层的注释里写了反了会怎样）。
    static func answerIndex(of answer: String, in options: [String]) -> Int? {
        let raw = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !options.isEmpty else { return nil }

        // 一、一字不差。
        if let index = options.firstIndex(of: answer) { return index }
        if let index = options.firstIndex(of: raw) { return index }

        // 二、揉平了再比：全角半角、大小写、空格、标点，还有选项自己带的「A.」。
        //    这一层必须排在「当成字母」前面 —— 有的题选项本身就是
        //    「1」「2」「3」「4」（问「下列命题中有几个正确」），
        //    先按字母猜的话，答案「2」会被当成第 2 个选项，正好差一位，**而且不报错**。
        let wanted = normalizedOption(raw)
        if !wanted.isEmpty,
           let index = options.firstIndex(where: { normalizedOption($0) == wanted }) {
            return index
        }

        // 三、当成选项字母：「B」「(B)」「B.」「选B」「答案：B」「正确答案是 b」都算。
        if let index = letterIndex(raw), options.indices.contains(index) { return index }

        // 四、认不出来就**丢掉**，不猜。
        //
        // 试过再加一层「纯数字当序号」（答案「3」= 第 3 个）。**没加**：
        // 格式里另有一个从 0 数起的序号字段，模型把数字写进答案栏时，
        // 到底是从 0 数还是从 1 数，一半一半。猜错的下场是**答案键是反的**，
        // 你会照着它把错的当成对的背下来 —— 这比丢一道题坏得多。
        // 丢掉至少会在报错里说出来，你还能回去看原文。
        return nil
    }

    /// 揉平一个选项：先剥掉它自己带的标号，再走一遍全角半角、大小写、标点的归一化。
    ///
    /// 两边都要剥：模型可能把答案写成「B. 分组密码」而选项里只有「分组密码」，
    /// 也可能反过来。
    private static func normalizedOption(_ text: String) -> String {
        PromptText.normalize(strippedLabel(text))
    }

    /// 剥掉开头的「A.」「(A)」「（A）」「A、」「A．」。
    private static func strippedLabel(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(trimmed)
        guard chars.count >= 3 else { return trimmed }
        if chars[0] == "(" || chars[0] == "（" {
            guard chars.count >= 4, chars[1].isLetter, chars[2] == ")" || chars[2] == "）" else { return trimmed }
            return String(chars.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        let marks: Set<Character> = [".", "．", "、", "。", "：", ":"]
        guard chars[0].isASCII, chars[0].isLetter, marks.contains(chars[1]) else { return trimmed }
        return String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    /// 从「B」「(B)」「答案：B」这类写法里抠出那个字母，换成从 0 数的序号。
    ///
    /// 卡了两道：**整串不能太长**，而且**A–H 里的字母只能出现一个**。
    /// 不卡的话，「A 类地址的首字节是 0」这种正经选项原文会被当成「选 A」——
    /// 而它只是恰好以 A 开头。上面第二层已经把真是选项原文的情况接走了，
    /// 走到这儿的都是短句，长度这道门槛因此够用。
    private static func letterIndex(_ text: String) -> Int? {
        guard text.count <= 8 else { return nil }
        let letters = text.uppercased().filter { ("A"..."H").contains(String($0)) }
        guard letters.count == 1, let letter = letters.first,
              let ascii = letter.asciiValue else { return nil }
        return Int(ascii - Character("A").asciiValue!)
    }

    /// 报错里那截题面，让你认得出丢的是哪道题。
    private static func excerpt(of draft: ItemDraft) -> String {
        let text = (draft.prompt ?? draft.statement ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard !text.isEmpty else { return "" }
        let head = text.count > 20 ? String(text.prefix(20)) + "…" : text
        return "（\(head)）"
    }

    // MARK: - 宽容的导入格式

    struct Bundle: Decodable {
        /// 整份文件的缺省科目 / 章节，单条知识点里写了就以它为准。
        var subject: String?
        var chapter: String?
        var atoms: [Lenient<AtomDraft>]?
        /// 整页都是答案和解析时（书后面那本「参考答案及解析」），东西在这儿。
        var answers: [Lenient<AnswerDraft>]?
    }

    struct AtomDraft: Decodable {
        var title: String?
        var kind: String?
        var statement: String?
        var subject: String?
        var chapter: String?
        /// 节（「1.3 函数」），照书上的节标题抄。不写 = 没分节。
        var section: String?
        /// 音标、英文例句（单词才有）。
        var phonetic: String?
        var example: String?
        var tags: [String]?
        var points: [Lenient<PointDraft>]?
        var formula: FormulaDraft?
        var numeric: [Lenient<NumericDraft>]?
        var source: SourceDraft?
        var items: [Lenient<ItemDraft>]?
        /// 出题老师照这条知识点写的题（进刷）。跟 `items`（书上印的原题，进练）同一个形状。
        var quiz: [Lenient<ItemDraft>]?
        /// 凭什么收的：`marked` / `handwriting` / `supplement`（见 `Basis`）。
        var from: String?
        /// 预习还是复习（见 `Prep`）。连接器按 `add_to_inbox` 的 `prep` 统一填，这儿也认单条写的。
        var prep: String?
    }

    struct PointDraft: Decodable {
        var text: String?
        var keyword: String?
        var distractors: [String]?
    }

    struct FormulaDraft: Decodable {
        var latex: String?
        var reading: String?
        var symbols: [SymbolDraft]?
        var variants: [String]?
    }

    struct SymbolDraft: Decodable {
        var symbol: String?
        var meaning: String?
        var unit: String?
    }

    struct NumericDraft: Decodable {
        var prompt: String?
        var value: LooseDouble?
        var unit: String?
        var tolerance: ToleranceDraft?
        var solution: String?
        var alternates: [String]?
        var literal: String?
    }

    struct SourceDraft: Decodable {
        var label: String?
        var path: String?
        var anchor: String?
    }

    struct AnswerDraft: Decodable {
        var number: String?
        var answer: String?
        var note: String?
    }

    struct ItemDraft: Decodable {
        /// 题目自己带的编号。**答案靠它配回来**，见 `parse(_:answers:)`。
        var number: String?
        var kind: String?
        var prompt: String?
        var options: [String]?
        var answerIndex: LooseInt?
        var answer: String?
        var statement: String?
        var isTrue: LooseBool?
        var correction: String?
        var value: LooseDouble?
        var unit: String?
        var tolerance: ToleranceDraft?
        var solution: String?
        var note: String?
        /// 配图的文件名。只认连接器换好的那个（`Figures.attach`），模型写的位置在那一步就变成了文件。
        var figure: String?
        /// 这道题用到了哪几条知识点（写标题）。收下时按「同一门课 + 标题」换成 id。
        var uses: LooseStrings?
    }

    /// 容差可以写成 `"exact"`、`0.01`（相对）或 `{"absolute": 2}`。
    /// 三种写法都收 —— 让写题库的人挑顺手的那种，不要逼他记格式。
    enum ToleranceDraft: Decodable {
        case exact
        case relative(Double)
        case absolute(Double)

        var resolved: NumericAnswer.Tolerance {
            switch self {
            case .exact: return .exact
            case .relative(let value): return .relative(value)
            case .absolute(let value): return .absolute(value)
            }
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer() {
                if let text = try? single.decode(String.self) {
                    self = text == "exact" ? .exact : .relative(Double(text) ?? 0.01)
                    return
                }
                if let number = try? single.decode(Double.self) {
                    self = .relative(number)
                    return
                }
            }
            let keyed = try decoder.container(keyedBy: Keys.self)
            if let value = try keyed.decodeIfPresent(Double.self, forKey: .absolute) {
                self = .absolute(value)
            } else if let value = try keyed.decodeIfPresent(Double.self, forKey: .relative) {
                self = .relative(value)
            } else {
                self = .exact
            }
        }

        private enum Keys: String, CodingKey { case absolute, relative }
    }
}

extension Library {
    /// 导入一份题库文件。
    ///
    /// 同一个知识点再导一次时**只更新内容，保留进度** ——
    /// 教辅改了一句话就把你几周的记忆状态清零，是不可接受的。
    @discardableResult
    func importBundle(from url: URL) -> Importer.Result {
        do {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            var result = try Importer.parse(data)
            let landed = merge(atoms: result.atoms, items: result.items)
            result.atoms = landed.added
            result.items = landed.items
            return result
        } catch {
            var result = Importer.Result()
            result.problems.append("读不出来：\(error.localizedDescription)")
            return result
        }
    }

    /// 把一批知识点并进题库：**认得出是老朋友的就更新内容、保住进度**，
    /// 认不出的才当新的收进来。
    ///
    /// 导入走这里，待审队列放行也走这里 —— 只有一条并库的路，
    /// 否则「进度会不会丢」这个问题得在两个地方各回答一遍。
    ///
    /// 认人的钥匙是「科目 + 章节 + 标题」，外加一条退路：三件套对不上时，
    /// 在**还没归科**的老知识点里按「章节 + 标题」再找一次，找到就顺手把它
    /// 归进这个科目。不然给一份老题库补个科目名再导一次，会凭空多出一整套
    /// 重复的，旧的那套还带着你的进度。
    @discardableResult
    func merge(atoms incoming: [Atom], items: [Item]) -> (added: [Atom], items: [Item]) {
        var fresh: [Atom] = []
        var itemsToStore = items
        for var atom in incoming {
            let match = atoms.first {
                $0.subject == atom.subject && $0.chapter == atom.chapter && $0.title == atom.title
            } ?? atoms.first {
                $0.subject.isEmpty && $0.chapter == atom.chapter && $0.title == atom.title
            }
            guard let existing = match else {
                fresh.append(atom)
                continue
            }
            let oldID = atom.id
            atom.id = existing.id
            atom.recognition = existing.recognition
            atom.production = existing.production
            atom.flaggedForStudy = existing.flaggedForStudy
            atom.easyAt = existing.easyAt
            atom.createdAt = existing.createdAt
            // 新的一份没说来源（比如导入的题库文件）就别把原来的抹掉。
            atom.basis = atom.basis ?? existing.basis
            // 预习时抽的、复习时再抽一遍：换成「复习」；新的一份没说（导入的文件）就留着原来的。
            atom.prep = atom.prep ?? existing.prep
            // 新的一份没带出题老师的题（比如导入的题库文件），就留着原来的。
            if atom.quizzes.isEmpty { atom.quizzes = existing.quizzes }
            // 新的一份没写节（导入的老题库文件、DeepSeek 抽的）就留着原来分好的。
            if atom.section.isEmpty { atom.section = existing.section }
            itemsToStore = itemsToStore.map { item in
                guard item.atomID == oldID else { return item }
                var moved = item
                moved.atomID = existing.id
                return moved
            }
            update(atom)
        }
        add(fresh)
        // 「用到了哪几条知识点」：待审里写的是标题，并进来之后才找得到 id（同一批新来的也算）。
        itemsToStore = itemsToStore.map { item in
            guard let titles = item.usesTitles else { return item }
            var resolved = item
            resolved.uses = resolveUses(titles, for: item).ids
            resolved.usesTitles = nil
            return resolved
        }
        for item in itemsToStore { store(item) }
        return (fresh, itemsToStore)
    }
}
