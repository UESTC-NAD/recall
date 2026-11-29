import Foundation

// MARK: - 知识点原子

/// 知识点的种类。决定能给它出哪些题。
enum AtomKind: String, Codable, Hashable, CaseIterable {
    /// 概念、定义、性质。
    case concept
    /// 公式。多一张符号表和一个 LaTeX。
    case formula
    /// 流程、步骤、协议交互。顺序本身就是考点。
    case procedure
    /// 硬记的事实：数值、长度、编号、年份。
    case fact
    /// 英语生词（用户 2026-10-21 要的）：读英文文章时记在 Notion 里的词，释义照 Mac 自带的《牛津英汉汉英词典》抄。
    /// 刷法跟扇贝一样（他说的）：只摆一个词，自己按认识 / 模糊 / 不认识，再翻过来看释义。不出判断选择、不考拼写。
    case word

    var label: String {
        switch self {
        case .concept: return "概念"
        case .formula: return "公式"
        case .procedure: return "流程"
        case .fact: return "数据"
        case .word: return "单词"
        }
    }
}

/// 一条要点。
///
/// 这是整个题库里最值钱的一层：它既是主观题判分的标尺，
/// 又是挖空的位置、判断题假陈述的模板、选择题干扰项的来源。
/// 换句话说 —— **只要要点写得对，四种题型都能确定性地生成出来，不用 AI 现编。**
struct KeyPoint: Identifiable, Codable, Hashable {
    var id = UUID()
    /// 要点本身，一句话。
    var text: String
    /// 这条要点里最该记住的那个词 / 数 / 条件。挖空挖它，判断题改它。
    var keyword: String = ""
    /// 这条要点常见的错法。判断题的假陈述、选择题的干扰项从这里来。
    /// 写不出来也没关系，出题时会去同章节的别的知识点里借。
    var distractors: [String] = []

    /// 这条要点能不能单独拿来考。
    ///
    /// **解题步骤不行。** 「将根式展开为 x+(a+b+c)/2+o(1)」这种是某道题的一步，
    /// 单独拎出来根本没交代「哪个根式」，考的人无从判断。
    /// 更糟的是它的关键词往往是个动词（「展开」），换成干扰项（「洛必达法则」）
    /// 就成了「将根式洛必达法则为」—— **一句病句，不用懂也知道选错**，
    /// 等于把答案写在脸上。
    ///
    /// 中文里步骤的开头很好认：将 / 把 / 令 / 设 / 取 / 代入 / 利用 / 提取 / 根据…
    /// 认出来就**不出判断题和选择题**，它还可以用来做自述题的要点。
    /// 宁可这个知识点一道题都出不了，也不出病句。
    var standsAlone: Bool {
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard KeyPoint.stepOpeners.contains(where: { head.hasPrefix($0) }) else { return true }
        // **「把…称为…」是定义，不是步骤。** 光看开头那个动词会把
        // 「把明文中的字母重新排列……称为置换密码」这种定义误判成步骤 ——
        // 实测在网络安全题库上就误伤了一条。带下定义的词就放行。
        return KeyPoint.definingMarks.contains { head.contains($0) }
    }

    private static let definingMarks = [
        "称为", "叫做", "叫作", "是指", "定义为", "记作", "指的是", "即为", "就是",
    ]

    private static let stepOpeners = [
        "将", "把", "令", "设", "取", "代入", "利用", "提取", "根据", "由此", "于是",
        "两边", "移项", "通分", "约去", "化简", "先求", "再求", "接着", "然后", "最后",
        "第一步", "第二步", "第三步", "首先", "其次",
    ]

    /// 关键词得是**答案**，不能是**标签**。
    ///
    /// 「结果为 (1/2)(1+x²)^(3/2)+C」这条，模型把关键词写成了「结果」。
    /// 换成另一个公式，出来的是「(1/2)(1+x²)^(1/2)+C 为 (1/2)(1+x²)^(3/2)+C」——
    /// 一句胡话。该换的是「为」后面那个公式，不是前面那个名头。
    ///
    /// 认法很简单：**关键词后面紧跟着「为 / 等于 / 称为」的，它就是标签。**
    ///
    /// 试过按长短判（「展开」2 个字换「洛必达法则」5 个字，差太多），
    /// **那条规则误伤太狠** —— 「必要不充分」换「充要」是最经典的干扰项，
    /// 长短差着一倍多，按长短判会被拦下来。位置比长短准。
    ///
    /// **「以 X 为 Y」里的 X 是答案，不是名头。** 「sin x、cos x 以 2π 为周期」—— 2π 后面
    /// 也紧跟着「为」，可它恰恰是该挖的那个值。原来这条一律拦下，实测用户那份 GoodNotes 导出里
    /// 两条周期的要点都被误伤，只剩回忆和自述。认法：关键词前面紧挨着「以」，就放行
    /// （中间的空格和包公式的 `$` 不算）。
    var keywordIsValue: Bool {
        guard !keyword.isEmpty, let range = text.range(of: keyword) else { return false }
        let before = text[..<range.lowerBound].trimmingCharacters(in: CharacterSet.whitespaces.union(["$"]))
        if before.hasSuffix("以") { return true }
        let after = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return !KeyPoint.labelMarks.contains { after.hasPrefix($0) }
    }

    private static let labelMarks = ["为", "等于", "称为", "叫做", "叫作", "记作"]

    /// 这条要点能不能拿来出判断题和选择题。
    var quizzable: Bool {
        !keyword.isEmpty && text.contains(keyword) && standsAlone && keywordIsValue
    }

    /// 把要点里的关键词换掉，得到一句「看起来很像但是错的」陈述。
    func twisted(with wrong: String) -> String? {
        guard quizzable, wrong != keyword else { return nil }
        return text.replacingOccurrences(of: keyword, with: wrong)
    }

    /// 把关键词挖空。
    func blanked() -> String? {
        guard !keyword.isEmpty, text.contains(keyword) else { return nil }
        return text.replacingOccurrences(of: keyword, with: PromptText.blankToken)
    }
}

/// 公式。
struct FormulaSpec: Codable, Hashable {
    var latex: String = ""
    /// 自然语言读法，遮挡回忆时先给这个当提示。
    var reading: String = ""
    var symbols: [Symbol] = []
    /// 常见变形（移项后的写法、特例）。
    var variants: [String] = []

    struct Symbol: Identifiable, Codable, Hashable {
        var id = UUID()
        var symbol: String
        var meaning: String
        var unit: String = ""
    }
}

/// 一道计算题。
///
/// 第一版只做固定题面，不做参数随机化 —— 随机化要求公式能被程序求值，
/// 那是另一个量级的工程，等题库里真有几十道计算题了再说。
struct NumericSpec: Identifiable, Codable, Hashable {
    var id = UUID()
    var prompt: String
    var answer: NumericAnswer
    /// 解题步骤。答完展开给你对，不判分。
    var solution: String = ""
}

/// 出处。答错时能一键跳回教辅原文 —— 这个 App 不负责讲明白，教辅负责。
struct AtomSource: Codable, Hashable {
    var label: String = ""
    var path: String = ""
    var anchor: String = ""

    var isEmpty: Bool { path.isEmpty && label.isEmpty }
}

/// 这条知识点是凭什么收进来的。
///
/// 用户的用法是「先读书、标重点，再刷」，刷的依据就是他标的地方。可抽资料时他也可以让
/// 模型在标记之外**补充**一些 —— 那这两种就得分得清：刷到一条陌生的，他得知道
/// 「这是我没标、模型塞的」，而不是怀疑自己标漏了。
///
/// **只能是 Optional**（`Atom.basis`）：老知识点没有这一项，粘贴文字、导入题库抽出来的也没有。
enum Basis: String, Codable, Hashable {
    /// 他标记过的：荧光笔、下划线、圈、框。
    case marked
    /// 他页边的手写。手写比印刷体容易认错，待审里要他逐字对一遍。
    case handwriting
    /// 他没标记、模型补充的。
    case supplement

    var label: String {
        switch self {
        case .marked: return "你标的"
        case .handwriting: return "你的手写"
        case .supplement: return "补充的"
        }
    }

    /// 模型交回来的写法。它爱写中文，也收。
    init?(loose text: String) {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "marked", "mark", "标记", "标的": self = .marked
        case "handwriting", "handwritten", "手写": self = .handwriting
        case "supplement", "补充", "补的": self = .supplement
        default: return nil
        }
    }
}

/// 抽这条的时候他学到哪儿了（用户 2026-10-20 要的）：Claude 抽题前先问一句，两种出法不一样 ——
/// 预习（还没看过资料）只挑最核心的、题偏基础、解析从头讲；复习（学完了巩固）他标的一个不漏、题偏辨析。
///
/// **记在每条知识点上，不改章名**：他原想在章名后面加「预习」「复习」，可章名是认人的钥匙，
/// 学完再抽一遍就会落进另一章，同一批知识点两份、进度各算各的。现在复习再抽时同名的那条更新内容、
/// 接着进度，标记换成「复习」。Optional：老知识点、DeepSeek 抽的没有。
enum Prep: String, Codable, Hashable {
    case preview
    case review

    var label: String { self == .preview ? "预习" : "复习" }

    init?(loose text: String) {
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "preview", "预习": self = .preview
        case "review", "复习", "巩固": self = .review
        default: return nil
        }
    }
}

/// 知识点原子 —— 题库的最小单位。
///
/// 存的是知识点而不是题目：进度记在这里，题目只是它的各种问法。
/// 存题目的话，刷久了记住的是「这道题选 C」，而不是那个公式；
/// 而且同一个知识点的选择题和判断题排在一场里会互相泄题。
struct Atom: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var kind: AtomKind = .concept
    /// 标准陈述：一句话说清它是什么。自述题和遮挡回忆拿它当标准答案。
    var statement: String = ""
    var points: [KeyPoint] = []
    var formula: FormulaSpec?
    var numeric: [NumericSpec] = []
    var source = AtomSource()
    /// 科目 —— 哪一门课。`""` 表示还没归科。
    ///
    /// 章节上面必须有这一层：长期用下去会同时开几门课，
    /// 每门课都有「第 2 章」，只按章节分组会撞成一团，屏蔽也没法管。
    var subject: String = ""
    /// 章节，列表按它分组。
    var chapter: String = ""
    /// 节：章下面那一层（「1.3 函数」），照书上的节标题抄。`""` = 没分节。
    ///
    /// 用户 2026-10-16 嫌一章一百多条平铺着翻起来累。**它不进认人的钥匙**（科目 + 章节 + 标题）：
    /// 分节改了不能让它变成另一个知识点、进度断掉。
    var section: String = ""
    /// 音标（只有单词有）。卡片上摆在朗读按钮旁边。
    var phonetic: String = ""
    /// 一句英文例句（只有单词有，不带中文）。闪卡上「提示一下」给的就是它。
    var example: String = ""
    /// 主题标签，突击模式按它过滤，结算页按它统计弱项。
    var tags: [String] = []
    /// 凭什么收进来的：他标的、他手写的、还是模型补充的。nil = 说不清（老的、粘贴的）。
    var basis: Basis?
    /// 抽的时候是预习还是复习（见 `Prep`）。nil = 没问过（老的、DeepSeek 抽的）。
    var prep: Prep?
    /// 出题老师照这条知识点写好的判断题、选择题 —— 刷里**有它就不再挖空**。
    ///
    /// 用户原话：「我的笔记中的标注往往是一句话，我希望是对这句话抽取知识点来出题目，
    /// 而不是单纯挖空。」挖空考的是记不记得原话里那个词；老师出的题考的是懂没懂 ——
    /// 「函数的有界性与点集 X 有关」挖成「与点集 ___ 有关」，远不如问一句
    /// 「f(x) 在 (0,1) 上有界，它在整个定义域上也有界吗」。
    ///
    /// 这推翻了「模型只提炼，绝不写题」那条老规矩，是用户拍的板。
    /// 当初那条规矩防的是「几百道题审不过来」—— 现在待审那一屏每道题都摆得出来、
    /// 能一道一道丢，这个理由不成立了。存在知识点身上而不是直接存成 `Item`：
    /// 待审、改名、重导都跟着知识点走，一条路。真正出题时才落成 `Item`（`origin == .ai`）。
    var quizzes: [Quiz] = []

    /// 两条独立的进度。见 `Track` 的注释。
    var recognition = Track(mode: .drill)
    var production = Track(mode: .study)
    /// 在「刷」里答错的时间。答错说明认都认不出来，得坐下来过一遍 ——
    /// 打上这个标记之后，它会插到「练」的队首，练对了才清掉。
    var flaggedForStudy: Date?
    /// 他在刷里标的「简单」：觉得已经掌握了，**先不出，等他手动放回来**（用户 2026-10-17 拍的板）。
    /// 只管刷（练那边是每道书上的题各标各的，`Item.easyAt`）。哪天答错了自动摘掉 —— 没那么简单。
    /// 不动进度和排期：放回来时该到期的照样到期。
    var easyAt: Date?
    var createdAt = Date()

    func track(_ mode: Mode) -> Track {
        mode == .drill ? recognition : production
    }

    mutating func withTrack(_ mode: Mode, _ body: (inout Track) -> Void) {
        switch mode {
        case .drill: body(&recognition)
        case .study: body(&production)
        }
    }

    /// 「掌握」：挂着书上的题的，只认练的那条轨到顶（选择题全对只证明认得）。
    /// **没有书上的题的，刷到顶就算**（用户 2026-10-17 拍的板）—— 它根本进不了练，
    /// 只认练的话，144 个里 123 个永远算不上掌握，首页那个数一辈子是零。
    /// 有没有书上的题得问题库（`Library.isMastered`），这儿只管规则本身。
    /// 刷里标了「简单」的也算（他说的就是「这个我已经掌握了」）。
    func isMastered(hasBookQuestions: Bool) -> Bool {
        hasBookQuestions ? production.isTop : (recognition.isTop || easyAt != nil)
    }
    var isMastered: Bool { production.isTop }

    /// 这个知识点能出的题型 —— 缺素材就出不了，比如没有 numeric 就没有计算题。
    /// 这个知识点**自己生得出**哪些题型。
    ///
    /// **只有刷用得上。** 练出的是教辅原题，一道都不现造 ——
    /// 它有没有题可出，看的是库里存着几道原题（`Library.stocked`），跟这儿无关。
    func availableKinds(in mode: Mode) -> [ItemKind] {
        guard mode == .drill else { return [] }
        // **只有一个名字的条目进不了刷。**
        //
        // 一页全是题、没有讲解的时候，每道题挂的那条「知识点」只是个归档标签 ——
        // 提示词里就是这么要求的：只给 `title`，`points` 空着。可模型顺手写的那句
        // `statement` 照样能凑出一道遮挡回忆题，于是刷里冒出
        // **「合上书，说出『周期函数的判定』」** —— 那根本不是一条能背的东西，
        // 是某道题的名字。
        //
        // 实测撞过：把《660 选择题》一页纯题目抽进来，刷里当场多了三道这样的题。
        // 入场券因此是**至少有一条要点，或者一个公式** ——
        // 「有一句陈述」这条门槛太低，挡不住标签。
        // 单词只有一种题：闪卡（看词想意思，答案是整条词条）。他要的是扇贝那样刷，
        // 判断选择题绕一圈才考到意思，太慢；自述考的是写作，他只要认得。
        if kind == .word {
            return statement.isEmpty ? [] : [.recall]
        }
        guard !points.isEmpty || formula != nil else { return [] }
        let kinds = ItemKind.drillLadder.filter { supports($0) }
        // **光能出一道自述题不算数。**
        //
        // 自述题的门槛只是「有要点」—— 而要点全是解题步骤的知识点照样满足。
        // 那种东西进了刷，第一道题就是「用自己的话说说『先把式子平方，再迭代一次』」，
        // 荒唐。刷的入场券得是：要点标了关键词（出得了判断/选择），
        // 或者有一句陈述、一个公式（出得了遮挡回忆）。
        return kinds == [.free] ? [] : kinds
    }

    /// 这条知识点身上像是装了几个公式。**≥2 就是打包了。**
    ///
    /// 判据要**硬**，跟 `MaterialReader.looksBroken` 一个路子：标准陈述里用「；」
    /// 隔开的段落中，有几段是**光秃秃的一个公式**（`$…$` 里带等号，括号外面
    /// 没剩几个字）。实测用户那条「几个常用的泰勒公式」正好是 5 段 ——
    /// 而且抄的时候还漏了 sin x 那一条，打包最要命的地方就在这儿：漏了没人看得出来。
    ///
    /// **不按标题里的「几个」「七种」判**：那种词太软，
    /// 「无穷小量阶的比较与等价无穷小」标题上一个数字都没有，肚子里照样装着两个定义。
    ///
    /// **松一点的判据试过，当场误伤。** 原来只要求「这一段里有等号」，
    /// 结果把网络安全那份题库里三条长篇文字答案全报了
    /// （「35 = 5×7 → φ(n) = 4×6 = 24；解 13d ≡ 1 …」这种），端到端当场红。
    /// 正文里的等号和分号太常见了，得靠「这一段除了公式几乎没别的字」才分得开。
    /// 代价是漏报：夹在大段文字里的两个定义报不出来。**宁可漏，不可误伤** ——
    /// 一条误报会让人从此不看这些提醒。
    ///
    /// 这只是个**提醒**，不拦任何东西：拆不拆是人说了算，代码只负责让人看见。
    var packedThings: Int {
        statement
            .components(separatedBy: CharacterSet(charactersIn: "；;"))
            .filter(Atom.isBareFormula)
            .count
    }

    /// 这一段是不是「光秃秃一个公式」。
    private static func isBareFormula(_ piece: String) -> Bool {
        // 按 `$` 切开：下标为奇数的那些段在公式里，偶数的在公式外面。
        let parts = piece.components(separatedBy: "$")
        guard parts.count >= 3 else { return false }   // 至少得有一对 $
        var hasEquation = false
        var outside = ""
        for (index, part) in parts.enumerated() {
            if index % 2 == 1 {
                if part.contains("=") { hasEquation = true }
            } else {
                outside += part
            }
        }
        guard hasEquation else { return false }
        let noise = outside.filter { !$0.isWhitespace && !"。，、；：:,.;".contains($0) }
        return noise.count <= 6
    }

    func supports(_ kind: ItemKind) -> Bool {
        switch kind {
        case .judge:
            return points.contains(where: \.quizzable) || quizzes.contains { $0.kind == .judge }
        case .choice:
            // 公式的符号题（「××里的 σ 表示什么」）走的是符号表，不走要点 ——
            // 所以**有符号表就能出选择题**，哪怕一条带关键词的要点都没有。
            //
            // 原来这儿跟判断题共用一行 `points.contains(where: \.quizzable)`，
            // 于是 `ItemFactory.makeSymbolChoice` 那段代码**永远够不着**：
            // 一个只有公式、没有带关键词要点的知识点，`supports` 先说了不行。
            // 抄回来的 `symbols` 全是死数据。而「一条只装一件事」之后，
            // 公式类知识点恰恰就长这个样子。
            //
            // 造不出来是安全的：`Library.question(for:mode:avoiding:)` 逐个题型试，
            // `ItemFactory.make` 返回 nil 就换下一个。
            // `self.` 不能省：参数也叫 `kind`，而这两个 `kind` 是两码事
            // （一个是题型 `ItemKind`，一个是知识点的种类 `AtomKind`）。
            return points.contains(where: \.quizzable)
                || (self.kind == .formula && !(formula?.symbols.isEmpty ?? true))
                || quizzes.contains { $0.kind == .choice }
        case .numeric:
            return !numeric.isEmpty
        case .recall:
            return !statement.isEmpty || formula != nil
        case .free:
            return !points.isEmpty
        }
    }

    var searchText: String {
        ([title, statement, subject, chapter, section] + tags + points.map(\.text)).joined(separator: " ")
    }
}

/// 缺了、或者认不出来，就用缺省值 —— 别让整条知识点跟着陪葬。
private func lenient<T: Decodable>(_ c: KeyedDecodingContainer<Atom.CodingKeys>,
                                   _ key: Atom.CodingKeys, _ fallback: T) -> T {
    ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
}

// MARK: - 读老文件

/// 解码器写在**扩展**里，不写在 struct 体内 ——
/// 只要在类型体内自己写了任何一个 init，Swift 就不再白送那个
/// 「按字段逐个填」的构造器，`Atom(title:kind:)` 会当场编不过。
extension Atom {

    /// 手写的宽容解码器。
    ///
    /// **合成的解码器遇到缺字段会直接抛错**，而这个结构是会长字段的
    /// （`subject` 就是后加的）。抛错的后果不是少读一个字段 —— `Library` 是
    /// 逐条解码的，一条抛错就整条丢掉，连同它身上那两条攒了几周的进度。
    ///
    /// 所以除了 `title`（缺了这条知识点就是废的），**每个字段都给缺省值**。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        id = lenient(c, .id, UUID())
        kind = lenient(c, .kind, AtomKind.concept)
        statement = lenient(c, .statement, "")
        points = lenient(c, .points, [KeyPoint]())
        formula = lenient(c, .formula, FormulaSpec?.none)
        numeric = lenient(c, .numeric, [NumericSpec]())
        source = lenient(c, .source, AtomSource())
        subject = lenient(c, .subject, "")
        chapter = lenient(c, .chapter, "")
        section = lenient(c, .section, "")
        phonetic = lenient(c, .phonetic, "")
        example = lenient(c, .example, "")
        tags = lenient(c, .tags, [String]())
        basis = lenient(c, .basis, Basis?.none)
        prep = lenient(c, .prep, Prep?.none)
        // 一道认不出来的题只丢那一道，不连累别的题、更不连累整条知识点。
        quizzes = lenient(c, .quizzes, [MaybeQuiz]()).compactMap(\.value)
        recognition = lenient(c, .recognition, Track(mode: .drill))
        production = lenient(c, .production, Track(mode: .study))
        flaggedForStudy = lenient(c, .flaggedForStudy, Date?.none)
        easyAt = lenient(c, .easyAt, Date?.none)
        createdAt = lenient(c, .createdAt, Date())
    }

    enum CodingKeys: String, CodingKey {
        case id, title, kind, statement, points, formula, numeric, source
        case subject, chapter, section, phonetic, example, tags, basis, prep, quizzes, recognition, production, flaggedForStudy, easyAt, createdAt
    }
}

/// 出题老师写的一道题。只有判断和选择两种 —— 回忆和自述照旧由代码按陈述、要点拼。
struct Quiz: Identifiable, Codable, Hashable {
    var id = UUID()
    var kind: ItemKind
    var payload: ItemPayload
    /// 答完摊开的那句「为什么」。
    var note: String = ""
}

private struct MaybeQuiz: Decodable {
    var value: Quiz?
    init(from decoder: Decoder) throws { value = try? Quiz(from: decoder) }
}
