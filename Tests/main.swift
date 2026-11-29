import Foundation

// 模型层的测试。不需要跑起 App，`./Tools/run-tests.sh` 直接编译这些文件。
// 测的都是「说出来容易、写错了也看不出来」的规则：两条轨会不会互相污染、
// 新学的是不是真要连着两次「认识」才放走、练的错题会不会在本轮内重问。

var passed = 0
var failed: [String] = []

func check(_ condition: Bool, _ label: String) {
    if condition { passed += 1 } else { failed.append(label) }
}

func check(_ a: Double, _ b: Double, _ label: String, accuracy: Double = 1e-9) {
    check(abs(a - b) <= accuracy, "\(label)（得到 \(a)，期望 \(b)）")
}

// MARK: - 桩出题源

@MainActor
final class StubSource: QuestionSource {
    var atoms: [Atom]
    private(set) var minted: [Item] = []
    /// 每个知识点备着的那道「教辅原题」。
    ///
    /// **练只出原题，一道都不现造** —— 桩这边不备着的话，练的队列是空的。
    /// 这正是新规矩本身：没导过题的章节，练那边就该是空的。
    private(set) var manual: [UUID: Item] = [:]

    init(_ atoms: [Atom]) {
        self.atoms = atoms
        for atom in atoms {
            for kind in [ItemKind.numeric, .recall, .free, .choice, .judge] {
                guard var made = ItemFactory.make(kind, for: atom,
                                                  pool: atoms.filter { $0.id != atom.id }) else { continue }
                made.origin = .manual
                manual[atom.id] = made
                break
            }
        }
    }

    func question(for atom: Atom, mode: Mode, avoiding: ItemKind?) -> Question? {
        switch mode {
        case .drill:
            let kinds = atom.availableKinds(in: .drill).filter { $0 != avoiding }
            guard let kind = kinds.first ?? atom.availableKinds(in: .drill).first else { return nil }
            return question(for: atom, kind: kind)
        case .study:
            guard let stocked = manual[atom.id] else { return nil }
            return Question(atom: atom, item: stocked)
        }
    }

    func question(for atom: Atom, kind: ItemKind) -> Question? {
        guard let item = ItemFactory.make(kind, for: atom, pool: atoms.filter { $0.id != atom.id }) else { return nil }
        minted.append(item)
        return Question(atom: atom, item: item)
    }
}

@MainActor
func runTests() {
    let day: TimeInterval = 24 * 3600
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: 题面归一化（判重用）

    check(PromptText.normalize("　分组密码。") == "分组密码", "归一化：去空白和标点")
    check(PromptText.normalize("ＤＥＳ") == "des", "归一化：全角转半角、转小写")
    check(PromptText.normalize("3.14") == "3.14", "归一化：数字里的小数点留着")
    check(PromptText.normalize("第一章。") != PromptText.normalize("第二章。"), "归一化：不同的题面不会撞车")

    // MARK: 选项每次都要重洗

    var shuffleRNG = SeededGenerator(seed: 20260915)
    let fixed = ItemPayload.choice(prompt: "DES 采用的密码类型是",
                                   options: ["序列密码", "分组密码", "散列码", "随机码"], answerIndex: 1)
    var orders = Set<String>()
    for _ in 0..<40 {
        guard case .choice(_, let options, let index) = fixed.shuffledOptions(using: &shuffleRNG) else {
            check(false, "重洗：洗完还得是选择题"); break
        }
        check(options[index] == "分组密码", "重洗：正确答案跟着顺序走")
        check(Set(options).count == 4, "重洗：选项一个不多一个不少")
        orders.insert(options.joined(separator: "|"))
    }
    check(orders.count > 1, "重洗：同一道题出四十次，不该永远是同一个排列")

    var judgeRNG = SeededGenerator(seed: 7)
    let judgePayload = ItemPayload.judge(statement: "抗碰撞意味着碰撞不存在", isTrue: false, correction: "…")
    check(judgePayload.shuffledOptions(using: &judgeRNG) == judgePayload, "重洗：判断题没得洗，原样返回")

    // MARK: 解析开头的选项字母

    check(PromptText.stripAnswerLetter("B。DES 把明文按 64 位分组") == "DES 把明文按 64 位分组",
          "解析：剥掉开头的「B。」")
    check(PromptText.stripAnswerLetter("B（见课本）分组密码") == "见课本）分组密码",
          "解析：括号开头的也剥")
    check(PromptText.stripAnswerLetter("A 类地址的首字节是 0 开头") == "A 类地址的首字节是 0 开头",
          "解析：「A 类地址」这种正经句子不许动")
    check(PromptText.stripAnswerLetter("定义：抗碰撞指…") == "定义：抗碰撞指…",
          "解析：不以字母开头的原样不动")
    check(PromptText.stripAnswerLetter("") == "", "解析：空的就是空的")

    // MARK: 模型地址怎么补

    var p1 = AIProvider(kind: .anthropic, baseURL: "https://api.deepseek.com/anthropic", model: "deepseek-chat")
    check(p1.endpointURL?.absoluteString == "https://api.deepseek.com/anthropic/v1/messages",
          "地址：只写到域名，自动补 /v1/messages")
    p1.baseURL = "https://api.deepseek.com/anthropic/"
    check(p1.endpointURL?.absoluteString == "https://api.deepseek.com/anthropic/v1/messages",
          "地址：结尾多个斜杠也认")
    p1.baseURL = "https://api.deepseek.com/anthropic/v1"
    check(p1.endpointURL?.absoluteString == "https://api.deepseek.com/anthropic/v1/messages",
          "地址：写到 /v1 不许补成 /v1/v1")
    p1.baseURL = "https://api.deepseek.com/anthropic/v1/messages"
    check(p1.endpointURL?.absoluteString == "https://api.deepseek.com/anthropic/v1/messages",
          "地址：已经写全了就别动它")
    p1.baseURL = "随便写的不是网址"
    check(p1.endpointURL == nil, "地址：不是网址就返回空，让界面去报错")

    var p2 = AIProvider(kind: .openai, baseURL: "https://api.deepseek.com", model: "deepseek-chat")
    check(p2.endpointURL?.absoluteString == "https://api.deepseek.com/v1/chat/completions",
          "地址：OpenAI 格式只写域名，补 /v1/chat/completions")
    p2.baseURL = "https://api.deepseek.com/v1"
    check(p2.endpointURL?.absoluteString == "https://api.deepseek.com/v1/chat/completions",
          "地址：OpenAI 格式写到 /v1 就只补后半截")

    // MARK: 从模型的话里抠 JSON

    let fenced = "好的，以下是抽出来的知识点：\n```json\n{\"atoms\": []}\n```\n还需要我再抽吗？"
    if let data = try? AIClient.extractJSON(fenced),
       let text = String(data: data, encoding: .utf8) {
        check(text == "{\"atoms\": []}", "抠 JSON：代码块和前后的废话都要剥掉")
    } else {
        check(false, "抠 JSON：带代码块的没抠出来")
    }
    if let data = try? AIClient.extractJSON("前面一句废话 {\"a\": 1} 后面一句"),
       let text = String(data: data, encoding: .utf8) {
        check(text == "{\"a\": 1}", "抠 JSON：没有代码块也能从花括号认出来")
    } else {
        check(false, "抠 JSON：裸 JSON 没抠出来")
    }
    check((try? AIClient.extractJSON("我不知道你在说什么")) == nil,
          "抠 JSON：里面根本没 JSON 就该报错，不能装作成功")

    // MARK: 长资料怎么切段

    check(AIExtractor.split("").isEmpty, "切段：空资料切出来是空的")
    check(AIExtractor.split("就一句话。").count == 1, "切段：短的就一段")

    let long = (1...200).map { "这是第 \($0) 段资料，讲的是某个知识点的细节。" }.joined(separator: "\n")
    let pieces = AIExtractor.split(long, size: 500)
    check(pieces.count > 1, "切段：长资料要切开（切成 \(pieces.count) 段）")
    check(pieces.allSatisfy { $0.count <= 500 + 40 }, "切段：每段都不超过上限")
    check(pieces.joined().replacingOccurrences(of: "\n", with: "").count
            == long.replacingOccurrences(of: "\n", with: "").count,
          "切段：切完一个字都不能少")

    let wall = String(repeating: "字", count: 1200)      // 整页没有换行的 PDF
    let cut = AIExtractor.split(wall, size: 500)
    check(cut.count == 3, "切段：一整段就超长的，硬切（切成 \(cut.count) 段）")
    check(cut.joined() == wall, "切段：硬切也不能丢字")

    func madePrompt(note: String = "") -> AIExtractor.Prompts {
        .init(system: PromptSlot.extractSystem.fallback,
              body: PromptSlot.extractBody.fallback,
              note: note)
    }

    let prompt = AIExtractor.userPrompt(madePrompt(note: "只要考点，例题跳过"),
                                        chunk: "DES 的分组长度是 64 位",
                                        subject: "网络安全", chapter: "第 2 章")
    check(prompt.contains("DES 的分组长度是 64 位"), "提示词：资料原文要带进去")
    check(prompt.contains("只要考点，例题跳过"), "提示词：你写的额外要求要带进去")
    check(prompt.contains("网络安全") && prompt.contains("第 2 章"), "提示词：科目和章节要告诉它")
    let bare = AIExtractor.userPrompt(madePrompt(), chunk: "x", subject: "", chapter: "")
    check(!bare.contains("额外要求"), "提示词：没写要求就别凭空加一段")

    // MARK: 一趟抽两样：题归练，讲解归刷

    let 抽法 = AIExtractor.userPrompt(madePrompt(), chunk: "材料", subject: "x", chapter: "y")
    check(抽法.contains("材料") && 抽法.contains("x") && 抽法.contains("y"),
          "抽法：材料、科目、章节都得带进去")
    check(抽法.contains("题") && 抽法.contains("知识点"),
          "抽法：一趟同时要两样 —— 资料上的题，和讲解整理成的知识点")
    check(抽法.contains("items") && 抽法.contains("points"),
          "抽法：两样东西各自摆在哪个位置，格式里要写清楚")
    check(PromptSlot.extractSystem.fallback.contains("两样东西") && PromptSlot.extractSystem.fallback.contains("原题"),
          "抽法：开场就交代它要交出两样东西 —— 分辨题和讲解是它的活，不是人的活")
    check(PromptSlot.extractSystem.fallback.contains("出题老师"),
          "抽法：身份是出题老师（用户定的）")
    check(抽法.contains("\"quiz\"") && 抽法.contains("懂了没有"),
          "抽法：每条知识点配上出题老师的题，考的是懂没懂，不是记没记住原话里的词")
    check(抽法.contains("空着是个正常答案"),
          "抽法：这一页没有讲解就别编讲解 —— 给它一条明路，比禁止它编更管用")
    check(抽法.contains("留空比硬凑一个好"),
          "抽法：指不出哪个词是答案就留空 —— 硬凑出来的关键词比没有更糟")
    check(抽法.contains("字母") && 抽法.contains("选项原文"),
          "抽法：答案写字母还是写原文都收，别在这种事上跟模型较劲")
    check(抽法.contains("看不清的题目不放在结果里"),
          "抽法：看不清的那一道不在结果里 —— 实测它会拿能看清的半截把题拼出来，拼得跟原题一模一样")
    check(抽法.contains("书上没印答案的，`answer` 是空的"),
          "抽法：书上没印答案就留空 —— 它算的答案会被当成书上的标准答案背下来")

    // MARK: 答案靠题号配回去（题在正文，答案在书后面一百多页）

    check(抽法.contains("number") && 抽法.contains("答案表"),
          "抽法：题要带自己的编号，答案页单独给一张表 —— 靠题号配对，不指望它俩塞进同一趟")

    let 题页 = """
    {"atoms": [{"title": "函数的周期", "items": [
      {"number": "161", "kind": "choice", "prompt": "则 f(x) 的周期为（　）。",
       "options": ["1", "1/2", "1/3", "1/4"]},
      {"number": "162", "kind": "choice", "prompt": "下列函数中无界的是（　）。",
       "options": ["甲", "乙", "丙", "丁"]}
    ]}]}
    """.data(using: .utf8)!
    let 答案页 = """
    {"atoms": [], "answers": [
      {"number": "161", "answer": "A", "note": "【分析】所以 f(x) 是周期为 1 的周期函数."},
      {"number": "１６２", "answer": "C", "note": "【分析】取 x_n = n²π²…"},
      {"number": "999", "answer": "D", "note": "这道题的题面没传进来"}
    ]}
    """.data(using: .utf8)!

    let 光有题 = try! Importer.parse(题页)
    check(光有题.items.isEmpty && 光有题.droppedItems["函数的周期"] == 2,
          "配答案：只传了题、没传答案页 —— 两道题都收不了，而且要说清是哪两道")
    check(光有题.problems.contains { $0.contains("第 161 题") },
          "配答案：报错里用**书上的题号**，不是「第 1 道题」—— 你要拿它回去翻书")

    let 答案表 = try! Importer.parse(答案页).answers
    check(答案表.count == 3, "配答案：答案页单独抄回来一张表，这一趟里一条知识点都不产生")

    let 配好了 = try! Importer.parse(题页, answers: 答案表)
    check(配好了.items.count == 2, "配答案：题号对上，两道题都补齐了答案，收得进来")
    if case .choice(_, let options, let index) = 配好了.items.first?.payload {
        check(options[index] == "1", "配答案：161 的答案 A 落在第一个选项上")
    } else {
        check(false, "配答案：161 没解析出来")
    }
    check(配好了.items.last.map { $0.note.contains("n²π²") } == true,
          "配答案：书上那段【分析】跟着答案一起补进题里 —— 那段话是教辅最值钱的东西")
    check(配好了.items.count == 2 && 配好了.usedAnswers.count == 2,
          "配答案：全角的「１６２」跟半角的「162」是同一道题")

    // 题和答案碰巧落在同一趟里时，模型会直接把答案填进题里。
    let 自带答案 = """
    {"atoms": [{"title": "函数的周期", "items": [
      {"number": "161", "kind": "choice", "prompt": "则 f(x) 的周期为（　）。",
       "options": ["1", "1/2"], "answer": "A"}
    ]}],
     "answers": [{"number": "161", "answer": "A", "note": "【分析】…"}]}
    """.data(using: .utf8)!
    let 同一趟 = try! Importer.parse(自带答案)
    check(同一趟.items.count == 1 && 同一趟.usedAnswers == ["161"],
          "配答案：题自己已经带着答案时，那条答案照样算有主 —— 否则「答案配不上题」会对着配好的题乱叫")
    check(同一趟.problems.isEmpty, "配答案：配得好好的，不许报任何毛病")

    check(Importer.orphanReport(["161", "999"], used: ["161"], skip: false)
            .contains { $0.contains("999") },
          "配答案：答案配不上任何一道题要报出来 —— 不说的话你以为补上了，做题时才发现是空的")
    check(Importer.orphanReport(["161"], used: [], skip: true).isEmpty,
          "配答案：整页都是答案的那一趟不算账 —— 它本来就没有题可配")

    // MARK: 自带的文字层是不是坏的

    // 实测用户那份扫描 PDF：扫描软件把「口」写成康熙部首「⼝」、「目」写成「⽬」。
    // 这几个区段的字只在字典里当部首用，正经文档一辈子不出现一个。
    check(MaterialReader.looksBroken("答题收获 ⼝ 核⼼结论 ⼝易错细节 ⼝特例反例"),
          "认字层：康熙部首成片出现 = 这个文字层是扫描软件塞的坏字")
    check(MaterialReader.looksBroken("⼗VF z P z z⼀ ⼗ 则f z 的周期为"),
          "认字层：实测那一页的原样输出要认得出来是坏的")
    check(!MaterialReader.looksBroken("设函数 f(x) 满足 f(x+1/2)，则 f(x) 的周期为（　）。"),
          "认字层：正常的中文一个都不许误判 —— 误判的代价是白花发图的钱")
    check(!MaterialReader.looksBroken("部首「⼝」在字典里表示嘴"),
          "认字层：偶然出现一个部首不算，成片出现才算")

    // MARK: 标记：iPad 上标的高亮要跟着页面一起进图

    // 刷只收他标过的地方，而他在 iPad 上标的高亮是**单独一层批注**，不是书页本身。
    // 原来拆页只画书页，拆出来的图上一道标记都没有 —— 模型根本不知道他标过什么。
    let marked = markedPDFProbe(highlight: true)
    check(marked.marks == [true], "标记：标过高亮的那一页，软件自己数得出来")
    check(marked.yellow, "标记：拆出来的图上看得见那道黄色高亮（不是只画书页）")
    check(marked.framed, "标记：标过的页另存一张带框的，发给模型用")
    check(marked.framed, "标记：标过的页另存一张带框的，发给模型用")
    let clean = markedPDFProbe(highlight: false)
    check(clean.marks == [false], "标记：一处没标的页面记成「没标」，不是「不知道」")
    check(!clean.yellow, "标记：没标的页面上不该凭空冒出黄色")
    check(!clean.framed, "标记：没标过的页不存带框版")
    let withLink = markedPDFProbe(highlight: false, link: true)
    check(withLink.marks == [false], "标记：PDF 自带的目录跳转链接不算他标的")

    // GoodNotes 导出时标记不留成批注，跟页面一起写进 PDF。文件里还是两样东西：
    // 一张整页照片 + 叠在上面的一笔一笔。上一版只认批注，GoodNotes 导出的每一页
    // 都会被判成「一处没标」—— 他标的东西整页被扔掉。
    check(inkProbe(.scanWithInk), "标记：书页照片上面叠了一笔荧光笔（GoodNotes 那种导出），认得出来")
    check(!inkProbe(.scan), "标记：光秃秃一张书页照片，不算标过")
    check(!inkProbe(.whiteThenScan), "标记：照片之前铺的白底不算 —— 扫描件常这么干")
    check(!inkProbe(.digital), "标记：原生电子文档满页线条色块，一笔都不算（分不出哪笔是人画的）")
    check(inkProbe(.wrappedWithInk), "标记：照片和笔迹打包成一整块贴上去的，要钻进去看")
    check(!inkProbe(.wrapped), "标记：打包的那一块里只有照片，不算标过")

    // 第三种来源：iPhone / iPad 系统自带的「标记」涂过的电子文档（2026-10-16 那份《C Primer Plus》）。
    // 没有书页照片，上面那条路不认；荧光笔是叠在字后面的描边，半透明 + 正片叠底 + 粗。
    check(inkProbe(.digitalMarkup),
          "标记：系统「标记」在电子文档上涂的荧光笔（半透明、正片叠底、粗描边）认得出来")
    check(!inkProbe(.digitalThickLine),
          "标记：电子文档自己的粗线不透明，不算标过")
    check(!inkProbe(.digitalTintedBlock),
          "标记：电子文档自己的半透明底色块是填色不是描边，不算标过")
    check(!inkProbe(.digitalTranslucentStroke),
          "标记：半透明的粗线没有正片叠底，不像荧光笔，不算标过")

    check(AIExtractor.Marks(page: true) == .some && AIExtractor.Marks(page: false) == .none,
          "标记：数得出来的页面，标没标由软件说了算，不让模型猜")
    check(AIExtractor.Marks(page: nil) == .look,
          "标记：照片上的记号笔数不出来，才让模型自己看")

    // MARK: 「以 X 为 Y」里的 X 是答案

    check(KeyPoint(text: "$y=\\sin x$、$y=\\cos x$ 以 $2\\pi$ 为周期", keyword: "$2\\pi$").keywordIsValue,
          "关键词：「以 2π 为周期」里 2π 是答案 —— 后面跟着「为」也放行（实测周期那两条被误伤）")
    check(KeyPoint(text: "tan x 以 π 为周期", keyword: "π").quizzable,
          "关键词：「以……为」不带公式符号也认，照样出得了判断和选择")
    check(!KeyPoint(text: "∫f(x)dx 的结果为 F(x)+C", keyword: "结果").keywordIsValue,
          "关键词：「结果为 F(x)+C」里的「结果」还是名头 —— 放宽「以」不能把老规矩放没了")

    // MARK: 软件告诉模型「标记在哪儿」：一笔一笔合成一处一处，框出来、编上号

    // 实测 GoodNotes 导出：荧光笔线宽 8.8、半透明；钢笔线宽 0.7、不透明。
    func hl(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat) -> InkStroke {
        InkStroke(box: CGRect(x: x, y: y, width: w, height: 9), width: 8.8, translucent: true)
    }
    func pen(_ x: CGFloat, _ y: CGFloat) -> InkStroke {
        InkStroke(box: CGRect(x: x, y: y, width: 6, height: 7), width: 0.7, translucent: false)
    }
    let W: CGFloat = 595
    // 「……偶 / 函数的图形关于 y 轴对称」：上一行划到行尾，下一行从行首接着划。
    let wrapped = MaterialReader.regions(from: [hl(470, 700, 30), hl(30, 682, 150)], pageWidth: W)
    check(wrapped.count == 1 && wrapped.first?.parts.count == 2,
          "框标记：行尾接行首算同一处（一个编号），但两截各框各的")
    // 系统「标记」的荧光笔 13 宽，行距也大：两行之间空出 13 多。卡死 12 会把一句话拆成两个编号。
    let thick = { (x: CGFloat, y: CGFloat, w: CGFloat) in
        InkStroke(box: CGRect(x: x, y: y, width: w, height: 13), width: 13, translucent: true) }
    let wide = MaterialReader.regions(from: [thick(330, 700, 210), thick(72, 673.5, 200)], pageWidth: 612)
    check(wide.count == 1,
          "框标记：笔粗、行距大的那种，行尾接行首照样算同一处（空当跟着笔的粗细放宽）")
    let apart = MaterialReader.regions(from: [thick(330, 700, 210), thick(72, 650, 200)], pageWidth: 612)
    check(apart.count == 2,
          "框标记：隔了一整行的不算接着划 —— 放宽的空当不能宽到跳行")
    // 「在……唯一」和下一行中间的「其二……」：左右错开、不是行尾接行首。
    let staggered = MaterialReader.regions(from: [hl(30, 700, 120), hl(160, 682, 200)], pageWidth: W)
    check(staggered.allSatisfy { region in region.parts.allSatisfy { $0.height < 12 } },
          "框标记：不同行的荧光笔绝不合成一个大框 —— 大框会把中间没标的字圈进去，等于替他多标")
    let far = MaterialReader.regions(from: [hl(30, 700, 200), hl(30, 400, 200)], pageWidth: W)
    check(far.count == 2 && far[0].box.minY > far[1].box.minY,
          "框标记：隔得远的是两处，按从上到下编号")
    let note = MaterialReader.regions(from: (0..<12).map { pen(300 + CGFloat($0 % 6) * 7, 100 + CGFloat($0 / 6) * 9) },
                                      pageWidth: W)
    check(note.count == 1 && note.first?.kind == .handwriting,
          "框标记：挨在一起的一堆钢笔小笔画是一段手写")
    let underline = MaterialReader.regions(
        from: [InkStroke(box: CGRect(x: 60, y: 300, width: 200, height: 2), width: 0.7, translucent: false)],
        pageWidth: W)
    check(underline.first?.kind == .highlight,
          "框标记：钢笔划的一道又扁又长的线是下划线，不是手写")
    let mixed = MaterialReader.regions(from: [hl(30, 700, 200)] + (0..<6).map { pen(60 + CGFloat($0) * 7, 708) },
                                       pageWidth: W)
    check(mixed.count == 2 && Set(mixed.map(\.kind)).count == 2,
          "框标记：荧光笔旁边的批注各算各的 —— 不然两种东西分不开，没法告诉模型哪处是手写")

    let framedLine = AIExtractor.Marks.some.line(frames: [
        MarkRegion(box: .zero, kind: .highlight), MarkRegion(box: .zero, kind: .handwriting),
        MarkRegion(box: .zero, kind: .highlight)])
    check(framedLine?.contains("一共 3 处") == true && framedLine?.contains("第 2 处") == true,
          "框标记：告诉模型这一页一共几处、哪几处是手写 —— 数出来的事实由代码说")
    check(PromptSlot.extractMarks.fallback.contains("红框框住的就是他的标记"),
          "框标记：规矩里说清红框是软件画的、框住的就是标记")

    // MARK: 每条来自第几号框：认出手写、数出漏掉的框（不用模型判断）

    let pageFrames = [MarkRegion(box: .zero, kind: .highlight), MarkRegion(box: .zero, kind: .handwriting),
                      MarkRegion(box: .zero, kind: .highlight), MarkRegion(box: .zero, kind: .highlight)]
    let framedReply = """
    {"atoms": [
      {"title": "偶函数的定义", "mark": 1},
      {"title": "奇偶分解", "mark": [2, 3]},
      {"title": "模型补的", "mark": "第 2 处", "from": "supplement"},
      {"title": "例 11", "items": [{"kind": "free", "prompt": "……"}]}
    ]}
    """.data(using: .utf8)!
    let match = AIReview.attribute(framedReply, regions: pageFrames)
    let matched = ((try? JSONSerialization.jsonObject(with: match.data)) as? [String: Any])?["atoms"] as? [[String: Any]] ?? []
    check(matched.first { ($0["title"] as? String) == "奇偶分解" }?["from"] as? String == "handwriting",
          "框号：用到了手写框的记成「你的手写」—— 哪个框是手写是软件数的，不用模型判断")
    check(matched.first { ($0["title"] as? String) == "偶函数的定义" }?["from"] as? String == "marked",
          "框号：只用到荧光笔框的记成「你标的」")
    check(matched.first { ($0["title"] as? String) == "例 11" }?["from"] == nil,
          "框号：说不出来自第几号框的（书上的例题）不算「你标的」—— 实测例 10 他没标，也被记成了他标的")
    check(matched.first { ($0["title"] as? String) == "模型补的" }?["from"] as? String == "supplement",
          "框号：它说自己是补的，就别算到手写头上")
    check(match.uncovered == [4] && !match.unmarked,
          "框号：一条都没对上的框就是漏了 —— 这是自查里代码做得准的那一半")
    let silent = AIReview.attribute(#"{"atoms": [{"title": "没写框号"}]}"#.data(using: .utf8)!, regions: pageFrames)
    check(silent.unmarked && silent.uncovered.isEmpty,
          "框号：模型压根没写来自哪号框，就说「没法核对」，别把四个框全报成漏了")
    check(AIReview.frameNumbers("第 3、4 处") == [3, 4] && AIReview.frameNumbers([1, "2"]) == [1, 2],
          "框号：数字、数组、「第 3、4 处」都认")
    check(PromptSlot.extractMarks.fallback.contains("\"mark\": 3"),
          "框号：规矩里要它写上每条来自第几号红框")

    // MARK: 抽完自查一遍（用户提的：标记要全盖住，题一道不能少）

    let firstPass = """
    {"atoms": [
      {"title": "偶函数的定义", "statement": "……", "points": [{"text": "偶函数满足 f(-x)=f(x)"}]},
      {"title": "常见的偶函数", "statement": "没标过的那句"},
      {"title": "有界性与点集有关", "statement": "没标过", "items": [{"number": "11", "kind": "free", "prompt": "例 11"}]}
    ]}
    """.data(using: .utf8)!
    let correction = """
    {"atoms": [
      {"title": "单调函数的反函数单调性相同", "statement": "第一遍漏的"},
      {"title": "偶函数的定义", "points": [{"text": "偶函数满足 f(-x)=f(x)"}, {"text": "定义域关于原点对称"}]}
    ], "extra": ["常见的偶函数", "有界性与点集有关 ", "压根不存在的标题"]}
    """.data(using: .utf8)!
    if let change = AIReview.merge(firstPass, correction: correction),
       let merged = (try? JSONSerialization.jsonObject(with: change.merged)) as? [String: Any],
       let atoms = merged["atoms"] as? [[String: Any]] {
        let titles = atoms.compactMap { $0["title"] as? String }
        check(change.added == ["单调函数的反函数单调性相同"] && titles.contains("单调函数的反函数单调性相同"),
              "自查：第一遍漏的补进来，并且记下补了哪条（待审里要当面说）")
        check(!titles.contains("常见的偶函数"), "自查：它说不该有的拿掉")
        check(change.removed.contains("常见的偶函数") && !change.removed.contains("压根不存在的标题"),
              "自查：拿掉的一条条记名字；它随口说的、第一遍里根本没有的标题不算拿掉")
        let bounded = atoms.first { ($0["title"] as? String) == "有界性与点集有关" }
        check(bounded != nil && (bounded?["items"] as? [Any])?.count == 1 && bounded?["statement"] == nil,
              "自查：挂着原题的条目不整条拿掉 —— 只拆掉知识点，题照留（题跟标记无关，一道不能少）")
        let even = atoms.first { ($0["title"] as? String) == "偶函数的定义" }
        check((even?["points"] as? [Any])?.count == 2 && change.added.count == 1,
              "自查：补的标题撞上现有的，只并进新要点，不另起一条、不重复旧要点")
    } else {
        check(false, "自查：合法的差别要并得进去")
    }
    check(AIReview.merge(firstPass, correction: Data("不是 JSON".utf8)) == nil,
          "自查：交回来的读不懂就返回空 —— 调用方照用第一遍的，不许把第一遍一起弄丢")

    check(AIReview.numberGaps(["161", "163", "164"]) .count == 1
          && AIReview.numberGaps(["161", "163", "164"]).first?.contains("162") == true,
          "题号：161 之后直接到 163，报 162 可能漏抄了（不用模型，代码数得出来）")
    check(AIReview.numberGaps(["１６１", "162.", "163"]).isEmpty,
          "题号：全角、带尾巴点的照样认得，连着的不报")
    check(AIReview.numberGaps(["3", "40", "例 5", "3.2"]).isEmpty,
          "题号：大缺口（多半换了一节）和「例 5」「3.2」这种不报 —— 报出来是噪音")
    check(PromptSlot.extractReview.fallback.contains("\"extra\"") || PromptSlot.extractReview.fallback.contains("`extra`"),
          "自查的提示词：只要差别 —— 漏了的 atoms + 不该有的 extra，第一遍对的不用重写")

    // MARK: 两套收法任选：只收标记的 / 模型自己挑 / 两个都要（补的带记号）

    let supplementStore = AIStore(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("Recall-补充-\(UUID().uuidString.prefix(6))"))
    for slot in PromptSlot.allCases { supplementStore.reset(slot) }
    let supplementRule = PromptSlot.extractSupplement.fallback.trimmed
    let onlyMarked = AIExtractor.userPrompt(supplementStore.prompts(), chunk: "x", subject: "", chapter: "",
                                            marks: .some)
    let bothWays = AIExtractor.userPrompt(supplementStore.prompts(), chunk: "x", subject: "", chapter: "",
                                          marks: .some, supplement: true)
    check(!onlyMarked.contains(supplementRule) && bothWays.contains(supplementRule),
          "收法：只有「两个都要」才发补充的规矩")
    check(supplementRule.contains("\"from\": \"supplement\""),
          "收法：补的那几条要带记号 —— 刷到一条陌生的，他得知道是模型补的，不是自己标漏了")
    if let rule = bothWays.range(of: PromptSlot.extractMarks.fallback.trimmed),
       let extra = bothWays.range(of: supplementRule) {
        check(rule.lowerBound < extra.lowerBound,
              "收法：补充的规矩排在标记的规矩后面 —— 它要推翻「没标记的一条都没有」那句")
    } else {
        check(false, "收法：两个都要时，两段规矩都该在")
    }
    check(AIExtractor.Marks.none.line(supplement: true)?.contains("全是补充的") == true
          && AIExtractor.Marks.none.line()?.contains("只有题") == true,
          "收法：没标记的页面，「两个都要」时知识点全算补充的；只收标记时只有题")

    check(Basis(loose: "supplement") == .supplement && Basis(loose: "补充") == .supplement
          && Basis(loose: "手写") == .handwriting && Basis(loose: "乱写") == nil,
          "来源：模型写英文写中文都认，认不出就当没说")
    let oldAtom = #"{"title": "老知识点", "statement": "攒了几周进度的那条"}"#.data(using: .utf8)!
    let strangeAtom = #"{"title": "来源写坏了", "basis": "外星人"}"#.data(using: .utf8)!
    check((try? JSONDecoder().decode(Atom.self, from: oldAtom))?.basis == nil,
          "来源：老题库里没有这一项，照样读得进来")
    check((try? JSONDecoder().decode(Atom.self, from: strangeAtom))?.title == "来源写坏了",
          "来源：这一项写坏了只丢这一项，不许连累整条知识点")
    if let parsed = try? Importer.parse(#"{"atoms": [{"title": "补的", "from": "supplement", "points": [{"text": "x"}]}, {"title": "没写"}]}"#.data(using: .utf8)!) {
        check(parsed.atoms.first?.basis == .supplement && parsed.atoms.last?.basis == nil,
              "来源：抽回来的 from 落到知识点身上")
    } else {
        check(false, "来源：带 from 的抽取结果要读得进来")
    }

    // MARK: 问一下：带给模型的上下文

    var quizAtom = Atom(title: "DES 的关键参数", kind: .fact)
    quizAtom.subject = "网络安全"
    quizAtom.chapter = "第 2 章 · 密码学基础"
    quizAtom.statement = "DES 分组 64 位，有效密钥 56 位"
    quizAtom.points = [KeyPoint(text: "DES 的有效密钥长度是 56 位", keyword: "56 位",
                                distractors: ["64 位", "128 位"])]
    let quizItem = Item(atomID: quizAtom.id, kind: .choice,
                        payload: .choice(prompt: "DES 的有效密钥长度是多少？",
                                         options: ["56 位", "64 位", "128 位", "168 位"], answerIndex: 0),
                        note: "去掉 8 位校验位之后剩 56 位")
    let quiz = Question(atom: quizAtom, item: quizItem)
    let ctx = AITutor.context(for: quiz, chose: "64 位", wasCorrect: false)

    check(ctx.contains("DES 的有效密钥长度是多少？"), "问一下：题面要带上")
    check(ctx.contains("56 位") && ctx.contains("（正确）"), "问一下：哪个选项是对的要标出来")
    check(ctx.contains("我选的是：64 位"), "问一下：我刚才选了什么也要带上")
    check(ctx.contains("答错了"), "问一下：对错要说清楚")
    check(ctx.contains("去掉 8 位校验位"), "问一下：书上已有的解析也带过去，省得它重复一遍")
    check(ctx.contains("网络安全") && ctx.contains("第 2 章 · 密码学基础"), "问一下：哪门课哪一章要带上")
    check(ctx.contains("DES 分组 64 位"), "问一下：知识点的标准陈述要带上")

    let blind = AITutor.context(for: quiz, chose: nil, wasCorrect: nil)
    check(!blind.contains("我选的是"), "问一下：没选就别编一个选项出来")
    check(!blind.contains("我这次"), "问一下：不知道对错就别瞎说")
    check(PromptSlot.tutor.fallback.contains("别假设他学过这门课"),
          "问一下：默认口气里必须有「别假设他学过这门课」——用户就是在自学没上过的课")

    // MARK: 图片格式认得出来

    check(TextRecognizer.isImage(URL(fileURLWithPath: "/tmp/a.JPG")), "图片：大写后缀也认")
    check(TextRecognizer.isImage(URL(fileURLWithPath: "/tmp/a.heic")), "图片：iPhone 拍的 heic 要认")
    check(!TextRecognizer.isImage(URL(fileURLWithPath: "/tmp/a.pdf")), "图片：PDF 不走图片这条路")
    check(MaterialReader.extensions.contains("png") && MaterialReader.extensions.contains("pdf"),
          "图片：选文件的过滤条件里图片和文档都在")

    // MARK: 网页扒成纯文字

    let html = "<html><head><style>p{color:red}</style><script>var a=1;</script></head>" +
               "<body><h1>标题</h1><p>第一段&nbsp;文字</p><p>第二段</p></body></html>"
    let stripped = MaterialReader.stripTags(html)
    check(!stripped.contains("var a=1"), "扒网页：script 整段扔掉，别当正文喂进去")
    check(!stripped.contains("color:red"), "扒网页：style 也扔掉")
    check(stripped.contains("第一段 文字"), "扒网页：&nbsp; 还原成空格")
    check(stripped.contains("标题") && stripped.contains("第二段"), "扒网页：正文一个不少")
    check(!stripped.contains("<"), "扒网页：标签清干净")

    // MARK: 计算题判定

    let strength = NumericAnswer(value: 64, tolerance: .exact)
    check(strength.accepts("64"), "计算：整数")
    check(strength.accepts("６４"), "计算：全角数字")
    check(!strength.accepts("65"), "计算：精确答案不容忍偏差")

    let keys = NumericAnswer(value: 4950, unit: "把", tolerance: .exact)
    check(keys.accepts("4950"), "计算：没写单位也认")
    check(keys.accepts("4,950"), "计算：千分位逗号")
    check(keys.accepts("100*99/2"), "计算：算式")

    let latency = NumericAnswer(value: 500, unit: "ms", tolerance: .relative(0.01))
    check(latency.accepts("500ms"), "计算：带单位")
    check(latency.accepts("0.5s"), "计算：秒换算成毫秒")
    check(latency.accepts("0.5 秒"), "计算：中文单位")
    check(!latency.accepts("500s"), "计算：单位差一千倍要判错")
    check(latency.hint(for: "500s") != nil, "计算：单位错了要给提示")

    let rate = NumericAnswer(value: 2e6, unit: "bit", tolerance: .relative(0.01))
    check(rate.accepts("2Mbit"), "计算：兆前缀")
    check(rate.accepts("2*10^6"), "计算：科学计数法（乘幂写法）")
    check(rate.accepts("2e6"), "计算：科学计数法（e 写法）")
    check(rate.accepts("250000B"), "计算：字节换算成位")

    let ratio = NumericAnswer(value: 0.5, tolerance: .relative(0.02))
    check(ratio.accepts("1/2"), "计算：分数")
    check(ratio.accepts("50%"), "计算：百分数")
    check(ratio.accepts("0.499"), "计算：相对容差内")
    check(!ratio.accepts("0.6"), "计算：相对容差外")

    // MARK: 两条轨互不干扰

    var atom = SampleAtoms.des
    check(atom.recognition.mode == .drill && atom.production.mode == .study, "两条轨各自知道自己是哪条")
    check(atom.recognition.stage == 0 && atom.production.stage == 0,
          "两条轨的起始档位：刷从阶梯最低一档起步，练没有阶梯（出的是书上的原题，什么题就是什么题）")
    check(atom.recognition.topStep == 10 && atom.production.topStep == 6, "刷十个节点，练六个")

    atom.withTrack(.drill) { $0.record(.known, now: t0) }
    check(atom.production.step == 0, "刷答对不推进练的进度")
    check(atom.production.dueAt == .distantPast, "刷答对不改练的排期")

    var studied = SampleAtoms.des
    studied.withTrack(.study) { $0.record(.known, now: t0) }
    studied.withTrack(.study) { $0.record(.known, now: t0) }
    studied.recognition.lift(matching: studied.production, now: t0)
    check(studied.recognition.step > 0, "练答对把认得那条轨提上来")
    check(studied.recognition.stage == 3, "被提上来之后，刷这边直接用最高档的问法（自述）")

    var failedStudy = SampleAtoms.des
    failedStudy.withTrack(.drill) { $0.record(.known, now: t0); $0.record(.known, now: t0) }
    let stepBefore = failedStudy.recognition.step
    failedStudy.withTrack(.study) { $0.record(.unknown, now: t0) }
    check(failedStudy.recognition.step == stepBefore, "练答错不去压认得那条轨（同一次失误不惩罚两遍）")

    // MARK: 艾宾浩斯的节点

    var node = Track(mode: .drill)
    node.record(.known, now: t0)
    check(node.step == 1, "认识 → 往前走一个节点")
    check(node.dueAt == t0.addingTimeInterval(5 * 60), "第一个节点是 5 分钟")
    node.record(.known, now: t0)
    check(node.dueAt == t0.addingTimeInterval(30 * 60), "第二个节点是 30 分钟")
    node.record(.known, now: t0)
    check(node.dueAt == t0.addingTimeInterval(12 * 3600), "第三个节点是 12 小时")
    node.record(.known, now: t0)
    check(node.dueAt == t0.addingTimeInterval(24 * 3600), "第四个节点是 1 天")

    node.record(.fuzzy, now: t0)
    check(node.step == 3, "模糊 → 退回上一个节点")
    check(node.dueAt == t0.addingTimeInterval(12 * 3600), "模糊之后按退回去的那个节点排")

    node.record(.unknown, now: t0)
    check(node.step == 0, "不认识 → 回到起点")
    check(node.dueAt == t0, "刷里不认识：本轮内就该再撞见")

    var shallow = Track(mode: .drill)
    shallow.record(.known, now: t0)
    shallow.record(.fuzzy, now: t0)
    check(shallow.step == 1, "模糊不会一路掉到底 —— 掉到底是「不认识」的事")

    var brandNew = Track(mode: .drill)
    brandNew.record(.fuzzy, now: t0)
    check(brandNew.step == 0, "还没学会的东西按模糊，不会凭空得一个节点")

    var graduate = Track(mode: .drill)
    for _ in 0..<20 { graduate.record(.known, now: t0) }
    check(graduate.step == 10, "走到最后一个节点就不再往前")
    check(graduate.dueAt == t0.addingTimeInterval(60 * 24 * 3600), "最后一个节点是 60 天")
    check(graduate.isTop, "到顶了")

    // MARK: 练那条轨的行为一点没变（回归）

    var studyTrack = Track(mode: .study)
    studyTrack.record(.known, now: t0)
    check(studyTrack.dueAt == t0.addingTimeInterval(day), "练：答对排到明天，间隔表没动过")
    let stepBeforeHalf = studyTrack.step
    studyTrack.record(.fuzzy, now: t0)
    check(studyTrack.step == stepBeforeHalf, "练的半对：不升不降")
    check(studyTrack.dueAt == t0.addingTimeInterval(day), "练的半对：明天再来")
    studyTrack.record(.unknown, now: t0)
    check(studyTrack.step == 0, "练答错：回到起点")
    check(studyTrack.dueAt >= t0.addingTimeInterval(day - 1), "练答错：明天再说，不在本轮内重问")

    // MARK: 档位升降

    var ladder = Track(mode: .drill)
    ladder.record(.known, now: t0)
    ladder.record(.known, now: t0)
    check(ladder.stage == 1, "连着两次「认识」就升档")
    ladder.record(.unknown, now: t0)
    check(ladder.stage == 0, "不认识降一档")
    ladder.record(.unknown, now: t0)
    check(ladder.stage == 0, "降到本模式的下界就不再降")

    var broken = Track(mode: .drill)
    broken.record(.known, now: t0)
    broken.record(.fuzzy, now: t0)
    broken.record(.known, now: t0)
    check(broken.stage == 0, "中间插一次模糊，连击清零，升不了档")

    // MARK: 排期与队列

    var fresh = SampleAtoms.hashParams
    fresh.recognition.dueAt = t0.addingTimeInterval(10 * day)
    fresh.recognition.seen = 3
    let notDue = Scheduler.queue(mode: .drill, atoms: [fresh], limit: 10, now: t0)
    check(notDue.isEmpty, "没到期的不进队列")

    var flagged = SampleAtoms.birthday
    flagged.production.dueAt = t0.addingTimeInterval(30 * day)
    flagged.production.seen = 5
    flagged.flaggedForStudy = t0
    // 练只出教辅原题，所以排队得告诉它「这两个知识点库里有原题」——
    // 不告诉的话它俩根本进不了练的队列，这一段就测了个寂寞。
    let studyQueue = Scheduler.queue(mode: .study, atoms: [fresh, flagged], limit: 10, now: t0,
                                     stocked: [fresh.id, flagged.id])
    check(studyQueue.first?.id == flagged.id, "刷里答错的排在练的队首，且不管到没到期")

    let excluded = Scheduler.queue(mode: .drill, atoms: [SampleAtoms.des], limit: 10,
                                   now: t0, excluding: [SampleAtoms.des.id])
    check(excluded.isEmpty, "今天在另一条模式里碰过的，不在这条模式出现")

    // 但「刷里答错」这个标记要能穿透互斥 —— 否则最该去练的那几个，
    // 恰好因为「今天刷过」被一刀切掉，联动就成了摆设。
    var justFailed = SampleAtoms.collision
    justFailed.flaggedForStudy = t0
    let stillListed = Scheduler.queue(mode: .study, atoms: [justFailed], limit: 5,
                                      now: t0, excluding: [justFailed.id], stocked: [justFailed.id])
    check(stillListed.count == 1, "刷里答错的，当天照样能进练的队列（补课不算重复考）")

    let cram = Scheduler.cram(mode: .drill, atoms: SampleAtoms.all,
                              chapter: "第 3 章 · 消息认证", limit: 10)
    check(!cram.isEmpty, "突击模式按章节挑得出题")
    check(cram.allSatisfy { $0.chapter == "第 3 章 · 消息认证" }, "突击模式只出这一章")

    let logs = [
        ReviewLog(at: t0, atomID: fresh.id, mode: .drill, kind: .choice, outcome: .right),
        ReviewLog(at: t0, atomID: flagged.id, mode: .study, kind: .numeric, outcome: .wrong),
    ]
    let touched = Scheduler.touchedToday(logs, now: t0)
    check(touched[fresh.id] == .drill && touched[flagged.id] == .study, "当天碰过的记得住是在哪条模式")

    // MARK: 造题

    let pool = SampleAtoms.all
    var rng = SeededGenerator(seed: 42)
    for kind in ItemKind.allCases {
        let target = kind == .numeric ? SampleAtoms.keyCount : SampleAtoms.des
        guard target.supports(kind) else { continue }
        let item = ItemFactory.make(kind, for: target, pool: pool, using: &rng)
        check(item != nil, "造得出「\(kind.label)」题")
        check(item.map { !$0.payload.prompt.isEmpty } ?? false, "「\(kind.label)」题有题面")
    }

    if let choice = ItemFactory.make(.choice, for: SampleAtoms.avalanche, pool: pool, using: &rng),
       case .choice(let prompt, _, _) = choice.payload {
        check(prompt.contains(PromptText.blankToken), "选择题的题干是把关键词挖掉的那句要点")
    } else {
        check(false, "选择题造不出来")
    }

    if let choice = ItemFactory.make(.choice, for: SampleAtoms.des, pool: pool, using: &rng),
       case .choice(_, let options, let index) = choice.payload {
        check(options.count == 4, "选择题正好四个选项")
        check(Set(options).count == 4, "四个选项互不相同")
        check(options.indices.contains(index), "正确答案的下标有效")
    } else {
        check(false, "选择题造不出来")
    }

    // 判断题出真出假都行，但「正确说法」永远得是要点原文。
    var trues = 0, falses = 0
    for seed in UInt64(1)...40 {
        var r = SeededGenerator(seed: seed)
        guard let judge = ItemFactory.make(.judge, for: SampleAtoms.des, pool: pool, using: &r),
              case .judge(let statement, let isTrue, let correction) = judge.payload else { continue }
        if isTrue { trues += 1; check(statement == correction, "真陈述就是要点原文") } else { falses += 1 }
    }
    check(trues > 0 && falses > 0, "判断题真假都出得来（全出假的话，读着别扭的就是错的）")

    let distractors = ItemFactory.distractors(
        for: SampleAtoms.des.points[1], atom: SampleAtoms.des, pool: pool, limit: 3, using: &rng)
    check(distractors.count == 3, "凑得齐三个干扰项")
    check(!distractors.contains("56 位"), "干扰项里不会混进正确答案")

    // MARK: 刷的一轮 —— 当堂过关

    let drillAtoms = [SampleAtoms.des, SampleAtoms.hashParams, SampleAtoms.smAlgorithms]
    let drillSource = StubSource(drillAtoms)
    let drill = DrillSession(title: "测试", atoms: drillAtoms, source: drillSource)
    check(drill.plannedCount == 3, "刷：一个知识点一道题")
    check(drill.newCount == 3, "刷：三个都是新学的")
    check(drill.requiredPasses(SampleAtoms.des.id) == 2, "刷：新学的要连着两次「认识」才过关")

    let firstKind = drill.current?.kind
    let unknownVerdict = drill.submit(.unknown, now: t0)
    check(unknownVerdict?.outcome == .wrong, "刷：不认识记成错")
    check(unknownVerdict?.log.grade == .unknown, "刷：三档记进流水")
    check(unknownVerdict?.log.wasNew == true, "刷：记下这次是新学")
    check(unknownVerdict?.atom.flaggedForStudy == nil,
          "刷：第一次见面答不上来是必然的，不打「待攻克」")
    check(drill.remaining == 3, "刷：不认识不算过关")
    check(drill.queue.contains { $0.atom.id == unknownVerdict?.atom.id }, "刷：不认识的排回队列了")
    if let again = drill.queue.first(where: { $0.atom.id == unknownVerdict?.atom.id }) {
        check(again.kind != firstKind, "刷：换一种问法再考")
    }

    // 新学的：认识一次还不算完
    let soloAtom = SampleAtoms.avalanche
    let soloSource = StubSource([soloAtom])
    let solo = DrillSession(title: "单个", atoms: [soloAtom], source: soloSource)
    _ = solo.submit(.known, now: t0)
    check(!solo.isFinished, "刷：新学的认识一次还不算完")
    check(solo.passesLeft(soloAtom.id) == 1, "刷：还差一关")
    _ = solo.submit(.known, now: t0)
    check(solo.isFinished, "刷：连着两次认识才收工")

    let broken2 = DrillSession(title: "单个", atoms: [soloAtom], source: soloSource)
    _ = broken2.submit(.known, now: t0)
    _ = broken2.submit(.fuzzy, now: t0)
    check(broken2.passesLeft(soloAtom.id) == 2, "刷：中间一次模糊，连击清零重新来")
    check(!broken2.isFinished, "刷：模糊不算过关")
    check(broken2.combo == 0, "刷：连击只被「认识」续上")

    // MARK: 回顾：这一轮答过的都留着，而且只留不改

    let lookbackAtoms = [SampleAtoms.des, SampleAtoms.hashParams]
    let lookbackSource = StubSource(lookbackAtoms)
    let lookback = DrillSession(title: "回顾", atoms: lookbackAtoms, source: lookbackSource)
    check(lookback.past.isEmpty, "回顾：一道没答的时候是空的（界面上那个按钮也该是灰的）")

    let lookbackFirst = lookback.current
    _ = lookback.submit(.fuzzy, chose: "分组密码", now: t0)
    check(lookback.past.count == 1, "回顾：答一道记一条")
    check(lookback.past.first?.log.grade == .fuzzy, "回顾：按的哪一档记着")
    check(lookback.past.first?.log.answer == "分组密码", "回顾：你当时按的是哪个也记着")
    check(lookback.past.first?.question.id == lookbackFirst?.id, "回顾：记的是当时那一道")
    // **存的必须是当时那一版题面**：选项每次出题都重洗，
    // 事后回库里捞出来的顺序跟你看到的不是一个，「我选的是第 2 个」会指错人。
    if case .choice(_, let shownOptions, _) = lookbackFirst?.item.payload,
       case .choice(_, let keptOptions, _) = lookback.past.first?.question.item.payload {
        check(shownOptions == keptOptions, "回顾：选项顺序跟你当时看到的一模一样")
    }

    // 同一个知识点答三次就该有三条 ——「不认识 → 模糊 → 认识」正是这一轮发生的事，不去重
    var guardCount = 0
    while !lookback.isFinished, guardCount < 30 {
        guardCount += 1
        _ = lookback.submit(.known, now: t0)
    }
    check(lookback.past.count == lookback.attempts, "回顾：答了几次就有几条，一条不落")
    let desEntries = lookback.past.filter { $0.atom.id == SampleAtoms.des.id }
    check(desEntries.count >= 2, "回顾：同一个知识点答过几次就排几条，不去重")
    check(desEntries.first?.log.grade == .fuzzy && desEntries.last?.log.grade == .known,
          "回顾：按时间顺序排，看得出「模糊 → 认识」这条线")

    // 翻回顾**不许动任何东西**。翻完回来只重置计时器（不然这张卡的用时变成你翻历史的时间）。
    let frozen = DrillSession(title: "冻着", atoms: [SampleAtoms.avalanche], source: soloSource)
    _ = frozen.submit(.fuzzy, now: t0)
    let queueBefore = frozen.queue.map(\.id)
    let passesBefore = frozen.passes
    let attemptsBefore = frozen.attempts
    let pastBefore = frozen.past.count
    frozen.restartClock()
    check(frozen.queue.map(\.id) == queueBefore, "回顾：翻一遍，队列一个字节都不许变")
    check(frozen.passes == passesBefore, "回顾：过关计数不许变")
    check(frozen.attempts == attemptsBefore, "回顾：作答次数不许变")
    check(frozen.past.count == pastBefore, "回顾：记录本身也不许变")

    // 练那边的回顾要带着**你自己写的那段** —— 那才是练里值得回看的东西
    let writeAtom = SampleAtoms.hashParams
    let writeSource = StubSource([writeAtom])
    let writing = StudySession(title: "写", atoms: [writeAtom], source: writeSource)
    let writtenKind = writing.current?.kind
    _ = writing.submit(.half, answer: "我写的那一段", scratch: "100×99/2",
                       pointHits: ["甲": true, "乙": false], now: t0)
    check(writing.past.count == 1, "回顾：练也记")
    check(writing.past.first?.log.answer == "我写的那一段", "回顾：你写的那段留着")
    check(writing.past.first?.log.scratch == "100×99/2", "回顾：草稿也留着")
    check(writing.past.first?.log.pointHits?["甲"] == true, "回顾：要点勾了哪几条留着")
    check(writing.past.first?.log.outcome == .half, "回顾：练看的是对错，不是档位")
    check(writing.past.first?.kind == writtenKind, "回顾：题型是当时那道题的")

    // 复习的老朋友：一关就够
    var seenAtom = SampleAtoms.collision
    seenAtom.withTrack(.drill) { $0.record(.known, now: t0.addingTimeInterval(-3600)) }
    let reviewSource = StubSource([seenAtom])
    let review = DrillSession(title: "复习", atoms: [seenAtom], source: reviewSource)
    check(review.newCount == 0, "刷：见过的不算新学")
    check(review.requiredPasses(seenAtom.id) == 1, "刷：复习的老朋友一关就够")
    _ = review.submit(.known, now: t0)
    check(review.isFinished, "刷：复习的认识一次就走")

    let flagRound = DrillSession(title: "复习", atoms: [seenAtom], source: reviewSource)
    let flagVerdict = flagRound.submit(.unknown, now: t0)
    check(flagVerdict?.atom.flaggedForStudy != nil,
          "刷：见过、认过，结果还是认不出来 —— 这才打「待攻克」")

    // 把开头那一轮走完，看结算
    var loops = 0
    while !drill.isFinished, loops < 200 {
        loops += 1
        _ = drill.submit(.known, now: t0)
    }
    check(drill.isFinished, "刷：全认识就结束")
    let drillReport = drill.report(now: t0.addingTimeInterval(120))
    check(drillReport.firstTry == 2, "刷：一遍过只算没栽过跟头的")
    check(drillReport.newCount == 3, "刷：结算报出这轮学了几个新的")

    // MARK: 练的一轮

    let studyAtoms = [SampleAtoms.keyCount, SampleAtoms.birthday]
    let studySource = StubSource(studyAtoms)
    let study = StudySession(title: "测试", atoms: studyAtoms, source: studySource)
    check(study.plannedCount == 2, "练：一个知识点一道题")
    let studyFirst = study.current
    let rightVerdict = study.submit(.right, answer: "4950", scratch: "100×99/2", now: t0)
    check(rightVerdict?.item.track?.step == 1, "练：答对，这道书上的题自己的进度升格")
    check(rightVerdict?.atom.recognition.step ?? 0 >= 1, "练：答对顺带把认得那条轨提上来")
    check(rightVerdict?.log.scratch == "100×99/2", "练：草稿写进流水")
    check(study.current?.id != studyFirst?.id, "练：答完就走下一题，不在本轮内重问")

    let missVerdict = study.submit(.wrong, now: t0)
    check(missVerdict?.item.track?.dueAt ?? t0 > t0, "练：答错，这道题排到以后，不是现在")
    check(study.phase == .recap, "练：答完进入「合上书复述」")
    check(study.current?.kind == .recall, "练：复述阶段出的是回忆题")
    let recapVerdict = study.submit(.right, now: t0)
    check(recapVerdict?.atom.production.step == 0 && recapVerdict?.item.track == nil,
          "练：复述不加分 —— 刚看过答案，答得上来说明不了什么")
    check(study.isFinished, "练：复述完就结束")

    let studyReport = study.report(now: t0.addingTimeInterval(600))
    check(studyReport.solved == 1, "练：结算看独立做出来几个")
    check(studyReport.comingBackTomorrow == 1, "练：结算报出明天还会回来几个")

    // MARK: 一个知识点刷完之后，练那边还认得它是待办

    var linked = SampleAtoms.avalanche
    linked.withTrack(.drill) { $0.record(.known, now: t0); $0.record(.known, now: t0) }
    let stillDue = Scheduler.queue(mode: .study, atoms: [linked], limit: 5, now: t0,
                                   stocked: [linked.id])
    check(stillDue.count == 1, "刷得再熟，练那边照样把它当没做过 —— 认得出不等于写得出")

    // MARK: 导入格式要宽容

    let lenient = """
    {"chapter": "第 2 章", "atoms": [
      {"title": "只有标题的知识点"},
      {"title": "正常的", "kind": "fact", "statement": "一句话",
       "points": [{"text": "DES 分组是 64 位", "keyword": "64 位", "distractors": ["56 位"]}],
       "numeric": [{"prompt": "几位？", "value": 64, "tolerance": "exact"}],
       "items": [{"kind": "choice", "prompt": "原题", "options": ["A", "B"], "answer": "B", "note": "解析"}]},
      {"title": "关键词写串了", "points": [{"text": "分组是 64 位", "keyword": "128 位"}]},
      {"statement": "没有标题"}
    ]}
    """.data(using: .utf8)!
    let imported = try! Importer.parse(lenient)
    check(imported.atoms.count == 3, "导入：缺字段的照收，只有没标题的那条被丢掉")
    check(imported.atoms[0].kind == .concept, "导入：没写 kind 就按概念算")
    check(imported.atoms[0].chapter == "第 2 章", "导入：章节从整份文件继承")
    check(imported.items.count == 1, "导入：手写原题进得来")
    check(imported.items[0].origin == .manual, "导入：手写原题标成 manual，出题时优先用")
    if case .choice(_, _, let answerIndex) = imported.items[0].payload {
        check(answerIndex == 1, "导入：答案写文字也能对上选项下标")
    } else {
        check(false, "导入：选择题解析错了")
    }
    check(imported.problems.count == 2, "导入：坏掉的条目要报出来，不能悄悄丢")
    check(imported.problems.contains { $0.contains("找不到关键词") }, "导入：关键词对不上要指名道姓")
    check(imported.atoms[1].numeric.first?.answer.tolerance == .exact, "导入：容差的三种写法都收")

    // MARK: 正确答案是哪个选项（模型爱写「B」，别为这个丢题）

    let 四选项 = ["序列密码", "分组密码", "散列码", "随机码"]
    func 对上(_ answer: String) -> Int? { Importer.answerIndex(of: answer, in: 四选项) }

    check(对上("分组密码") == 1, "认答案：选项原文照旧认得")
    check(对上("B") == 1, "认答案：光写一个字母也认 —— 模型十次有八次就是这么回的")
    check(对上("(B)") == 1 && 对上("（B）") == 1, "认答案：字母加括号，全角半角都认")
    check(对上("B.") == 1 && 对上("B、") == 1, "认答案：字母后面带个点或顿号，照认")
    check(对上("选B") == 1 && 对上("答案：B") == 1, "认答案：「选B」「答案：B」这种话里的字母也抠得出来")
    check(对上("正确答案是 b") == 1, "认答案：小写字母一样认")
    check(对上("B. 分组密码") == 1, "认答案：字母和原文一起写，剥掉标号照样对得上")
    check(对上("  分组密码 ") == 1 && 对上("分组密码。") == 1, "认答案：前后空格、结尾标点不算数")
    check(Importer.answerIndex(of: "分组密码", in: ["A. 序列密码", "B. 分组密码"]) == 1,
          "认答案：反过来，选项自己带着「B.」标号时也对得上")

    check(对上("E") == nil, "认答案：四个选项却说选 E —— 宁可丢掉也不许瞎指一个")
    check(对上("散列") == nil, "认答案：只对上半截不算，别猜")
    check(对上("3") == nil,
          "认答案：纯数字**不当序号猜** —— 从 0 数还是从 1 数一半一半，猜错就是把答案键写反了，比丢一道题坏得多")
    check(Importer.answerIndex(of: "A 类地址的首字节是 0", in: ["主机号全 0", "网络号全 1"]) == nil,
          "认答案：恰好以 A 开头的一整句话不算「选 A」")

    // 这道是用户库里真有的题：问「下列命题中有几个正确」，四个选项就是 1/2/3/4。
    let 数字选项 = ["1", "2", "3", "4"]
    check(Importer.answerIndex(of: "2", in: 数字选项) == 1,
          "认答案：选项本身就是 1/2/3/4 时，答案「2」认的是**选项原文**，不是「第 2 个」—— 顺序反了就差一位，还不报错")
    check(Importer.answerIndex(of: "B", in: 数字选项) == 1, "认答案：选项是数字时，写字母照样认")

    let 认得出来 = """
    {"atoms": [{"title": "DES", "items": [
      {"kind": "choice", "prompt": "DES 采用的密码类型是（　）。",
       "options": ["序列密码", "分组密码", "散列码", "随机码"], "answer": "B"},
      {"kind": "choice", "prompt": "一句很长很长的题面，长到要被截断才摆得下去的那种",
       "options": ["甲", "乙"], "answer": "戊"},
      {"kind": "judge", "statement": "DES 是分组密码"}
    ]}]}
    """.data(using: .utf8)!
    let 捞回来 = try! Importer.parse(认得出来)
    check(捞回来.items.count == 2, "导入：答案写「B」的那道题进得来了 —— 原来整道被丢掉")
    check(捞回来.problems.contains { $0.contains("戊") && $0.contains("一句很长很长") },
          "导入：丢一道题要说清是**哪道** —— 报错里带上题面和它回的那个答案")
    check(捞回来.problems.contains { $0.contains("对是错") },
          "导入：判断题没说对错时先当成「对」，但要说一声 —— 猜反了整道题就是反的")
    check(捞回来.droppedItems["DES"] == 1,
          "导入：丢了几道题要**数出来** —— 抽完那一屏要摆的就是这个数，光有一串毛病没人会读")

    // 老的待审文件里没有「丢了几道」这个键。待审是逐条解码的，
    // 一条读不出来就整条丢掉 —— 加字段要是把老的全抹了，等于替人清了队列。
    let 老待审 = """
    [{"id": "E4D0C4C2-0001-4000-8000-000000000001",
      "atom": {"id": "E4D0C4C2-0002-4000-8000-000000000002", "title": "老知识点",
               "kind": "fact", "createdAt": "2026-09-01T00:00:00Z",
               "recognition": {"mode": "drill", "stage": 0},
               "production": {"mode": "study", "stage": 2}},
      "items": [], "batch": "E4D0C4C2-0003-4000-8000-000000000003",
      "origin": "老文件", "problems": [], "createdAt": "2026-09-01T00:00:00Z"}]
    """.data(using: .utf8)!
    let 老的 = (try? Library.decoder.decode([Lenient<Pending>].self, from: 老待审))?.compactMap(\.value) ?? []
    check(老的.count == 1, "待审：加了「丢了几道」之后，老的待审文件照样读得出来，一条都不许少")
    check(老的.first?.atom.title == "老知识点", "待审：老条目的内容一个字不变")
    check(老的.first?.droppedItems == nil, "待审：老条目没这个数，就是没有 —— 不许硬编一个 0 装作知道")

    // MARK: 端到端

    runEndToEnd(check: { check($0, $1) })
    runSync()
    runLetters()
    runMastery()
    runStudyFlag()
    runEarlyQuit()
    runEasy()
    runTutorContext()
    runFigureBlocks()
    runExtraGroup()

    // MARK: 每天的量

    let quotaDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-quota-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: quotaDir) }
    let quotaLib = Library(directory: quotaDir)

    quotaLib.replaceAll(SampleAtoms.all)          // 八个全新的
    quotaLib.dailyNewLimit = 3
    quotaLib.dailyReviewLimit = 0
    check(quotaLib.queue(.drill).count == 3, "配额：每天新学不超过上限")
    check(quotaLib.todayPlan().newLeft == 3, "配额：首页显示今天还能学几个")

    var dueOnes: [Atom] = []
    for sample in SampleAtoms.all.prefix(5) {
        var copy = sample
        copy.id = UUID()
        copy.withTrack(.drill) { $0.record(.known, now: t0.addingTimeInterval(-30 * day)) }
        dueOnes.append(copy)
    }
    quotaLib.replaceAll(dueOnes)
    quotaLib.dailyNewLimit = 0
    quotaLib.dailyReviewLimit = 2
    let capped = quotaLib.queue(.drill)
    check(capped.count == 2, "配额：每天复习不超过上限")
    check(capped.allSatisfy { !$0.recognition.isNew }, "配额：装的是到期复习，不是新的")

    quotaLib.dailyReviewLimit = 0
    check(quotaLib.queue(.drill).count == 5, "配额：复习上限填 0 就是不限")

    let forecast = quotaLib.forecast(days: 7)
    check(forecast.count == 7, "未来七天的复习量算得出来")
    check(forecast[0].count == 5, "已经过期的都算在今天头上")

    // MARK: 读得进老题库（题型删掉之后）

    let legacyDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-legacy-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: legacyDir) }

    // 一份老文件：进度轨记着 lastKind = blank（题型已经删了）、还带着
    // 早就不存在的 halfStep 字段，库里存着一道 blank 题。
    // 这几个过时的东西是**故意留在这儿**的，它们就是这段要测的东西，别清理。
    let legacyAtomID = UUID()
    let legacy = """
    {"atoms": [{
        "id": "\(legacyAtomID.uuidString)", "title": "老知识点", "kind": "fact",
        "statement": "一句话", "points": [], "numeric": [], "tags": [], "chapter": "老章",
        "createdAt": "2026-01-01T00:00:00Z",
        "source": {"label": "", "path": "", "anchor": ""},
        "recognition": {"mode": "drill", "box": 3, "stage": 1, "dueAt": "2026-01-02T00:00:00Z",
                        "seen": 9, "wrong": 2, "streak": 1, "halfStep": false, "lastKind": "blank"},
        "production": {"mode": "study", "box": 2, "stage": 2, "dueAt": "2026-01-05T00:00:00Z",
                       "seen": 4, "wrong": 1, "streak": 0, "halfStep": false}
      }],
      "items": [
        {"id": "\(UUID().uuidString)", "atomID": "\(legacyAtomID.uuidString)", "kind": "blank",
         "origin": "derived", "note": "", "retired": false, "createdAt": "2026-01-01T00:00:00Z",
         "stats": {"shown": 3, "firstTryHits": 1, "totalSeconds": 30, "flagged": false},
         "payload": {"blank": {"prompt": "老题 ____", "answers": ["答案"]}}},
        {"id": "\(UUID().uuidString)", "atomID": "\(legacyAtomID.uuidString)", "kind": "judge",
         "origin": "manual", "note": "", "retired": false, "createdAt": "2026-01-01T00:00:00Z",
         "stats": {"shown": 1, "firstTryHits": 1, "totalSeconds": 5, "flagged": false},
         "payload": {"judge": {"statement": "老判断题", "isTrue": true, "correction": "老判断题"}}}
      ]}
    """
    try! legacy.data(using: .utf8)!.write(to: legacyDir.appendingPathComponent("knowledge.json"))

    let migrated = Library(directory: legacyDir)
    check(migrated.atoms.count == 1, "迁移：认不出的题型不会连累知识点")
    if let atom = migrated.atom(legacyAtomID) {
        check(atom.recognition.seen == 9 && atom.recognition.wrong == 2, "迁移：做过多少次、错过多少次，一条没丢")
        check(atom.recognition.step == 4, "迁移：老的第 3 格（1 天）换算成新的第 4 个节点（1 天）")
        check(atom.recognition.dueAt == ISO8601DateFormatter().date(from: "2026-01-02T00:00:00Z"),
              "迁移：排期原样保留，一秒没动")
        check(atom.recognition.lastKind == nil, "迁移：记着的老题型当没有，不抛错")
        check(atom.production.step == 2, "迁移：练那条轨的间隔表没动过，盒号就是节点号")
    } else {
        check(false, "迁移：知识点没了")
    }
    check(migrated.items(of: legacyAtomID).count == 1, "迁移：填空题被丢掉，别的题留着")
    check(migrated.items(of: legacyAtomID).first?.kind == .judge, "迁移：留下的是那道判断题")
    check(migrated.errorMessage == nil, "迁移：不该弹「题库读取失败」")

    // MARK: 落盘格式

    // MARK: 公式换字（LaTeX → 直接能看的普通字）

    check(MathText.plain("x^2") == "x²", "公式：单个上标")
    check(MathText.plain("x^{2n}") == "x²ⁿ", "公式：成组的上标")
    check(MathText.plain("2 \\times 10^{-8}") == "2 × 10⁻⁸", "公式：乘号和负指数")
    check(MathText.plain("H_2O") == "H₂O", "公式：下标")
    check(MathText.plain("\\log_2 n") == "log₂ n", "公式：函数名当普通词留着")
    check(MathText.plain("x^q") == "x^q", "公式：上标里没有 q 这个字，退回原样写法")
    check(MathText.plain("x^{2+q}") == "x^(2+q)", "公式：一个字换不成小字，整段就都不换")
    check(MathText.plain("\\frac{1}{2}") == "½", "公式：二分之一有专门的字")
    check(MathText.plain("\\frac{n}{2}") == "n/2", "公式：简单分式不加括号")
    check(MathText.plain("\\frac{a+b}{c}") == "(a+b)/c", "公式：分子是个式子就得加括号")
    check(MathText.plain("\\sqrt{2}") == "√2", "公式：根号")
    check(MathText.plain("\\sqrt{x+1}") == "√(x+1)", "公式：根号下是个式子就加括号")
    check(MathText.plain("\\alpha \\le \\beta") == "α ≤ β", "公式：希腊字母和关系符")
    check(MathText.plain("A \\cap B \\subseteq C") == "A ∩ B ⊆ C", "公式：集合符号")
    check(MathText.plain("\\text{密钥长度} = 56") == "密钥长度 = 56", "公式：\\text 里的中文原样出来")
    check(MathText.plain("\\left( a + b \\right)") == "( a + b )", "公式：\\left \\right 自己不占字")
    check(MathText.plain("\\overline{x}") == "x\u{0305}", "公式：上标记盖在字头上")
    check(MathText.plain("\\foo{x}") == "\\foo{x}", "公式：不认识的命令原样留着，不瞎猜也不吞掉")
    check(MathText.plain("2 + 3 = 5") == "2 + 3 = 5", "公式：没有命令的式子一个字不动")
    check(MathText.plain("\\lim_{x \\to 0} f(x)") == "lim_(x→0) f(x)",
          "公式：命令名后面那个空格是分隔符，不是真空格 —— 不吃掉就成了「→ 0」")
    check(MathText.plain("\\log x") == "log x", "公式：函数名后面的空格反过来要留，粘成 logx 更难认")
    check(MathText.plain("外部输入 \\xrightarrow{拼接} 某个解释器的语句 \\Rightarrow 被劫持")
          == "外部输入 —拼接→ 某个解释器的语句 ⇒ 被劫持", "公式：带字的长箭头，字摆在箭中间")
    check(MathText.plain("A \\xrightarrow[慢]{快} B") == "A —快→ B",
          "公式：长箭头底下那个标签跳过不读，一行摆不下两个")
    check(MathText.plain("\\overset{def}{=}") == "=(def)", "公式：骑在头上的字摊到括号里")
    check(MathText.plain("\\binom{n}{k}") == "C(n,k)", "公式：组合数")
    check(MathText.plain("a \\not= b") == "a ≠ b", "公式：\\not= 有现成的字")
    check(MathText.plain("x \\not\\in S") == "x ∉ S", "公式：\\not\\in 也有")
    check(MathText.plain("P(A \\mid B)") == "P(A ∣ B)", "公式：条件概率那道竖线")
    check(MathText.plain("\\rm{ABC}") == "ABC", "公式：老式字体开关只扔命令不扔字")

    // MARK: 什么样的要点能拿来出判断题和选择题

    // 解题步骤不行：单独拎出来没交代「哪个根式」，人无从判断。
    // 更糟的是关键词往往是个动词，换成干扰项就成了病句 ——
    // 「将根式洛必达法则为…」不用懂也知道选错，等于把答案写在脸上。
    let stepPoint = KeyPoint(text: "将根式展开为 $x+\\frac{a+b+c}{2}+o(1)$",
                             keyword: "展开", distractors: ["洛必达法则", "夹逼定理"])
    check(!stepPoint.standsAlone, "出题门槛：以「将」开头的解题步骤，单独拎出来不成立")
    check(!stepPoint.quizzable, "出题门槛：解题步骤出不了判断题")
    check(stepPoint.twisted(with: "洛必达法则") == nil, "出题门槛：拼不出病句，宁可一道都不出")

    // 但「把…称为…」是**定义**不是步骤。只看开头那个动词会误伤 ——
    // 实测在网络安全题库上就误伤了一条。
    let definition = KeyPoint(text: "把明文中的字母重新排列而成的密码称为置换密码",
                              keyword: "置换密码", distractors: ["代换密码"])
    check(definition.standsAlone, "出题门槛：「把…称为…」是定义，不是步骤，别误伤")
    check(definition.quizzable, "出题门槛：定义照样能出判断题")

    // 关键词得是答案，不能是名头。「结果为 X」里该挖的是 X 不是「结果」。
    let labelled = KeyPoint(text: "∫f(x)dx 的结果为 (1/3)(1+x²)^(3/2)+C",
                            keyword: "结果", distractors: ["(1/2)(1+x²)^(1/2)+C"])
    check(!labelled.keywordIsValue, "出题门槛：关键词后面紧跟着「为」，那它是名头不是答案")
    check(!labelled.quizzable, "出题门槛：名头换成公式会拼出胡话，不许出")

    // 长短差一倍多的经典干扰项不许误伤 —— 这是当初试过按长短判、被否掉的那条
    let classic = KeyPoint(text: "连续是可导的必要不充分条件",
                           keyword: "必要不充分", distractors: ["充要"])
    check(classic.quizzable, "出题门槛：「必要不充分」换「充要」是最经典的干扰项，不许拦")
    check(classic.twisted(with: "充要") == "连续是可导的充要条件", "出题门槛：换出来的假陈述像模像样")

    // 自己生不出题的知识点：**刷里该出局，练里得留下**。
    // 教辅原题归练之后，「库里有存货」这条只对练成立了 —— 刷能不能出题，
    // 只看它自己的要点拼不拼得出来。实测用户库里有 12 个这样的知识点。
    var stepOnly = Atom(title: "根式极限")
    stepOnly.points = [stepPoint]
    check(stepOnly.availableKinds(in: .drill).isEmpty,
          "排队：要点全是解题步骤、又没有陈述公式的知识点，刷里一道题都出不了 —— 光能出自述题不算入场券")
    check(!Scheduler.hasQuestions(stepOnly, mode: .drill, stocked: []),
          "排队：刷里既生不出题，就该出局")
    check(Scheduler.hasQuestions(stepOnly, mode: .study, stocked: [stepOnly.id]),
          "排队：练里有教辅原题就得留下 —— 实测这条救回 12 个知识点")

    // MARK: 教辅原题只归练，刷里一次都见不着

    let bankDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-bank-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: bankDir) }
    let bank = Library(directory: bankDir)

    var textbook = Atom(title: "DES 的密码类型")
    textbook.chapter = "第 1 章"
    textbook.statement = "DES 采用的是分组密码"
    textbook.points = [KeyPoint(text: "DES 采用的密码类型是分组密码", keyword: "分组密码",
                                distractors: ["序列密码", "散列码", "随机码"])]
    // 档位推到「选择」那一档：不推的话刷只会去挑判断题，那道原题（选择）
    // 压根轮不上，这一段就测了个寂寞 —— 得让它正对着枪口。
    textbook.withTrack(.drill) { $0.stage = 1 }
    bank.replaceAll([textbook])
    let original = Item(atomID: textbook.id, kind: .choice, origin: .manual,
                        payload: .choice(prompt: "DES 采用的密码类型是（　）",
                                         options: ["序列密码", "分组密码", "散列码", "随机码"],
                                         answerIndex: 1),
                        note: "B。DES 是分组密码。")
    bank.store(original)

    check(bank.stocked(.drill).isEmpty, "原题归练：刷那边的存货表永远是空的")
    check(bank.stocked(.study).contains(textbook.id), "原题归练：练那边认得出它有原题")

    // 刷：照样出得了题，但那道原题一次都不该露面。
    // 出十二次是为了把「今天已经出过的不算数」「换个问法」这些绕道都走一遍。
    var drillOrigins: Set<Item.Origin> = []
    for _ in 0..<12 {
        guard let asked = bank.question(for: textbook, mode: .drill, avoiding: nil) else { continue }
        drillOrigins.insert(asked.item.origin)
    }
    check(!drillOrigins.isEmpty, "原题归练：刷照样出得了题（自己按要点拼的）")
    check(!drillOrigins.contains(.manual), "原题归练：刷里一次都撞不见教辅原题")

    // 练：第一道就是那道原题，**原样的**，题型也不改。
    let firstAsked = bank.question(for: textbook, mode: .study, avoiding: nil)
    check(firstAsked?.item.id == original.id, "原题归练：练里第一道就是教辅原题")
    check(firstAsked?.kind == .choice, "原题归练：原题是什么题型就什么题型")

    // **今天已经出过**那道原题之后，练里就没题了 —— 它不会现造一道来顶替。
    // （「今天出过的不算数」是老规矩：同一天里看见同一道题两次，考的是短期记忆。）
    var usedOriginal = original
    usedOriginal.stats.record(correct: true, firstTry: true, seconds: 3, now: .now)
    bank.store(usedOriginal)
    let itemsBefore = bank.items(of: textbook.id).count
    let laterAsked = bank.question(for: textbook, mode: .study, avoiding: nil)
    check(laterAsked == nil,
          "原题归练：库里那道原题今天已经出过了，练里就是没题 —— **绝不现造一道顶上**")
    check(bank.items(of: textbook.id).count == itemsBefore,
          "原题归练：问不出来也不许往库里塞东西 —— 现造是会落库的，这条得单独盯")

    // 没有教辅原题的知识点：**练里一道题都没有**，也不该进练的队列。
    var homegrown = Atom(title: "散列函数的抗碰撞性")
    homegrown.chapter = "第 1 章"
    homegrown.statement = "抗碰撞是指找不到两个散列值相同的输入"
    homegrown.points = [KeyPoint(text: "散列函数的抗碰撞性指找不到碰撞的输入对",
                                 keyword: "抗碰撞性", distractors: ["单向性", "雪崩效应"])]
    bank.add([homegrown])
    var studyAsked = 0
    for _ in 0..<12 where bank.question(for: homegrown, mode: .study, avoiding: nil) != nil {
        studyAsked += 1
    }
    check(studyAsked == 0, "原题归练：没有教辅原题的知识点，练里一道题都出不了 —— 绝不现造")
    check(bank.items(of: homegrown.id).allSatisfy { $0.origin != .manual },
          "原题归练：问不出来也不许往库里塞东西（现造会落库，这条要单独盯）")
    check(!Scheduler.hasQuestions(homegrown, mode: .study, stocked: bank.stocked(.study)),
          "原题归练：它根本不该排进练的队列 —— 只导过讲义、没导过题的章节，练那边就是空的")
    check(Scheduler.hasQuestions(homegrown, mode: .drill, stocked: bank.stocked(.drill)),
          "原题归练：但它在刷里好好的 —— 刷考的是要点，跟有没有原题无关")

    // 刷的阶梯现在有四档，遮挡回忆和自述都归刷。
    check(ItemKind.drillLadder == [.judge, .choice, .recall, .free],
          "刷练分家：刷的阶梯是判断 → 选择 → 遮挡回忆 → 自述，四档都是按知识点拼的")
    check(!ItemKind.drillLadder.contains(.numeric),
          "刷练分家：计算题不在刷的阶梯里 —— 它考的是算不是记，而且只可能来自教辅例题")
    // 一页全是题、没有讲解时，每道题挂的那条「知识点」只有一个名字 —— 那是归档标签，
    // 不是能背的东西。它身上那句陈述照样能凑出一道遮挡回忆题，得挡住。
    var labelOnly = Atom(title: "周期函数的判定")
    labelOnly.statement = "先把含根号的式子平方，找出两步迭代与一步的关系"
    check(labelOnly.availableKinds(in: .drill).isEmpty,
          "刷的入场券：只有名字和一句陈述、一条要点都没有的，进不了刷 —— 否则会冒出「合上书，说出『周期函数的判定』」")
    var withPoint = labelOnly
    withPoint.points = [KeyPoint(text: "若 f(x+T)=f(x) 恒成立，则 T 是周期", keyword: "周期",
                                 distractors: ["单调区间", "极值点"])]
    check(!withPoint.availableKinds(in: .drill).isEmpty,
          "刷的入场券：只要有一条要点，就进得了刷")
    var formulaOnly = Atom(title: "两点间距离公式")
    formulaOnly.formula = FormulaSpec(latex: "d=\\sqrt{(x_2-x_1)^2+(y_2-y_1)^2}", reading: "")
    check(!formulaOnly.availableKinds(in: .drill).isEmpty,
          "刷的入场券：光有一个公式也算 ——「写出××的公式」正是刷该问的")

    check(homegrown.availableKinds(in: .study).isEmpty,
          "刷练分家：「自己生得出哪些题」只对刷有意义，练那边永远是空的")

    var laddered = homegrown
    laddered.withTrack(.drill) { $0.stage = 3 }
    let topAsked = bank.question(for: laddered, mode: .drill, avoiding: nil)
    check(topAsked?.item.origin == .derived, "刷练分家：刷出的每一道都是按要点拼的")
    check(topAsked?.kind == .free || topAsked?.kind == .recall,
          "刷练分家：档位推到顶时，刷问的是「自己说出来」，不再是四选一")

    // 分界线改了之后的一次性搬家：练那条轨挣来的进度要搬到刷那条轨上。
    var carried = SampleAtoms.des
    carried.withTrack(.study) { $0.step = 3; $0.stage = 0 }
    let beforeStage = carried.recognition.stage
    carried.recognition.carryStep(from: carried.production, now: t0)
    check(carried.recognition.step > 0,
          "搬家：遮挡回忆和自述改归刷之后，它们在练那边挣的进度要搬过来，不能作废")
    check(carried.recognition.step == 5,
          "搬家：按走完的比例换算 —— 练 6 个节点走到第 3 个，刷 10 个节点就落在第 5 个")
    check(carried.recognition.stage == beforeStage,
          "搬家：**只搬「记得多牢」，不碰档位** —— 一次性推到顶的话，一开 App 满屏都是要打字的题")
    check(carried.recognition.dueAt > t0, "搬家：搬完要重新排期，不能还挂着老的到期时间")

    var alreadyAhead = SampleAtoms.des
    alreadyAhead.withTrack(.drill) { $0.step = 8 }
    alreadyAhead.withTrack(.study) { $0.step = 1 }
    alreadyAhead.recognition.carryStep(from: alreadyAhead.production, now: t0)
    check(alreadyAhead.recognition.step == 8,
          "搬家：只往上提，不往下压 —— 刷那边已经走得更远就别动它")

    // MARK: 删题库：先抄一份，再动手

    let trashDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-trash-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: trashDir) }
    let trash = Library(directory: trashDir)
    trash.unmuteAll()

    var kept = Atom(title: "留着的")
    kept.subject = "线性代数"
    kept.chapter = "第 1 章"
    var doomed1 = Atom(title: "要删的一")
    doomed1.subject = "网络安全"
    doomed1.chapter = "第 1 章"
    doomed1.withTrack(.drill) { $0.record(.known, now: t0) }      // 身上带着进度
    var doomed2 = Atom(title: "要删的二")
    doomed2.subject = "网络安全"
    doomed2.chapter = "第 2 章"
    trash.replaceAll([kept, doomed1, doomed2])
    trash.store(Item(atomID: doomed1.id, kind: .judge, origin: .manual,
                     payload: .judge(statement: "随便一句", isTrue: true, correction: "")))

    let cost = trash.cost(of: trash.atoms(in: "网络安全"))
    check(cost.atoms == 2, "删：数得出要删几个知识点")
    check(cost.items == 1, "删：数得出跟着走几道题")
    check(cost.started == 1, "删：数得出其中几个已经开始记进度了（拦得住手的就是这个数）")

    trash.setSubjectMuted("网络安全", true)
    trash.setChapterMuted(subject: "网络安全", chapter: "第 2 章", true)

    let backup = trash.removeSubject("网络安全")
    check(backup != nil, "删：动手之前先抄了一份")
    check(trash.atoms.count == 1 && trash.atoms.first?.title == "留着的",
          "删：整门课没了，别的课一个不少")
    check(trash.items(of: doomed1.id).isEmpty, "删：挂在它下面的题跟着没")
    check(!trash.isSubjectMuted("网络安全"), "删：屏蔽名单里这门课也得清掉")
    check(!trash.isChapterMuted(subject: "网络安全", chapter: "第 2 章"),
          "删：章节的屏蔽也得清 —— 不清的话以后重导一份同名的会带着老状态回来，"
          + "表现是「导进来了却一道题都不出」")

    // 备份得是**真能救回来**的那种：改回 knowledge.json，重开，进度一个不丢。
    if let backup {
        try? FileManager.default.removeItem(at: trash.knowledgeURL)
        try? FileManager.default.copyItem(at: backup, to: trash.knowledgeURL)
        let restored = Library(directory: trashDir)
        check(restored.atoms.count == 3, "删：备份改回 knowledge.json，三个知识点全回来")
        check(restored.atom(doomed1.id)?.recognition.step == 1, "删：进度也回来了，不只是文字")
        check(restored.items(of: doomed1.id).count == 1, "删：题也回来了")
        // 文件在 trash 背后被换过了。真 App 回到前台时会先重读（`syncFromDisk`），这里照办 ——
        // 不重读的话下一次存盘会把文件里那几条当成「另一台机器新加的」并回来，那正是合并该干的事。
        trash.syncFromDisk()
    } else {
        check(false, "删：没抄成备份")
    }

    // 删一章：同一门课里别的章不动
    var chapterA = Atom(title: "甲"); chapterA.subject = "微积分"; chapterA.chapter = "第 1 章"
    var chapterB = Atom(title: "乙"); chapterB.subject = "微积分"; chapterB.chapter = "第 2 章"
    trash.replaceAll([chapterA, chapterB])
    check(trash.removeChapter("第 1 章", in: "微积分") != nil, "删：删得掉一章")
    check(trash.atoms.count == 1 && trash.atoms.first?.chapter == "第 2 章",
          "删：只删点名的那一章，隔壁那章不动")

    // 点名的东西根本不存在时：什么都别做，也别留下一个没用的备份
    let filesBefore = (try? FileManager.default.contentsOfDirectory(atPath: trashDir.path).count) ?? 0
    check(trash.removeSubject("没有这门课") == nil, "删：没这门课就什么都不做")
    let filesAfter = (try? FileManager.default.contentsOfDirectory(atPath: trashDir.path).count) ?? 0
    check(filesBefore == filesAfter, "删：空手而归的时候不留备份文件")

    // MARK: 题面和解析里的公式

    check(String(RichText.line("周期为 $2\\pi$").characters) == "周期为 2π", "题面：行内公式换成普通字")
    check(String(RichText.line("$x^2$ 在 $[0,1]$ 上连续").characters) == "x² 在 [0,1] 上连续",
          "题面：一行里几处公式都换")
    check(String(RichText.line("写成 scanf(\"%f\", weight);（不带 &）与带 & 的写法等价").characters)
          == "写成 scanf(\"%f\", weight);（不带 &）与带 & 的写法等价", "题面：正文里的 & 是字本身，不能当表格对齐点摊成空白（C 语言的取地址）")
    check(String(RichText.line("配置在 ~/Library 下").characters) == "配置在 ~/Library 下", "题面：正文里的 ~ 是字本身")
    check(!MathText.plain("a & b").contains("&"), "公式：$…$ 里的 & 照旧是对齐点，摊成空白")
    check(String(RichText.line("设 a_1 和 b_2 为常数").characters) == "设 a₁ 和 b₂ 为常数",
          "题面：**没包在 $ 里的公式也认** —— 教辅里一大半就是这么直接写的")
    check(String(RichText.line("lim_{x→0} sin x / x").characters) == "lim_(x→0) sin x / x",
          "题面：下标里有换不成小字的符号，退回括号写法，别半大半小")
    check(String(RichText.line("答案是 max{a,b,c}").characters) == "答案是 max{a,b,c}",
          "题面：**正文里的花括号是内容不是分组** —— 扔掉就成了 maxa,b,c，把原题改坏了")
    check(String(RichText.line("路径 C:\\Users\\ad").characters) == "路径 C:\\Users\\ad",
          "题面：不认识的反斜杠命令原样留着，别把路径吃了")
    check(String(RichText.line("**重点**内容").characters) == "**重点**内容",
          "题面：星号原样留着 —— 不认 Markdown，教辅原文一个字不许动")

    // MARK: 拼成 HTML 交给 MathJax

    let chat = """
    ### 为什么

    **DES** 是分组密码，$2^{56}$ 次就能破。

    - 明文按 64 位切块
    - 每块用同一把 `key`

    $$\\lim_{x\\to 0}\\frac{\\sin x}{x}=1$$
    """
    let page = RichText.html(chat)
    check(page.contains("<h5>为什么</h5>"), "拼 HTML：标题降两级，聊天框里别比正文大太多")
    check(page.contains("<strong>DES</strong>"), "拼 HTML：行内粗体变成标签")
    check(page.contains("<code>key</code>"), "拼 HTML：行内代码变成标签")
    check(page.contains("$2^{56}$"), "拼 HTML：**公式原样透出去** —— MathJax 要的是原文")
    check(page.contains("$$\\lim_{x\\to 0}\\frac{\\sin x}{x}=1$$"),
          "拼 HTML：整行公式走 display 模式")
    check(page.contains("class=\"li\""), "拼 HTML：列表项")
    check(!RichText.html("2 < 3 且 a > b").contains("<3"),
          "拼 HTML：普通字里的尖括号要转义，别被当成标签")

    // MARK: 什么时候请真排版出场

    check(!MathText.needsRealLayout("DES 采用的密码类型是（　）。"),
          "挑路：纯中文题面永远不开浏览器")
    check(!MathText.needsRealLayout("有效密钥长度是 $2^{56}$ 位"),
          "挑路：上标换成小字就完事了，为它开浏览器是浪费")
    check(!MathText.needsRealLayout("$\\alpha \\le \\beta$"),
          "挑路：希腊字母和关系符 Unicode 里都有")
    check(MathText.needsRealLayout("$\\frac{a+b}{c}$"),
          "挑路：分式要上下叠，换字排不出来")
    check(MathText.needsRealLayout("$\\lim_{x\\to 0}f(x)$"),
          "挑路：lim 的下标要骑在底下")
    check(MathText.needsRealLayout("lim_{x→0} f(x) = 1"),
          "挑路：裸写的也算 —— 换完还剩 _( 就说明塞不进小字")
    check(MathText.needsRealLayout("$\\int_0^1 x\\,dx$"),
          "挑路：积分的上下限要骑在符号上")

    check(MathText.delimited("$\\frac{a}{b}$") == "$\\frac{a}{b}$",
          "包公式：作者自己包好了就一个字不动")
    check(MathText.delimited("设 lim_{x→0}f(x)=∞，则") == "设 $lim_{x→0}f(x)=∞$，则",
          "包公式：中文给了天然的边界，夹在中间那段包起来")
    check(MathText.delimited("选项 (A)a=-4,b=2 是对的") == "选项 (A)a=-4,b=2 是对的",
          "包公式：没有 _ ^ \\ 就不包 —— 包了普通字母会被排成斜体变量")
    check(MathText.delimited("纯中文一句话") == "纯中文一句话", "包公式：没公式就原样")

    // MARK: 题面里混进来的选项要剥掉

    let doubled = """
    已知 I=5，则
    (A)a=-4.
    (B)a=4.
    (C)a=3.
    (D)a=-3.
    """
    check(PromptText.withoutOptionList(doubled, options: ["a=-4", "a=4", "a=3", "a=-3"]) == "已知 I=5，则",
          "剥选项：题面和选项按钮重复的那一段，剥掉")
    check(PromptText.withoutOptionList(doubled, options: []) == doubled,
          "剥选项：没有选项列表就不动 —— 那说明选项只存在题面里")
    check(PromptText.withoutOptionList("下列中 (A) 的说法对吗", options: ["对", "错"]) == "下列中 (A) 的说法对吗",
          "剥选项：只出现一个标号是题面在引用它，不许动")
    check(PromptText.withoutOptionList("(A)第一项\n(B)第二项", options: ["第一项", "第二项"]) == "(A)第一项\n(B)第二项",
          "剥选项：剥完啥也不剩就别剥，宁可重复也不能把题面弄没")
    check(String(RichText.line("没有公式的一句话").characters) == "没有公式的一句话", "题面：没公式就原样")

    // MARK: 把模型那段话拆成块

    let markdownSample = """
    ## 为什么选 B

    **DES** 是分组密码，理由有两条：

    - 明文按 64 位切块
    - 每块用同一把 `key`

    1. 先切块
    2. 再加密

    | 算法 | 分组长度 |
    | --- | --- |
    | DES | 64 |
    | AES | 128 |

    > 注意：56 位才是有效长度。

    ```text
    64 bit
    ```

    $$E = mc^2$$
    """
    let parsed = RichText.blocks(markdownSample)
    check(parsed.first == .heading(level: 2, text: "为什么选 B"), "拆块：## 是二级标题")
    check(parsed.contains(.paragraph("**DES** 是分组密码，理由有两条：")), "拆块：行内的粗体留给下一层，这里不动")
    check(parsed.contains(.bullet(depth: 0, text: "明文按 64 位切块")), "拆块：- 是列表项")
    check(parsed.contains(.numbered(depth: 0, label: "2.", text: "再加密")), "拆块：数字列表连序号一起")
    check(parsed.contains(.table(header: ["算法", "分组长度"],
                                 rows: [["DES", "64"], ["AES", "128"]])), "拆块：表格连表头一起")
    check(parsed.contains(.quote("注意：56 位才是有效长度。")), "拆块：> 是引用")
    check(parsed.contains(.code(language: "text", text: "64 bit")), "拆块：代码块里一个字不动")
    check(parsed.contains(.math("E = mc^2")),
          "拆块：$$ 整行公式**原样交出去** —— 换不换字由渲染那边定，当场换掉原文就没了")

    check(RichText.blocks("一句话。").count == 1, "拆块：普通一句话就是一段")
    check(RichText.blocks("上一句\n下一句") == [.paragraph("上一句\n下一句")],
          "拆块：连着的两行算一段，但换行留着（中文断行是有意的）")
    check(RichText.blocks("1、先切块") == [.numbered(depth: 0, label: "1.", text: "先切块")],
          "拆块：中文的「1、」也算有序列表")
    check(RichText.blocks("| 不是 | 表格") == [.paragraph("| 不是 | 表格")],
          "拆块：第二行不是 |---| 就不算表格，别把带竖线的话吞了")

    // MARK: 一行字里夹着的公式

    check(RichText.spans("质数 $p$ 的阶") == [.text("质数 "), .math("p"), .text(" 的阶")],
          "行内公式：$…$ 挑得出来")
    check(RichText.spans("代价是 $2^{32}$ 次") == [.text("代价是 "), .math("2^{32}"), .text(" 次")],
          "行内公式：挑出来是原样的 LaTeX，不当场换字")
    check(RichText.spans("设 \\(x_1\\) 为第一个") == [.text("设 "), .math("x_1"), .text(" 为第一个")],
          "行内公式：\\( \\) 这种写法也认")
    check(RichText.spans("一杯 $5 一份 $8 都有") == [.text("一杯 $5 一份 $8 都有")],
          "行内公式：钱不会被当成公式吞掉")
    check(RichText.spans("这句没有公式") == [.text("这句没有公式")], "行内公式：没有就整段都是字")

    // MARK: 模型写岔了，也不许整批全丢

    // 这三种写法模型天天犯：答案写成字母「B」、数字带着单位、真假写成中文。
    // 以前任意一条就能让整份 JSON 解不出来 —— 那一趟钱就白花了。
    let sloppy = """
    {"atoms": [
      {"title": "DES 的密码类型", "statement": "DES 是分组密码",
       "items": [{"kind": "choice", "prompt": "DES 属于（）",
                  "options": ["序列密码", "分组密码"], "answerIndex": "B", "note": "B。解析原文"}]},
      {"title": "整条都坏的", "points": "这里本该是个数组"},
      {"title": "两两通信的密钥数",
       "items": [{"kind": "numeric", "prompt": "100 人两两通信要几把钥匙",
                  "value": "4950 把", "unit": "把", "tolerance": "exact"},
                 {"kind": "judge", "statement": "DES 是序列密码", "isTrue": "错",
                  "correction": "DES 是分组密码"}]}
    ]}
    """
    let loose = try! Importer.parse(Data(sloppy.utf8))
    check(loose.atoms.count == 2, "宽容：一条读不出来只丢那一条，其余照收")
    check(loose.problems.contains { $0.contains("读不出来") }, "宽容：丢掉的那条必须报出来，不能悄悄丢")
    check(loose.items.count == 3, "宽容：三道题都收进来了")
    if case .choice(_, let looseOptions, let looseIndex)? = loose.items.first?.payload {
        check(looseOptions[looseIndex] == "分组密码", "宽容：答案写成字母「B」也认得")
    } else {
        check(false, "宽容：第一道该是选择题")
    }
    check(loose.items.first?.note == "解析原文", "宽容：解析开头那个「B。」照样剥掉")
    if case .numeric(_, let looseAnswer, _)? = loose.items.dropFirst().first?.payload {
        check(looseAnswer.value, 4950, "宽容：「4950 把」里的数字抠得出来")
    } else {
        check(false, "宽容：第二道该是计算题")
    }
    if case .judge(_, let looseTrue, _)? = loose.items.last?.payload {
        check(looseTrue == false, "宽容：真假写成中文「错」也认得")
    } else {
        check(false, "宽容：第三道该是判断题")
    }

    // MARK: 出题老师写的题（刷里有它就不再挖空）
    let teacherJSON = """
    {"atoms": [{"title": "有界性与点集有关", "statement": "函数的有界性与点集 X 有关",
      "points": [{"text": "函数的有界性与点集 X 有关", "keyword": "点集 X", "distractors": ["值域", "对应法则", "周期"]}],
      "quiz": [
        {"kind": "judge", "statement": "若 f(x) 在 (0,1) 上有界，则它在整个定义域上也有界", "isTrue": "错",
         "correction": "在子集上有界推不出在更大的集合上有界", "note": "1/x 在 (1,2) 有界，在 (0,1) 无界"},
        {"kind": "choice", "prompt": "f(x)=1/x 在下面哪个区间上有界？（　）",
         "options": ["(0,1)", "(1,2)", "(0,+∞)", "(-1,1)"], "answer": "B", "note": "离开 0 就有界"},
        {"kind": "free", "prompt": "说说为什么"},
        {"kind": "choice", "prompt": "没答案的题", "options": ["a", "b"]}
      ]}]}
    """
    let teacher = try! Importer.parse(Data(teacherJSON.utf8))
    let taught = teacher.atoms.first!
    check(taught.quizzes.count == 2, "出题老师：判断和选择收下，自述题和没答案的题不收")
    check(teacher.problems.contains { $0.contains("刷只收判断题和选择题") }, "出题老师：不收的自述题要说一声")
    check(teacher.problems.contains { $0.contains("没给答案") }, "出题老师：没答案的选择题要说一声")
    check(teacher.items.isEmpty, "出题老师：出的题挂在知识点身上，不混进书上的原题（练）")
    let nameOnly = try! Importer.parse(Data(#"{"atoms": [{"title": "求反函数（例 10）", "quiz": [{"kind": "judge", "statement": "x", "isTrue": true}]}]}"#.utf8))
    check(nameOnly.atoms.first?.quizzes.isEmpty == true && nameOnly.problems.contains { $0.contains("没收") },
          "出题老师：只是书上题目名字的条目，给它出的题不收，并且说一声 —— 没标的例题不进刷")
    let roundTrip = try! JSONDecoder().decode(Atom.self, from: JSONEncoder().encode(taught))
    check(roundTrip.quizzes == taught.quizzes, "出题老师：存盘再读回来，题一道不少")
    let noQuiz = try! JSONDecoder().decode(Atom.self, from: Data(#"{"title": "老知识点"}"#.utf8))
    check(noQuiz.quizzes.isEmpty, "出题老师：老题库里没有这一项，照样读得出来")

    let teachDir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-teach-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: teachDir) }
    let teachLib = Library(directory: teachDir)
    teachLib.replaceAll([taught])
    // 先塞一道以前挖空拼出来的判断题，看它还会不会露面。
    teachLib.store(Item(atomID: taught.id, kind: .judge, origin: .derived,
                        payload: .judge(statement: "函数的有界性与值域有关", isTrue: false,
                                        correction: "函数的有界性与点集 X 有关")))
    var judgeOrigins: Set<Item.Origin> = []
    for _ in 0..<6 {
        if let asked = teachLib.question(for: taught, kind: .judge) { judgeOrigins.insert(asked.item.origin) }
    }
    check(judgeOrigins == [.ai], "出题老师：写过判断题，刷里就只出它写的，以前挖空的那道不再露面")
    let choiceAsked = teachLib.question(for: taught, kind: .choice)
    if case .choice(_, let options, let index)? = choiceAsked?.item.payload {
        check(options[index] == "(1,2)", "出题老师：选择题洗过选项，答案照样指得对")
    } else {
        check(false, "出题老师：该出得了选择题")
    }
    check(teachLib.question(for: taught, kind: .recall)?.item.origin == .derived,
          "出题老师：回忆题照旧由代码拼")

    var dropped = taught
    dropped.quizzes.removeAll { $0.kind == .judge }
    teachLib.update(dropped)
    check(teachLib.question(for: dropped, kind: .judge)?.item.origin == .derived,
          "出题老师：那道判断题丢掉之后，库里存着的旧版不再出（退回代码拼的）")

    var reImport = taught
    reImport.id = UUID()
    reImport.quizzes = []
    teachLib.replaceAll([taught])
    teachLib.merge(atoms: [reImport], items: [])
    check(teachLib.atoms.first?.quizzes.count == 2, "出题老师：重导一份不带题的，原来那几道留着")

    // 最外层就不是那个形状 —— 这才该整份失败，而且得说人话
    do {
        _ = try Importer.parse(Data("{\"随便\": 1}".utf8))
        check(false, "宽容：最外层没有 atoms 就该报错")
    } catch {
        check(error.localizedDescription.contains("atoms"),
              "宽容：报错要说清楚最外层该长什么样，不是「数据格式不正确」")
    }

    // MARK: 认出来的碎块拼回一行一行

    // 「C. 散列码    D. 随机码」这种并排的选项，Vision 认成两块，两块的 y 差一丁点。
    // 按 y 硬排就可能把 D 排到 C 前面 —— 抄进来的原题当场就乱了，
    // 而选项分两列是教辅的标准排版，不是个别情况。
    let blocks = [
        TextRecognizer.Piece(y: -0.90, x: 0.10, height: 0.03, text: "3. DES 采用的密码类型是"),
        TextRecognizer.Piece(y: -0.800, x: 0.55, height: 0.03, text: "D. 随机码"),
        TextRecognizer.Piece(y: -0.801, x: 0.10, height: 0.03, text: "C. 散列码"),
        TextRecognizer.Piece(y: -0.70, x: 0.10, height: 0.03, text: "【答案】B"),
    ]
    let rows = TextRecognizer.rows(blocks)
    check(rows.count == 3, "认字：高低差不到半个字的两块算同一行")
    check(rows.first == "3. DES 采用的密码类型是", "认字：从上往下")
    check(rows.count > 1 && rows[1] == "C. 散列码  D. 随机码",
          "认字：同一行里按左右排，不按那一丁点高低差")

    // MARK: 提示词：看得见、分得开、不自相矛盾

    check(PromptSlot.allCases.count == 9,
          "提示词：一共九格 —— 抽资料六格（身份 / 正文 / 标记的规矩 / 补充的规矩 / 额外要求 / 自查）、问一下的口气、问一下怎么画图、判自述题")
    check(PromptSlot.extractNote.fallback.isEmpty,
          "提示词：「你的额外要求」默认空着 —— 空着就是不额外要求")
    check(PromptSlot.extractBody.fragile && !PromptSlot.extractSystem.fragile,
          "提示词：只有写着 JSON 格式的那格标成「改坏了整趟白跑」")
    check(PromptSlot.allCases.allSatisfy { $0.fallback.isEmpty || !$0.label.isEmpty },
          "提示词：每一格都有名字，界面上才摆得出来")

    // 粒度那条规格是这次改动的命根子：没有它，模型会照抄书上的方框，
    // 把「几个常用的泰勒公式」五个公式打包成一条，而且抄漏一个没人看得出来。
    let extractBody = PromptSlot.extractBody.fallback
    check(extractBody.contains("一条只装一件事"),
          "提示词：明说一条知识点只装一件事 —— 一个公式、一个定义、一条性质")
    check(extractBody.contains("几个常用的泰勒公式"),
          "提示词：拿实际撞过的那条当反例（五个公式打包成一条）")
    check(extractBody.contains("\"formula\""),
          "提示词：JSON 样例里要有 formula，否则公式类知识点身上没有公式本体")
    check(extractBody.contains("这是天花板，不是目标"),
          "提示词：条数上限是天花板不是目标 —— 说成目标它就会为了凑数打包")
    check(extractBody.contains("\(AIExtractor.maxPerChunk)"),
          "提示词：上限那个数跟代码里是同一个，不许各写各的")

    let promptStore = AIStore(directory: FileManager.default.temporaryDirectory
        .appendingPathComponent("Recall-测试-\(UUID().uuidString.prefix(6))"))
    for slot in PromptSlot.allCases { promptStore.reset(slot) }

    check(promptStore.prompt(.extractBody) == PromptSlot.extractBody.fallback,
          "提示词：没改过，摆出来的就是默认那份")
    check(!promptStore.isCustom(.extractBody), "提示词：没改过不标「你改过」")

    promptStore.set("只要计算题，选择题跳过", for: .extractNote)
    check(promptStore.isCustom(.extractNote), "提示词：改过就记下来")
    check(promptStore.prompt(.extractBody) == PromptSlot.extractBody.fallback,
          "提示词：改了「额外要求」不该动到正文那格")

    promptStore.set(PromptSlot.extractBody.fallback, for: .extractBody)
    check(!promptStore.isCustom(.extractBody),
          "提示词：手动抄回跟默认一模一样，算作没改过 —— 否则以后就收不到默认的改进了")

    let assembled = AIExtractor.userPrompt(promptStore.prompts(),
                                           chunk: "第 1 题 …", subject: "高数", chapter: "极限")
    check(assembled.hasPrefix(PromptSlot.extractBody.fallback), "拼提示词：正文在最前面")
    check(assembled.contains("# 额外要求（这一条优先级最高）"),
          "拼提示词：额外要求戴着「优先级最高」的帽子")
    if let note = assembled.range(of: "只要计算题"), let body = assembled.range(of: "第 1 题 …") {
        check(note.lowerBound < body.lowerBound, "拼提示词：额外要求排在资料原文前面")
    } else {
        check(false, "拼提示词：额外要求和资料原文都该在里面")
    }
    check(promptStore.prompts().system == PromptSlot.extractSystem.fallback,
          "拼提示词：身份那段发的是设置里那一格")

    promptStore.reset(.extractNote)
    check(!AIExtractor.userPrompt(promptStore.prompts(),
                                  chunk: "x", subject: "", chapter: "").contains("额外要求"),
          "拼提示词：没填要求就不该凭空多出那一段")

    // 刷只收他标过的（用户定的方向：刷放在读完资料之后，标的就是出题的依据）。
    let marksRule = PromptSlot.extractMarks.fallback
    check(marksRule.contains("一笔标记里装了几件事"),
          "标记的规矩：一笔标过整段定义，不等于一条 —— 说成「每处标记一条」它就把四个单调定义打包成一条")
    check(marksRule.contains("每一条知识点，都能在页面上指出它来自哪一处标记"),
          "标记的规矩：反方向也要说 —— 只说「每处标记都要有」，它就会往里塞没标的、甚至书上没有的")
    check(PromptSlot.extractBody.fallback.contains("每条都带着至少一条要点"),
          "抽法：知识点必须带要点 —— 没要点进不了刷（改写提示词时漏过这句，一半的条目出不了题）")
    check(!PromptSlot.extractSystem.fallback.contains("资料里有什么，结果里就有什么"),
          "抽法：开场不许说「资料里有什么结果里就有什么」—— 跟「只收标记的」打架，实测多收了 5 条")
    check(marksRule.contains("没标记的讲解一条都没有"),
          "标记的规矩：没标的讲解不进刷 —— 那是他读过、觉得不用背的")
    check(marksRule.contains("那几个词就是这条要点的 `keyword`"),
          "标记的规矩：他标的那几个词就是挖空的词")
    check(marksRule.contains("标没标都全在"),
          "标记的规矩：标记只管知识点，书上的题照旧全收进练")
    check(marksRule.contains("手写的也算"),
          "标记的规矩：页边的手写也收进刷 —— 那是他自己想明白的东西（用户拍的板）")
    check(marksRule.contains("认不清的手写，那一条就不在结果里"),
          "标记的规矩：手写认不清就不给，别猜着拼 —— 猜错一个符号他会照着错的背")

    let pasted = AIExtractor.userPrompt(promptStore.prompts(), chunk: "x", subject: "", chapter: "")
    check(!pasted.contains(marksRule.trimmed),
          "拼提示词：粘贴的文字不发标记的规矩 —— 贴进来的就是他挑过的")
    let withMarks = AIExtractor.userPrompt(promptStore.prompts(), chunk: "第 1 题 …",
                                           subject: "", chapter: "", marks: .some)
    check(withMarks.contains(marksRule.trimmed) && withMarks.contains("这一页上有他的标记"),
          "拼提示词：标过的页面带上规矩，外加一句「这一页有标记」")
    check(AIExtractor.userPrompt(promptStore.prompts(), chunk: "x", subject: "", chapter: "",
                                 marks: .none).contains("这一页他一处都没标记"),
          "拼提示词：没标的页面明说「一处都没标」—— 只给题")
    promptStore.set("只要计算题", for: .extractNote)
    let ordered = AIExtractor.userPrompt(promptStore.prompts(), chunk: "第 1 题 …",
                                         subject: "", chapter: "", marks: .some)
    if let rule = ordered.range(of: "这一页上有他的标记"),
       let note = ordered.range(of: "只要计算题"),
       let body = ordered.range(of: "第 1 题 …") {
        check(rule.lowerBound < note.lowerBound && note.lowerBound < body.lowerBound,
              "拼提示词：标记的规矩在额外要求前面 —— 额外要求还是最后说话、优先级最高")
    } else {
        check(false, "拼提示词：标记的规矩、额外要求、资料原文都该在里面")
    }
    promptStore.reset(.extractNote)
    for slot in PromptSlot.allCases { promptStore.reset(slot) }

    // MARK: 写到一半断了：把写完的那几条救回来

    // 一趟抽取是花了钱的，而截断是最容易撞上的一种坏：模型的「思考」跟正文
    // 共用同一个字数上限（DeepSeek 实测一页能想三万字），正文写着写着就没额度了。
    let whole = """
    {"atoms": [{"title": "第一条", "statement": "甲"}, {"title": "第二条", "statement": "乙"}]}
    """
    check(AIClient.isWellFormed(Data(whole.utf8)), "救援：完整的 JSON 本来就读得出来")
    check(AIClient.salvage(Data(whole.utf8)) == nil,
          "救援：没断的不去动它 —— 括号配平了就说明毛病在别处，不该由这儿兜")

    let halfWritten = """
    {"atoms": [{"title": "第一条", "statement": "甲"}, {"title": "第二条", "statement": "乙"}, {"title": "第三
    """
    check(!AIClient.isWellFormed(Data(halfWritten.utf8)), "救援：断掉的 JSON 本来就是废的")
    if let rescued = AIClient.salvage(Data(halfWritten.utf8)) {
        let parsed = try? Importer.parse(rescued)
        check(parsed?.atoms.count == 2,
              "救援：断在第三条，前两条完整的照样救得回来（救回 \(parsed?.atoms.count ?? -1) 条）")
        check(parsed?.atoms.first?.title == "第一条", "救援：救回来的还是原来那几条，顺序不乱")
    } else {
        check(false, "救援：断在第三条时该救回前两条")
    }

    // 断得太靠前 —— 一条完整的都没有，就该老实说救不了，**不许悄悄当成空**。
    check(AIClient.salvage(Data("{\"atoms\": [{\"title\": \"只写了半".utf8)) == nil,
          "救援：一条完整的都没有就返回 nil，由上面那层报出来")
    check(AIClient.salvage(Data("{\"atoms\": [{\"note\": \"里面有个 } 在字符串里\", \"title\": \"甲\"}, {\"ti".utf8)) != nil,
          "救援：字符串里的括号不算数，认得出来才切得对")

    // MARK: 一条知识点装了几件事

    var packed = Atom(title: "几个常用的泰勒公式")
    packed.statement = "$e^x=1+x+o(x)$；$\\sin x=x-\\frac{x^3}{3!}+o(x^3)$；$\\cos x=1-\\frac{x^2}{2}+o(x^2)$"
    check(packed.packedThings == 3, "打包：三个光秃秃的公式串在一起，认得出是 3 件事")

    var single = Atom(title: "洛必达法则")
    single.statement = "设 $\\lim f(x)=\\lim g(x)=0$，且 $g'(x)\\neq0$，则 $\\lim\\frac{f(x)}{g(x)}=\\lim\\frac{f'(x)}{g'(x)}$"
    check(single.packedThings < 2, "打包：一整段条件加一个结论，没有分号，不算打包")

    // **误伤过，所以这条必须在。** 判据原来只要求「这一段里有等号」，
    // 结果把网络安全那份题库里三条长篇文字答案全报了，端到端当场红。
    var prose = Atom(title: "RSA 里 d 怎么算")
    prose.statement = "35 = 5×7 → φ(n) = 4×6 = 24；解 13d ≡ 1 (mod 24)：13×13 = 169 = 7×24+1 → d = 13。"
    check(prose.packedThings < 2,
          "打包：正文里的等号和分号不算数 —— 长篇文字答案不许被当成打包报出来")

    // MARK: 公式的符号题

    var symbolic = Atom(title: "正态分布密度", kind: .formula)
    symbolic.formula = FormulaSpec(latex: "f(x)=…", symbols: [
        .init(symbol: "σ", meaning: "标准差"), .init(symbol: "μ", meaning: "期望"),
    ])
    check(symbolic.supports(.choice),
          "符号题：只有公式和符号表、一条带关键词的要点都没有，照样出得了选择题")
    check(!symbolic.supports(.judge),
          "符号题：判断题走的还是要点，没要点就是没有 —— 两种题型不共用一行判断")

    var noSymbols = Atom(title: "某个公式", kind: .formula)
    noSymbols.formula = FormulaSpec(latex: "a=b")
    check(!noSymbols.supports(.choice), "符号题：符号表空着就出不了，别造一道没答案的题")

    // MARK: 遮挡回忆的提示不许把答案念出来

    var recallAtom = Atom(title: "$e^x$ 的麦克劳林展开", kind: .formula)
    let latex = "e^x=1+x+\\frac{x^2}{2!}+\\cdots+\\frac{x^n}{n!}+o(x^n)"
    recallAtom.formula = FormulaSpec(latex: latex, reading: "指数函数展开成各次幂除以阶乘")
    if case .recall(let prompt, _)? = ItemFactory.make(.recall, for: recallAtom, pool: []).map(\.payload) {
        check(prompt.contains("指数函数展开成各次幂除以阶乘"), "遮挡回忆：一句话的提示照给")
    } else {
        check(false, "遮挡回忆：有公式就该出得了题")
    }

    // 实测抽出来的就是这种逐字转述，摆在题面上等于把答案念给他听。
    recallAtom.formula?.reading = "e 的 x 次方，等于 1 加 x，加 2 的阶乘分之 x 的平方，一直加到 n 的阶乘分之 x 的 n 次方，再加 x 的 n 次方的高阶无穷小"
    if case .recall(let prompt, _)? = ItemFactory.make(.recall, for: recallAtom, pool: []).map(\.payload) {
        check(!prompt.contains("一直加到"),
              "遮挡回忆：提示比公式本身还长，那是把公式念了一遍 —— 不许摆进题面")
        check(prompt.contains("写出「$e^x$ 的麦克劳林展开」的公式"), "遮挡回忆：提示不给了，题面照旧")
    } else {
        check(false, "遮挡回忆：提示不合格也得出得了题")
    }

    // MARK: 思考：两个数各管各的，加法由程序做

    // 这一段测的是认字数的那几家；DeepSeek 认档位，单独在后面测。
    var think = AIProvider()
    think.kind = .anthropic
    think.baseURL = "https://api.anthropic.com"
    think.maxTokens = 4096
    think.thinkingBudget = 0
    let oneTurn = [AIClient.Turn(role: .user, text: "在吗")]

    let quiet = AIClient.requestBody(think, turns: oneTurn)
    check((quiet["thinking"] as? [String: Any])?["type"] as? String == "disabled" && !quiet.keys.contains("enable_thinking"),
          "Anthropic 格式思考上限填 0 = 明说 thinking.type 是 disabled")
    check(quiet["max_tokens"] as? Int == 4096, "不开思考时，发出去的上限就是回答上限本身")

    think.thinkingBudget = 2000
    let loud = AIClient.requestBody(think, turns: oneTurn)
    let thinkBlock = loud["thinking"] as? [String: Any]
    check(thinkBlock?["type"] as? String == "enabled", "Anthropic 格式：思考的开关发的是 thinking.type")
    check(thinkBlock?["budget_tokens"] as? Int == 2000, "Anthropic 格式：思考上限发的是 budget_tokens")
    check(loud["max_tokens"] as? Int == 6096,
          "发出去的 max_tokens = 回答 + 思考 —— 这道加法由程序做，不指望人自己算对")
    check((thinkBlock?["budget_tokens"] as? Int ?? 0) < (loud["max_tokens"] as? Int ?? 0),
          "思考预算必须**严格小于** max_tokens，否则接口当场把整趟打回来")

    var openaiSide = think
    openaiSide.kind = .openai
    let other = AIClient.requestBody(openaiSide, turns: oneTurn)
    check(other["enable_thinking"] as? Bool == true && other["thinking_budget"] as? Int == 2000,
          "OpenAI 格式（通义、智谱）：同一个数换成 enable_thinking + thinking_budget")
    check(!other.keys.contains("thinking"), "OpenAI 格式不发 Anthropic 那个 thinking 块")
    var qwenQuiet = openaiSide
    qwenQuiet.thinkingBudget = 0
    qwenQuiet.baseURL = "https://dashscope.aliyuncs.com/compatible-mode/v1"
    check(AIClient.requestBody(qwenQuiet, turns: oneTurn).keys.allSatisfy { !$0.contains("thinking") },
          "OpenAI 格式的别家填 0：一个思考相关的键都不发 —— 各家没有统一的「关」，发了不认的可能直接 400")
    var deepseekQuiet = qwenQuiet
    deepseekQuiet.baseURL = "https://api.deepseek.com"
    check((AIClient.requestBody(deepseekQuiet, turns: oneTurn)["thinking"] as? [String: Any])?["type"] as? String == "disabled",
          "OpenAI 格式的 DeepSeek 填 0：照样明说 disabled —— 新模型不说就默认在想")

    // MARK: DeepSeek 认档位不认字数（官方文档「思考模式」，2026-10-17）

    var deep = AIProvider()
    deep.kind = .anthropic
    deep.baseURL = "https://api.deepseek.com/anthropic"
    deep.maxTokens = 4096
    deep.thinkingBudget = 2000          // 他原来的设置：没选过档位
    check(deep.deepSeekEffort == .low, "DeepSeek 没选过档位、原来填了思考上限：按「低」算，不是它默认的「高」")
    let deepLow = AIClient.requestBody(deep, turns: oneTurn)
    check((deepLow["thinking"] as? [String: Any])?["type"] as? String == "enabled"
          && (deepLow["thinking"] as? [String: Any])?["budget_tokens"] == nil,
          "DeepSeek（Anthropic 格式）：开关发 thinking.type，不再发它不认的 budget_tokens")
    check((deepLow["output_config"] as? [String: Any])?["effort"] as? String == "low",
          "DeepSeek（Anthropic 格式）：强度发 output_config.effort —— 不发它就按 high 想")
    check(deepLow["max_tokens"] as? Int == 4096 + 8000, "DeepSeek 思考跟正文共用上限：「低」给思考留 8000，正文不被挤没")
    deep.effort = .max
    check((AIClient.requestBody(deep, turns: oneTurn)["output_config"] as? [String: Any])?["effort"] as? String == "max",
          "DeepSeek 选「最高」发的就是 max")
    deep.kind = .openai
    deep.baseURL = "https://api.deepseek.com"
    deep.effort = .high
    let deepOpen = AIClient.requestBody(deep, turns: oneTurn)
    check(deepOpen["reasoning_effort"] as? String == "high" && deepOpen["output_config"] == nil
          && !deepOpen.keys.contains("enable_thinking"),
          "DeepSeek（OpenAI 格式）：强度发 reasoning_effort，不发别家那套 enable_thinking")
    deep.effort = .off
    let deepOff = AIClient.requestBody(deep, turns: oneTurn)
    check((deepOff["thinking"] as? [String: Any])?["type"] as? String == "disabled" && deepOff["reasoning_effort"] == nil
          && deepOff["max_tokens"] as? Int == 4096,
          "DeepSeek 选「不想」：明说 disabled，不发档位，不给思考留字数")
    deep.effort = .high
    let deepSaved = try? JSONDecoder().decode(AIProvider.self, from: JSONEncoder().encode(deep))
    check(deepSaved?.effort == .high, "DeepSeek 选的档位存得下、读得回")

    var stingy = AIProvider()
    stingy.maxTokens = 500
    check(AIClient.requestBody(stingy, turns: oneTurn, answerFloor: 8000)["max_tokens"] as? Int == 8000,
          "抽知识点保底 8000：回答上限设得再低也按 8000 发，JSON 截一半整趟的钱就白花了")
    check(AIClient.requestBody(stingy, turns: oneTurn)["max_tokens"] as? Int == 500,
          "没有保底要求的那几趟，就老老实实按设置里那个数")

    // MARK: 老的 ai.json 读得进来，设置不许自己变回出厂值

    let oldAI = Data("""
    {"baseURL":"https://api.example.com/anthropic","kind":"anthropic",
     "model":"我自己挑的","visionModel":"看图的"}
    """.utf8)
    let revived = try? JSONDecoder().decode(AIProvider.self, from: oldAI)
    check(revived?.model == "我自己挑的" && revived?.visionModel == "看图的",
          "老的 ai.json 没有新字段也读得出来，地址、模型名一个字不变")
    check(revived?.maxTokens == 4096 && revived?.thinkingBudget == 0,
          "缺的那两个数给缺省值：4096 字回答、不开思考")

    let aiDir = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-ai-\(UUID().uuidString.prefix(6))")
    try? FileManager.default.createDirectory(at: aiDir, withIntermediateDirectories: true)
    try? oldAI.write(to: aiDir.appendingPathComponent("ai.json"))
    check(AIStore(directory: aiDir).provider.model == "我自己挑的",
          "加字段**不许**把人家填好的设置悄悄退回出厂值 —— 抛一次错，AIStore 就整份换成默认了")
    try? FileManager.default.removeItem(at: aiDir)

    // MARK: 搬家绝不覆盖

    let moveFrom = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-旧-\(UUID().uuidString.prefix(6))")
    let moveTo = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-新-\(UUID().uuidString.prefix(6))")
    try? FileManager.default.createDirectory(at: moveFrom, withIntermediateDirectories: true)
    try? FileManager.default.createDirectory(at: moveTo, withIntermediateDirectories: true)
    try? Data("这台机器的进度".utf8).write(to: moveFrom.appendingPathComponent("knowledge.json"))
    try? Data("另一台机器刚写的".utf8).write(to: moveTo.appendingPathComponent("knowledge.json"))

    let savedData = UserDefaults.standard.string(forKey: "dataDirectory")
    UserDefaults.standard.set(moveFrom.path, forKey: "dataDirectory")
    do {
        try DataLocation.move(to: moveTo)
        check(false, "搬家：那边已经有同名文件时就该停下来")
    } catch {
        check(error.localizedDescription.contains("knowledge.json"),
              "搬家：停下来时要说清楚是哪个文件挡着")
    }
    check(String(data: (try? Data(contentsOf: moveTo.appendingPathComponent("knowledge.json"))) ?? Data(),
                 encoding: .utf8) == "另一台机器刚写的",
          "搬家：**绝不覆盖** —— 那边那份可能是另一台机器的进度")
    check(UserDefaults.standard.string(forKey: "dataDirectory") == moveFrom.path,
          "搬家：没搬成就不许改设置，否则下次启动会读到一个空目录")

    try? FileManager.default.removeItem(at: moveTo.appendingPathComponent("knowledge.json"))
    try? DataLocation.move(to: moveTo)
    check(String(data: (try? Data(contentsOf: moveTo.appendingPathComponent("knowledge.json"))) ?? Data(),
                 encoding: .utf8) == "这台机器的进度", "搬家：没东西挡着就搬得过去")
    check(FileManager.default.fileExists(atPath: moveFrom.appendingPathComponent("knowledge.json").path),
          "搬家：原件留着不删 —— 搬完发现不对还能改回来")

    if let savedData { UserDefaults.standard.set(savedData, forKey: "dataDirectory") }
    else { UserDefaults.standard.removeObject(forKey: "dataDirectory") }
    try? FileManager.default.removeItem(at: moveFrom)
    try? FileManager.default.removeItem(at: moveTo)

    let encoded = try! Library.encoder.encode(SampleAtoms.all)
    let decoded = try! Library.decoder.decode([Atom].self, from: encoded)
    check(decoded.count == SampleAtoms.all.count, "知识点存得下也读得回")
    check(decoded[0].recognition.mode == .drill, "读回来的轨还知道自己是哪条")

    let sampleItem = ItemFactory.make(.choice, for: SampleAtoms.des, pool: pool)!
    let itemData = try! Library.encoder.encode(sampleItem)
    let back = try! Library.decoder.decode(Item.self, from: itemData)
    check(back.payload == sampleItem.payload, "题目存得下也读得回")

    let logData = try! Library.encoder.encode(logs[0])
    check(!String(data: logData, encoding: .utf8)!.isEmpty, "流水编得出来")
}

MainActor.assumeIsolated { runTests() }

print("")
if failed.isEmpty {
    print("✅ 全部通过（\(passed) 项）")
} else {
    print("❌ \(failed.count) 项没过（通过 \(passed) 项）：")
    for item in failed { print("   · \(item)") }
    exit(1)
}
