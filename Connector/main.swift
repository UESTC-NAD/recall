import Foundation
import CoreGraphics

// 「记得」的连接器：让 Claude（桌面版 / Claude Code）直接替你抽题。
//
// 为什么有它：外接的模型（DeepSeek）抽出来的题不够好，用户想让 Claude 来抽。
// 走 API 要另开 key、另付钱、国内还要代理；走连接器用的是他现在跟 Claude 聊天的那份额度。
//
// 它只干三件事，**每一件都走软件里真的那条路**，不另写一套：
// - 读资料：`MaterialReader.read` —— 跟软件里同一套拆页、同一套「数标记、画红框」
// - 收结果：`Importer.parse` —— 跟导入文件、跟 DeepSeek 那条路同一个宽容解析器
// - 放进待审：`Inbox` —— **只碰 `inbox.json`，绝不碰 `knowledge.json`**。
//   收不收还是他在软件里点头，Claude 碰不到他的进度
//
// 协议是 MCP（JSON-RPC 2.0，一行一条，走标准输入输出）。没有包管理器，手写几十行就够了。
//
// 编：`./Tools/build-connector.sh`，装 App 时（`install-mac.sh`）顺带编好放进 App 包里。

// MARK: - 数据目录

/// 跟 App 读同一个目录。**命令行程序的 `UserDefaults.standard` 不是 App 那一份**，
/// 直接用 `DataLocation.current` 会读到默认目录 —— 他要是把数据搬到了云盘，
/// 待审就放错了地方，软件里永远看不见。所以按 App 的身份去读那条设置。
let dataDirectory: URL = {
    // 试的时候指到临时目录，别往他真的待审里放东西。
    if let path = ProcessInfo.processInfo.environment["RECALL_DATA_DIR"], !path.isEmpty {
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    if let path = UserDefaults(suiteName: "com.example.Recall")?.string(forKey: "dataDirectory"),
       !path.isEmpty {
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    return DataLocation.local
}()

// MARK: - 四件工具

struct ToolError: Error { var why: String }

let tools: [[String: Any]] = [
    [
        "name": "extraction_guide",
        "description": "抽题之前必须先读这个：用户是谁、这些题拿去干什么、知识点和题的标准、交之前怎么复查、"
            + "交完怎么跟他说，以及 add_to_inbox 的格式。交生词之前也读（里面有「背单词」一节）。",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
    ],
    [
        "name": "read_material",
        "description": "读一份 PDF 或图片。每页返回一张图：他标记过的页面上，软件已经把每一处标记"
            + "用红框框出来、编了号（虚线框是手写），并用文字说明这一页一共几处、哪几处是手写。"
            + "页数多时用 pages 分几次读（比如 \"1-4\"）。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "path": ["type": "string", "description": "他给的完整路径（/Users/… 开头）。只认他给的，别自己猜、别去别的文件夹找；他没给就先问他要"],
                "pages": ["type": "string", "description": "只读哪几页，比如 \"1-4\"、\"3\"。不写就是全部（最多一次 6 页）"],
            ],
            "required": ["path"],
        ],
    ],
    [
        "name": "list_library",
        "description": "看题库里已经有哪些科目、章节；给了科目和章节就列出那一章已有的知识点标题。"
            + "放进待审之前用它对一下章节名 —— 名字写得跟已有的一样，收下时才认得出是老朋友，进度才接得上。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "subject": ["type": "string"],
                "chapter": ["type": "string"],
                "items": ["type": "boolean", "description": "true：列出这一章书上的题（编号、题面开头、已经标了用到哪几条），补「用到」时用"],
            ],
        ],
    ],
    [
        "name": "add_to_inbox",
        "description": "把抽好的结果放进「记得」的待审。只进待审，他在软件里点了「收下」才进题库。"
            + "bundle 就是 extraction_guide 里那个 {\"atoms\": […], \"answers\": […]}。"
            + "给了 pdf，软件会拿每条知识点的 page 和 mark 去对它画的红框：用到手写框的标成「来自手写」，"
            + "一条都没对上的框报成「可能漏了」。书上的题要配图的，在那道题里写 figure（剪书页要给 pdf；自己画的给 svg），见规矩里「带图的题」。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "subject": ["type": "string", "description": "科目，比如「高等数学」"],
                "chapter": ["type": "string", "description": "章节，比如「第一章 函数 极限 连续」"],
                "pdf": ["type": "string", "description": "这批结果是从哪份 PDF 抽的（完整路径）。用来核对红框、剪配图"],
                "prep": ["type": "string", "enum": ["预习", "复习"],
                         "description": "抽之前问他的：这份资料是预习（还没看过）还是复习（学完了巩固）。每条知识点都会记上，他在软件里看得见。"
                            + "交生词（每条都是 kind: word）时不填"],
                "bundle": ["type": "object", "description": "{\"atoms\": […], \"answers\": […]}"],
            ],
            "required": ["subject", "chapter", "bundle"],
        ],
    ],
    [
        "name": "read_inbox",
        "description": "看「记得」待审里现在有什么：每一条知识点（编号、陈述、要点、公式）、你出的每道题（带答案和解析）、"
            + "书上的每道题、软件发现的毛病。他在软件里丢掉、改过的都已经反映在这里。"
            + "要改哪条，记下那条的编号（方括号里那串），交给 edit_inbox。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "contains": ["type": "string", "description": "只看标题、来源、科目或章节里带这几个字的（比如「高数-基础1」「反函数」）。不写就是全部"],
            ],
        ],
    ],
    [
        "name": "look_up",
        "description": "查 Mac 自带的《牛津英汉汉英词典》。背单词时用：每个词的释义、词性、搭配都照它抄，不凭记忆写。"
            + "一次可以查很多个。返回每个词的美式音标和整段释义（一个义项一行，拼音已经去掉）。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "words": ["type": "array", "items": ["type": "string"], "description": "要查的词，比如 [\"fiery\", \"lava\"]"],
            ],
            "required": ["words"],
        ],
    ],
    [
        "name": "read_mistakes",
        "description": "读他的错题集：做错过的题（题面、选项、正确答案、他当时答的）、错了几次、之后答对没有，"
            + "以及他自己记的错因（概念没记住 / 记混了 / 审题不仔细 / 计算出错 / 完全不会 / 其他，可多选，外加他写的一句话）。"
            + "只读。他说「看看我的错题」「我老错在哪」时用：先看哪类错因最多、哪些知识点反复错，"
            + "再按错因给具体的练法（记混了就讲清两样东西的区别，审题不仔细就指出题里哪几个字最容易看漏），用大白话说。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "contains": ["type": "string", "description": "只看科目、章节或知识点名字里带这几个字的。不写就是全部"],
                "limit": ["type": "integer", "description": "最多看最近的几道。不写就是全部"],
            ],
        ],
    ],
    [
        "name": "read_flagged",
        "description": "读他在软件里标了「出得不好」的题：题面、选项、答案、解析、他写的毛病（两个答案都说得通 / 答案不对 / "
            + "看不懂或有歧义 / 缺条件或缺图 / 太简单 / 其他，外加他写的一句），以及题挂的知识点。只读。"
            + "他说「改一下我标的题」时先用它，把每道你打算怎么改先讲给他听，他同意了再 fix_flagged。他让你给某一章分节、给书上的题标「用到了哪几条知识点」时：list_library 列出来（标题题时带 items: true），annotate 放进待审。",
        "inputSchema": ["type": "object", "properties": [String: Any]()],
    ],
    [
        "name": "fix_flagged",
        "description": "把改好的题放进待审（不直接改题库）。他在软件里收下，新题才换上、旧题记成改好了，进度不动。"
            + "fixes 是一串：{\"id\": \"read_flagged 里方括号的编号\", 下面至少一样}\n"
            + "- \"item\": {…}：书上的原题（练）改好的样子，格式跟 add_to_inbox 里 items 的一道一样，带图照样写 figure\n"
            + "- \"quiz\": {…}：你出的题（刷）改好的样子，只能是 judge / choice\n"
            + "- \"statement\" / \"formula\"：软件按要点拼的题有毛病时，改知识点的陈述或公式（拼题的原料）\n"
            + "改之前照抽题规矩里的复查清单把新题过一遍。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "fixes": ["type": "array", "items": ["type": "object"]],
                "pdf": ["type": "string", "description": "新题要从书页上剪图时给出那份 PDF"],
            ],
            "required": ["fixes"],
        ],
    ],
    [
        "name": "annotate",
        "description": "给题库里**已有的**东西补标注，两样可以一起：\n"
            + "- sections：分节（章下面那一层，照书上的节标题，比如「1.3 函数」）。先 list_library 列出标题，对着书的目录分\n"
            + "- uses：书上的题用到了哪几条知识点（写知识点标题，同一门课里的）。先 list_library 带 items: true 列出书上的题和编号\n"
            + "不直接改题库：放进待审成一批「只改标注」，他整批收下才生效，内容、题、进度都不动。标题要一字不差。"
            + "他说「给第一章分节」「给第一章的题标上用到的知识点」时用。新抽的不用这个：知识点里写 section，书上的题里写 uses。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "subject": ["type": "string"],
                "chapter": ["type": "string"],
                "sections": ["type": "array", "items": ["type": "object"],
                             "description": "[{\"section\": \"1.3 函数\", \"titles\": [\"函数的定义\", …]}]，一个知识点只放进一节"],
                "uses": ["type": "array", "items": ["type": "object"],
                         "description": "[{\"item\": \"书上的题的编号\", \"uses\": [\"偶函数的定义\", \"奇偶函数的乘积\"]}]"],
            ],
            "required": ["subject", "chapter"],
        ],
    ],
    [
        "name": "edit_inbox",
        "description": "改「记得」待审里的东西。只动待审，题库和进度碰不到。changes 是一串改动，按顺序做：\n"
            + "- {\"action\": \"replace\", \"id\": \"编号\", \"atom\": {…}}：整条换成新写的（格式跟 add_to_inbox 里一条知识点一样，"
            + "quiz 和 items 都要写全 —— 没写的就没了；原来有图的题，figure 写 read_inbox 里给的那个图名就是留着原图，"
            + "要重剪书页就另给 pdf）。科目、章节、来源批次不变\n"
            + "- {\"action\": \"remove\", \"id\": \"编号\"}：整条丢掉\n"
            + "- {\"action\": \"remove_quiz\", \"id\": \"编号\", \"number\": 2}：丢掉你出的第 2 道题\n"
            + "- {\"action\": \"remove_item\", \"id\": \"编号\", \"number\": 1}：丢掉书上的第 1 道题\n"
            + "改之前先 read_inbox 看现在的样子；改完跟他说改了哪几处、为什么。",
        "inputSchema": [
            "type": "object",
            "properties": [
                "changes": ["type": "array", "items": ["type": "object"]],
            ],
            "required": ["changes"],
        ],
    ],
]

/// 抽题的规矩：`Connector/抽题规矩.md`，装 App 时放进 `记得.app/Contents/Resources/`。
///
/// **给 Claude 的是单独一份，不是 DeepSeek 那份提示词。** 原来是直接取 `PromptSlot` 的默认值，
/// 用户试了之后嫌不够好（2026-10-14，原话「毕竟你比 deepseek 聪明多了」）：那份是照 DeepSeek 的毛病
/// 一条条打补丁打出来的死规定，没讲他是谁、这些题拿去干什么，也没让它复查 —— 为了省钱，
/// DeepSeek 那边是一口气写完的。Claude 这边不花钱，规矩里讲清目的、给出理由、要求逐项复查。
///
/// **每次都现读文件，不编进程序里**：Claude 桌面版把连接器开起来之后一直挂着，
/// 编进去的话改一个字就得重开 Claude。现在他跟聊天页那边的 Claude 一轮轮试规矩，
/// 改完文件下一次抽就生效。
func guide() throws -> String {
    var places: [URL] = []
    if let path = ProcessInfo.processInfo.environment["RECALL_GUIDE"], !path.isEmpty {
        places.append(URL(fileURLWithPath: path))
    }
    // 自己在 `Contents/Helpers/` 里，规矩在旁边的 `Contents/Resources/` 里。
    let me = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
    places.append(me.deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/抽题规矩.md"))
    // 从仓库里直接跑（`build/connector/`）的时候。
    places.append(me.deletingLastPathComponent().appendingPathComponent("../../Connector/抽题规矩.md"))
    for place in places {
        if let text = try? String(contentsOf: place, encoding: .utf8) { return text }
    }
    throw ToolError(why: "找不到抽题规矩（抽题规矩.md）。重装一次「记得」：./Tools/install-mac.sh")
}

func readMaterial(_ args: [String: Any]) throws -> [[String: Any]] {
    guard let path = args["path"] as? String, !path.isEmpty else { throw ToolError(why: "没给文件路径") }
    let url = try locate(path)
    // 先数整份有几页，**只拆要的那几页**（`read(from:pages:)`）：原来整份先拆前 50 页再挑，
    // 64 页的书它只看得到 50 页，要第 60 页还被悄悄退回第 1～6 页（2026-10-20）。
    let total = url.pathExtension.lowercased() == "pdf" ? (CGPDFDocument(url as CFURL)?.numberOfPages ?? 0) : 1
    let asked = (args["pages"] as? String).map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    let wanted = pageRange(asked, count: total)
    if !asked.isEmpty, wanted == nil {
        throw ToolError(why: "这份一共 \(total) 页，没有第 \(asked) 页。")
    }
    // 一次最多 6 页：图太多，一趟回复塞不下（Claude Code 对一次工具结果有大小上限）。
    let pages = wanted ?? Array(1...max(total, 1))
    let chosen = Array(pages.prefix(6))
    let read = try MaterialReader.read(from: url, pages: total > 1 ? chosen : nil)
    guard !read.images.isEmpty else {
        // 纯文字的资料（txt、md）：没有图，也没有标记可数，原文直接给。
        return [["type": "text", "text": "这份资料是纯文字，没有标记可数：\n\n\(read.text)"]]
    }

    let shown = read.pageNumbers.isEmpty ? [1] : read.pageNumbers
    var content: [[String: Any]] = [[
        "type": "text",
        "text": "读的是这台电脑上的 \(url.path)（交的时候 `pdf` 就填这个）。\n"
            + "\(url.lastPathComponent)：一共 \(total) 页，这次给第 \(shown.map(String.init).joined(separator: "、")) 页。"
            + (pages.count > chosen.count ? "剩下的用 pages 接着读（比如 \"\(pages[chosen.count])-\(pages[min(chosen.count + 5, pages.count - 1)])\"）。" : ""),
    ]]
    for (index, page) in shown.enumerated() {
        let regions = read.regions[index]
        let line = AIExtractor.Marks(page: read.marks[index]).line(frames: regions) ?? ""
        content.append(["type": "text", "text": "## 第 \(page) 页\n\(line)"])
        // 有框的页给带框的那张：他标在哪儿是软件数出来的，别让 Claude 在整页上找。
        let image = read.framed[index] ?? read.images[index]
        let encoded = try ImageEncoder.encode(image)
        content.append(["type": "image", "data": encoded.base64, "mimeType": encoded.mediaType])
    }
    return content
}

/// **只认他给的完整路径，不替他去哪儿找**（用户 2026-10-19 定的，原话「不要指定地点也不要默认地址，
/// 最好每次都要求用户给出需要提取的文件或者路径」）。原来只给个名字也去「下载」「桌面」「文稿」里翻：
/// 他在聊天页里上传了一份 PDF，Claude 拿文件名去「下载」里找 —— 找错一份同名的旧版本，比找不到更糟。
/// 聊天页里**直接上传的文件不在这台电脑上**，连接器碰不到那一份，所以也得问他电脑上那份在哪儿。
func locate(_ path: String) throws -> URL {
    let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”「」")))
    let url = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
    var isFolder: ObjCBool = false
    if trimmed.hasPrefix("/") || trimmed.hasPrefix("~"),
       FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue {
        return url
    }
    throw ToolError(why: "「\(path)」不是这台电脑上一个文件的完整路径，没有读。别去别处找 —— 问他要完整路径"
                    + "（在「访达」里选中那个文件，按 ⌥⌘C 就把路径拷下来了，粘贴到聊天里）。"
                    + "他在聊天里直接上传的文件不在这台电脑上，软件数不了他的标记，也得问他电脑上那份的路径。")
}

/// 交题、剪图时读**整份**：红框和配图按页码对，第几页就得是第几页。
/// 不走软件里那个「最多拆 50 页」—— 64 页的书第 60 页的题照样要核对红框、剪得出图。
func readWhole(_ url: URL) throws -> MaterialReader.Read {
    let total = url.pathExtension.lowercased() == "pdf" ? (CGPDFDocument(url as CFURL)?.numberOfPages ?? 0) : 0
    return try MaterialReader.read(from: url, pages: total > 0 ? Array(1...total) : nil)
}

/// "1-4"、"3"、"1,3,5" 都认。认不出就当没写。
func pageRange(_ text: String?, count: Int) -> [Int]? {
    guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    var pages: [Int] = []
    for piece in text.split(whereSeparator: { ",，、 ".contains($0) }) {
        let ends = piece.split(whereSeparator: { "-–~～".contains($0) }).compactMap { Int($0) }
        if ends.count == 2, ends[0] <= ends[1] { pages += Array(ends[0]...ends[1]) }
        else if ends.count == 1 { pages.append(ends[0]) }
    }
    let valid = pages.filter { (1...count).contains($0) }
    return valid.isEmpty ? nil : valid
}

/// 题库只读不写。**不用 `Library`**：它一开起来就可能顺手迁移、回写 `knowledge.json`，
/// 而软件这时候多半开着 —— 两边一起写，进度就乱了。
private struct Shelf: Decodable { var atoms: [Lenient<Atom>] }
/// 错题集要题面，所以连题一起读。`items` 缺了也照读（老题库、空题库）。
private struct FullShelf: Decodable {
    var atoms: [Lenient<Atom>]
    var items: [Lenient<Item>]?
}

/// 错题集：跟软件里那本是同一份数法（`MistakeBook`）。只读，什么都不改。
@MainActor
func readMistakes(_ args: [String: Any]) -> String {
    let file = dataDirectory.appendingPathComponent("knowledge.json")
    guard let data = CloudFile.read(file),
          let shelf = try? Library.decoder.decode(FullShelf.self, from: data) else {
        return "题库是空的（或者读不出来）：\(file.path)"
    }
    let atoms = shelf.atoms.compactMap(\.value)
    let items = (shelf.items ?? []).compactMap(\.value)
    let mistakes = MistakeBook.loadMistakes(dataDirectory.appendingPathComponent("mistakes.jsonl"), decoder: Library.decoder)
    let byID = Dictionary(atoms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var entries = MistakeBook.collect(
        logs: MistakeBook.loadLogs(dataDirectory.appendingPathComponent("reviews.jsonl"), decoder: Library.decoder),
        mistakes: mistakes,
        atoms: byID,
        items: Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }))
    if let key = args["contains"] as? String, !key.isEmpty {
        entries = entries.filter { "\($0.atom.subject) \($0.atom.chapter) \($0.atom.title)".contains(key) }
    }
    if let limit = args["limit"] as? Int, limit > 0 { entries = Array(entries.prefix(limit)) }
    return MistakeBook.describe(entries, mistakes: mistakes, atoms: byID)
}

@MainActor
func listLibrary(_ args: [String: Any]) -> String {
    let file = dataDirectory.appendingPathComponent("knowledge.json")
    guard let data = CloudFile.read(file),
          let shelf = try? Library.decoder.decode(Shelf.self, from: data) else {
        return "题库是空的（或者读不出来）：\(file.path)"
    }
    let atoms = shelf.atoms.compactMap(\.value)
    let subject = args["subject"] as? String
    let chapter = args["chapter"] as? String
    if let subject, let chapter, !chapter.isEmpty, args["items"] as? Bool == true {
        return listBookItems(subject: subject, chapter: chapter)
    }
    if let subject, let chapter, !chapter.isEmpty {
        let mine = atoms.filter { $0.subject == subject && $0.chapter == chapter }
        guard !mine.isEmpty else { return "「\(subject) / \(chapter)」里还没有知识点。" }
        // 按节列：新抽的东西写 section 时照这里的节名一字不差地用。
        let sections = Library.orderedSections(Array(NSOrderedSet(array: mine.map(\.section).filter { !$0.isEmpty })) as? [String] ?? [])
        var lines = ["「\(subject) / \(chapter)」里已有 \(mine.count) 条"
                     + (sections.isEmpty ? "（还没分节）：" : "，分 \(sections.count) 节：")]
        for section in sections + [""] {
            let titles = mine.filter { $0.section == section }.map(\.title)
            guard !titles.isEmpty else { continue }
            if !sections.isEmpty { lines.append("## \(section.isEmpty ? "没分节" : section)") }
            lines += titles.map { "- \($0)" }
        }
        return lines.joined(separator: "\n")
    }
    var lines: [String] = []
    for name in Set(atoms.map(\.subject)).sorted() where subject == nil || subject == name {
        lines.append("# \(name.isEmpty ? "未分科" : name)")
        let mine = atoms.filter { $0.subject == name }
        for chapter in Set(mine.map(\.chapter)).sorted() {
            lines.append("- \(chapter)（\(mine.filter { $0.chapter == chapter }.count) 条）")
        }
    }
    return lines.isEmpty ? "题库是空的。" : lines.joined(separator: "\n")
}

/// 查牛津英汉。查不到的、词头跟查的不一样的，都明说 —— 让 Claude 回头问他，不许自己补一个释义。
func lookUp(_ args: [String: Any]) throws -> String {
    let words = (args["words"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    guard !words.isEmpty else { throw ToolError(why: "words 是空的：把要查的词列成数组传进来") }
    var parts: [String] = []
    for word in words {
        do {
            let entry = try Oxford.look(word)
            var lines = ["## \(word)"]
            if entry.headword.lowercased() != word.lowercased() {
                lines.append("（词典里没有 \(word) 这一条，最接近的是 \(entry.headword) —— 多半是他记的变形或者拼错了，用之前想清楚）")
            }
            lines.append("音标：\(entry.phonetic.isEmpty ? "（词典没给）" : entry.phonetic)")
            lines.append(entry.text)
            parts.append(lines.joined(separator: "\n"))
        } catch Oxford.Trouble.unavailable {
            throw ToolError(why: "这台 Mac 上找不到《\(Oxford.name)》，查不了。别凭记忆写释义 —— 告诉他打开「词典」App、在设置里勾上这本再试")
        } catch {
            // 短语在牛津里不单独成条，挂在中心词底下（give rise to 在 rise 那一条里）。
            parts.append("## \(word)\n" + (word.contains(" ")
                ? "短语不单独成条：查它的中心词，在那一条的 ▸ 里找这个短语，照那一行抄。中心词里也没有，就在汇报里列出来问他"
                : "牛津英汉里查不到。别自己编释义：在汇报里列出来，问他是不是拼错了"))
        }
    }
    return parts.joined(separator: "\n\n")
}

@MainActor
func addToInbox(_ args: [String: Any]) throws -> String {
    guard let subject = args["subject"] as? String, !subject.isEmpty,
          let chapter = args["chapter"] as? String, !chapter.isEmpty else {
        throw ToolError(why: "科目和章节都要写 —— 名字是收下时认人的钥匙")
    }
    // bundle 给的是对象最好；给成一段 JSON 文字也认（有的客户端会这么传）。
    let raw: Data
    if let object = args["bundle"] as? [String: Any] {
        raw = try JSONSerialization.data(withJSONObject: object)
    } else if let text = args["bundle"] as? String, let data = try? AIClient.extractJSON(text) {
        raw = data
    } else {
        throw ToolError(why: "bundle 不是 {\"atoms\": […]} 的形状")
    }
    guard var root = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
        throw ToolError(why: "bundle 不是 {\"atoms\": […]} 的形状")
    }
    // 生词（每条都是 "kind": "word"）没有预习复习之分：那是他读文章时撞上的词，不是一份要学的资料。
    let atomList = root["atoms"] as? [[String: Any]] ?? []
    let words = !atomList.isEmpty && atomList.allSatisfy { ($0["kind"] as? String) == AtomKind.word.rawValue }
    // 预习还是复习决定了该怎么出题（见规矩第 0 步），所以必须先问过他：没写就退回去，不猜。
    let prep = (args["prep"] as? String).flatMap(Prep.init(loose:))
    guard prep != nil || words else {
        throw ToolError(why: "prep 没写或写错了：先问他这份资料是「预习」（还没看过）还是「复习」（学完了巩固），按他说的出题，再填「预习」或「复习」")
    }

    var notes: [String] = []
    var source = ""
    var read: MaterialReader.Read?
    if let pdf = args["pdf"] as? String, !pdf.isEmpty {
        let url = try locate(pdf)
        source = url.lastPathComponent
        read = try readWhole(url)
    }
    // 原题的配图先落成文件：剪书页用的是**不带红框**的那张，红框剪进图里就成了题的一部分。
    notes += Figures.attach(to: &root, pages: read?.images ?? [], directory: dataDirectory)
    let whole = try JSONSerialization.data(withJSONObject: root)

    // 按页拆开：每一页的红框各编各的号，「第 3 处」只在那一页里有意义。
    var sheets: [Data] = []
    if let read {
        let atoms = root["atoms"] as? [[String: Any]] ?? []
        let byPage = Dictionary(grouping: atoms) { atom -> Int in
            AIReview.frameNumbers(atom["page"]).first ?? (read.images.count == 1 ? 1 : 0)
        }
        for (page, group) in byPage.sorted(by: { $0.key < $1.key }) {
            var piece: [String: Any] = ["atoms": group]
            if sheets.isEmpty, let answers = root["answers"] { piece["answers"] = answers }
            var data = try JSONSerialization.data(withJSONObject: piece)
            guard read.regions.indices.contains(page - 1) else {
                if page != 0 { notes.append("有几条写的是第 \(page) 页，这份 PDF 没有这一页 —— 那几条没法核对红框") }
                sheets.append(data); continue
            }
            let regions = read.regions[page - 1]
            // 预习时他还没读、没标，没有红框可核对（真有的话下面另说一句）。
            if !regions.isEmpty, prep == .review {
                let checked = AIReview.attribute(data, regions: regions)
                data = checked.data
                if checked.unmarked {
                    notes.append("第 \(page) 页的知识点都没写来自第几号红框 —— 漏没漏没法核对")
                } else if !checked.uncovered.isEmpty {
                    notes.append("第 \(page) 页第 \(checked.uncovered.map(String.init).joined(separator: "、")) 处红框一条都没对上 —— 可能漏了")
                }
            }
            sheets.append(data)
        }
        // 预习的资料上不该有他的标记。有，多半是选错了 —— 原样告诉 Claude，让它回头问他。
        if prep == .preview {
            let marked = read.regions.enumerated().filter { !$0.element.isEmpty }.map { String($0.offset + 1) }
            if !marked.isEmpty {
                notes.append("说的是预习，可第 \(marked.joined(separator: "、")) 页上有他的标记 —— 问问他是不是其实是复习；是的话丢掉这批、按复习重抽")
            }
        }
        if byPage.isEmpty, let answers = root["answers"] {
            sheets.append(try JSONSerialization.data(withJSONObject: ["atoms": [Any](), "answers": answers]))
        }
    } else {
        sheets = [whole]
    }

    // 跟 `AIExtractor.landed` 同一个两遍：第一遍收答案表，第二遍带着表解析，按题号补答案。
    var answers: [String: Importer.AnswerSheet] = [:]
    for data in sheets {
        let parsed = try Importer.parse(data)
        answers.merge(parsed.answers) { old, _ in old }
    }
    let batch = UUID()
    let origin = source.isEmpty ? "Claude 抽的" : "Claude · \(source)"
    var pending: [Pending] = []
    var used: Set<String> = []
    var loose: [String] = []
    for data in sheets {
        let parsed = try Importer.parse(data, answers: answers)
        used.formUnion(parsed.usedAnswers)
        if parsed.atoms.isEmpty { loose += parsed.problems; continue }
        pending += parsed.atoms.map { atom in
            var fixed = atom
            fixed.subject = subject
            fixed.chapter = chapter
            fixed.prep = prep
            // 预习收的全是 Claude 挑的，没有「你标的」「补充的」之分；条条写「补充的」只是噪音。
            if prep == .preview { fixed.basis = nil }
            return Pending(atom: fixed, items: parsed.items.filter { $0.atomID == atom.id },
                           batch: batch, origin: origin,
                           problems: parsed.problems.filter { $0.hasPrefix(atom.title) },
                           droppedItems: parsed.droppedItems[atom.title])
        }
    }
    notes += loose
    notes += Importer.orphanReport(answers.keys, used: used, skip: answers.isEmpty)

    guard !pending.isEmpty else {
        return "一条都没放进去。" + (notes.isEmpty ? "" : "\n" + notes.map { "- \($0)" }.joined(separator: "\n"))
    }
    Inbox(directory: dataDirectory).add(pending)

    let drill = pending.filter { !$0.atom.quizzes.isEmpty || !$0.atom.availableKinds(in: .drill).isEmpty }.count
    let items = pending.reduce(0) { $0 + $1.items.count }
    let written = pending.filter { $0.atom.basis == .handwriting }.count
    var lines = ["放进待审了（\(prep?.label ?? "生词")）：\(pending.count) 条知识点（能进刷 \(drill) 条，其中来自手写 \(written) 条），书上的题 \(items) 道。"]
    let problems = pending.flatMap { item in item.problems.map { "\(item.atom.title)：\($0)" } }
    if !problems.isEmpty || !notes.isEmpty {
        lines.append("要留意的：")
        lines += (notes + problems).map { "- \($0)" }
    }
    return lines.joined(separator: "\n")
}


// MARK: - 出得不好的题：看和改

/// 他在软件里标了「出得不好」、还没改好的题。
private func flaggedPairs(_ shelf: FullShelf) -> [(atom: Atom, item: Item)] {
    let atoms = Dictionary(shelf.atoms.compactMap(\.value).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    return (shelf.items ?? []).compactMap(\.value)
        .filter { $0.stats.flagged && $0.complaint?.fixedAt == nil }
        .compactMap { item in atoms[item.atomID].map { ($0, item) } }
        .sorted { ($0.item.complaint?.at ?? .distantPast) > ($1.item.complaint?.at ?? .distantPast) }
}

@MainActor private func loadShelf() -> FullShelf? {
    let file = dataDirectory.appendingPathComponent("knowledge.json")
    guard let data = CloudFile.read(file) else { return nil }
    return try? Library.decoder.decode(FullShelf.self, from: data)
}

@MainActor
func readFlagged(_ args: [String: Any]) -> String {
    guard let shelf = loadShelf() else { return "题库是空的（或者读不出来）" }
    let pairs = flaggedPairs(shelf)
    guard !pairs.isEmpty else { return "没有标成「出得不好」、还等着改的题。" }
    var lines = ["他标了 \(pairs.count) 道「出得不好」的题（这些题现在都不出，等你改好、他在待审里收下才换上）："]
    for (atom, item) in pairs {
        lines.append("")
        let place = [atom.subject, atom.chapter].filter { !$0.isEmpty }.joined(separator: " / ")
        let side: String
        switch item.origin {
        case .manual: side = "练 · 书上的原题（改的时候交 item，题干照书，只修抄错的地方）"
        case .ai: side = "刷 · 你出的题（改的时候交 quiz）"
        case .derived: side = "刷 · 软件按要点拼的题（毛病多半在知识点的陈述或要点上：交 statement / formula，或者交一道 quiz 顶替）"
        }
        lines.append("## [\(shortID(item.id))] \(atom.title)（\(place)）")
        lines.append(side)
        lines.append(describe(item.payload))
        if !item.note.isEmpty { lines.append("  解析：\(item.note)") }
        if let figure = item.figure { lines.append("  配图：\(figure)") }
        if let complaint = item.complaint, !complaint.summary.isEmpty {
            lines.append("他说的毛病：\(complaint.summary)")
        } else {
            lines.append("他没写原因 —— 自己找毛病，找不出就问他")
        }
        if !atom.statement.isEmpty { lines.append("这个知识点：\(atom.statement)") }
        for point in atom.points { lines.append("  · \(point.text)") }
    }
    return lines.joined(separator: "\n")
}

/// 改好的题**进待审**，不直接碰题库：他在待审里看过、收下，新题才换上，旧题记成「改好了」。
///
/// 待审里放的是**题库里那条知识点原样的一份**，只把要改的那一处换掉 ——
/// 不让 Claude 把整条知识点重写一遍交上来：它漏写一个要点，收下时那个要点就跟着没了。
@MainActor
func fixFlagged(_ args: [String: Any]) throws -> String {
    guard let fixes = args["fixes"] as? [[String: Any]], !fixes.isEmpty else {
        throw ToolError(why: "fixes 是空的 —— 要写一串改法，格式见工具说明")
    }
    guard let shelf = loadShelf() else { throw ToolError(why: "题库读不出来") }
    let pairs = flaggedPairs(shelf)
    var pages: [URL] = []
    var source = ""
    if let pdf = args["pdf"] as? String, !pdf.isEmpty {
        let url = try locate(pdf)
        source = url.lastPathComponent
        pages = try readWhole(url).images
    }
    let batch = UUID()
    var pending: [Pending] = []
    var report: [String] = []
    for (step, fix) in fixes.enumerated() {
        let label = "第 \(step + 1) 处"
        let key = (fix["id"] as? String ?? "").uppercased()
        let hits = pairs.filter { !key.isEmpty && $0.item.id.uuidString.hasPrefix(key) }
        guard hits.count == 1, let (atom, old) = hits.first else {
            report.append("\(label)：编号「\(key)」\(hits.isEmpty ? "找不到（可能他已经取消标记了）" : "对上了好几道，写长一点")，没改")
            continue
        }
        // 借导入那条解析器读 Claude 写的新题：格式不对、答案对不上选项，照样当场报出来。
        var draft: [String: Any] = ["title": atom.title]
        if let quiz = fix["quiz"] { draft["quiz"] = [quiz] }
        if let item = fix["item"] { draft["items"] = [item] }
        if let statement = fix["statement"] { draft["statement"] = statement }
        if let formula = fix["formula"] { draft["formula"] = formula }
        guard draft.count > 1 else {
            report.append("\(label)：「\(atom.title)」没给改法（quiz / item / statement / formula 至少一样），没改"); continue
        }
        var root: [String: Any] = ["atoms": [draft]]
        let figureTrouble = Figures.attach(to: &root, pages: pages, directory: dataDirectory)
        let parsed = try Importer.parse(JSONSerialization.data(withJSONObject: root))
        guard let made = parsed.atoms.first else {
            report.append("\(label)：读不出来（\((figureTrouble + parsed.problems).joined(separator: "；"))），没改"); continue
        }
        let wantQuiz = fix["quiz"] != nil, wantItem = fix["item"] != nil
        let newItems = parsed.items.filter { $0.atomID == made.id }
        if (wantQuiz && made.quizzes.isEmpty) || (wantItem && newItems.isEmpty) {
            report.append("\(label)：「\(atom.title)」新写的题读不出来，没改：\((figureTrouble + parsed.problems).joined(separator: "；"))")
            continue
        }
        var fixed = atom
        // 换掉的是你出的题：把那道从知识点身上拿下来，免得改好之后旧的还挂着。
        if old.origin == .ai {
            let sign = ItemFactory.signature(old.payload)
            fixed.quizzes.removeAll { ItemFactory.signature($0.payload) == sign }
        }
        fixed.quizzes += made.quizzes
        if fix["statement"] != nil { fixed.statement = made.statement }
        if fix["formula"] != nil { fixed.formula = made.formula }
        let items = newItems.map { item -> Item in
            var moved = item
            moved.atomID = atom.id
            return moved
        }
        pending.append(Pending(atom: fixed, items: items, batch: batch,
                               origin: source.isEmpty ? "Claude 改的题" : "Claude 改的题 · \(source)",
                               problems: parsed.problems, replacing: old))
        report.append("\(label)：「\(atom.title)」改好了，放进待审" + (parsed.problems.isEmpty ? "" : "。要留意：" + parsed.problems.joined(separator: "；")))
    }
    if !pending.isEmpty { Inbox(directory: dataDirectory).add(pending) }
    return report.joined(separator: "\n")
}

// MARK: - 待审：看和改

/// 待审条目的编号：UUID 的头 6 位。Claude 拿它指「改哪一条」。
///
/// **不用「第几条」**：他在软件里丢掉一条，后面的序号全变了 ——
/// Claude 手里那张单子上的「第 5 条」就指到了别人头上，一改改错一条。编号跟着条目走，丢掉谁都不变。
func shortID(_ id: UUID) -> String { String(id.uuidString.prefix(6)) }

func describe(_ payload: ItemPayload) -> String {
    switch payload {
    case let .judge(statement, isTrue, correction):
        return "判断：\(statement)\n  答案：\(isTrue ? "对" : "错")" + (isTrue || correction == statement ? "" : "　改对的说法：\(correction)")
    case let .choice(prompt, options, answerIndex):
        let letters = options.indices.map { index in
            "  \(Character(UnicodeScalar(65 + index)!)). \(options[index])\(index == answerIndex ? "　← 答案" : "")"
        }
        return "选择：\(prompt)\n" + letters.joined(separator: "\n")
    case let .numeric(prompt, answer, solution):
        return "计算：\(prompt)\n  答案：\(answer.value)\(answer.unit)" + (solution.isEmpty ? "" : "\n  解答：\(solution)")
    case let .recall(prompt, answer):
        return "回忆：\(prompt)\n  答案：\(answer)"
    case let .free(prompt, _):
        return "解答：\(prompt)"
    }
}

@MainActor
func readInbox(_ args: [String: Any]) -> String {
    let inbox = Inbox(directory: dataDirectory)
    let filter = (args["contains"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
    let shown = inbox.pending.filter { item in
        filter.isEmpty || [item.atom.title, item.origin, item.atom.subject, item.atom.chapter].contains { $0.contains(filter) }
    }
    guard !shown.isEmpty else {
        return inbox.isEmpty ? "待审是空的。" : "待审里有 \(inbox.count) 条，但没有带「\(filter)」的。"
    }
    var lines = ["待审里有 \(shown.count) 条\(filter.isEmpty ? "" : "（带「\(filter)」的）")："]
    for item in shown {
        let atom = item.atom
        lines.append("")
        lines.append("## [\(shortID(item.id))] \(atom.title)")
        var head = ([atom.subject, atom.chapter, atom.section].filter { !$0.isEmpty }.joined(separator: " / "))
            + " · 来自 \(item.origin)"
        if let edits = item.edits {
            // 只改标注的条目内容一个字不动，整条摆出来只是让人翻得累。
            lines.append(head + " · 只改标注（\(edits.summary)），内容不动")
            continue
        }
        if let basis = atom.basis { head += " · \(basis.label)" }
        lines.append(head)
        if !atom.statement.isEmpty { lines.append("陈述：\(atom.statement)") }
        if let formula = atom.formula, !formula.latex.isEmpty {
            lines.append("公式：$\(formula.latex)$" + (formula.reading.isEmpty ? "" : "（提示：\(formula.reading)）"))
        }
        for point in atom.points {
            lines.append("要点：\(point.text)" + (point.keyword.isEmpty ? "" : "（关键词：\(point.keyword)）"))
        }
        for (index, quiz) in atom.quizzes.enumerated() {
            lines.append("你出的第 \(index + 1) 道 · " + describe(quiz.payload))
            if !quiz.note.isEmpty { lines.append("  解析：\(quiz.note)") }
        }
        if let old = item.replacing {
            lines.append("（这是改「出得不好」的题交上来的，收下后换掉这一道：\(describe(old.payload).prefix(80))…）")
        }
        for (index, book) in item.items.enumerated() {
            lines.append("书上的第 \(index + 1) 道 · " + describe(book.payload))
        if let figure = book.figure { lines.append("  配图：\(figure)（改这道题时 figure 原样写这个名字就是留着这张图）") }
            if let uses = book.usesTitles, !uses.isEmpty { lines.append("  用到：" + uses.map { "「\($0)」" }.joined(separator: "、")) }
            if !book.note.isEmpty { lines.append("  解析：\(book.note)") }
        }
        for problem in item.problems { lines.append("⚠︎ \(problem)") }
    }
    return lines.joined(separator: "\n")
}

@MainActor
func editInbox(_ args: [String: Any]) throws -> String {
    guard let changes = args["changes"] as? [[String: Any]], !changes.isEmpty else {
        throw ToolError(why: "changes 是空的 —— 要写一串改动，格式见工具说明")
    }
    let inbox = Inbox(directory: dataDirectory)
    var report: [String] = []
    for (step, change) in changes.enumerated() {
        let label = "第 \(step + 1) 处"
        let action = change["action"] as? String ?? ""
        let key = (change["id"] as? String ?? "").uppercased()
        // 编号写全写短都认，只要开头对得上、而且只对得上一条。
        let hits = inbox.pending.filter { !key.isEmpty && $0.id.uuidString.hasPrefix(key) }
        guard hits.count == 1, var item = hits.first else {
            report.append("\(label)：编号「\(key)」\(hits.isEmpty ? "找不到（可能他已经在软件里收下或丢掉了）" : "对上了好几条，写长一点")，没改")
            continue
        }
        let title = item.atom.title
        switch action {
        case "remove":
            inbox.reject(item)
            report.append("\(label)：丢掉了「\(title)」")
        case "remove_quiz", "remove_item":
            let number = AIReview.frameNumbers(change["number"]).first ?? 0
            if action == "remove_quiz" {
                guard item.atom.quizzes.indices.contains(number - 1) else {
                    report.append("\(label)：「\(title)」没有你出的第 \(number) 道，没改"); continue
                }
                item.atom.quizzes.remove(at: number - 1)
            } else {
                guard item.items.indices.contains(number - 1) else {
                    report.append("\(label)：「\(title)」没有书上的第 \(number) 道，没改"); continue
                }
                item.items.remove(at: number - 1)
            }
            inbox.update(item)
            report.append("\(label)：「\(title)」丢掉了\(action == "remove_quiz" ? "你出的" : "书上的")第 \(number) 道")
        case "replace":
            guard item.edits == nil else {
                report.append("\(label)：「\(title)」是只改标注的条目，内容本来就不动，没法整条换。要换节就 remove 掉再 annotate 一次")
                continue
            }
            guard let draft = change["atom"] as? [String: Any] else {
                report.append("\(label)：没给新写的 atom，没改"); continue
            }
            // 走跟导入同一个解析器：格式不对、答案对不上选项，照样当场报出来。
            var root: [String: Any] = ["atoms": [draft]]
            var pages: [URL] = []
            if let pdf = change["pdf"] as? String, !pdf.isEmpty {
                pages = try readWhole(try locate(pdf)).images
            }
            let figureTrouble = Figures.attach(to: &root, pages: pages, directory: dataDirectory)
            let data = try JSONSerialization.data(withJSONObject: root)
            var parsed = try Importer.parse(data)
            parsed.problems = figureTrouble + parsed.problems
            guard var atom = parsed.atoms.first else {
                report.append("\(label)：新写的那条读不出来（\(parsed.problems.joined(separator: "；"))），没改"); continue
            }
            // **写坏了一道就整条不换**：换了的话，原来那条连同它好好的题一起没了，
            // 剩下一条残的 —— 比不改还糟。把毛病原样告诉 Claude，让它改好再交。
            let wanted = (draft["quiz"] as? [Any])?.count ?? 0
            let wantedBook = (draft["items"] as? [Any])?.count ?? 0
            let gotBook = parsed.items.filter { $0.atomID == atom.id }.count
            if atom.quizzes.count < wanted || gotBook < wantedBook {
                report.append("\(label)：新写的「\(atom.title)」有题读不出来，**整条没换**，原来的还在：\(parsed.problems.joined(separator: "；"))")
                continue
            }
            // 科目章节由界面说了算；来源记号新写的没提就沿用 —— 改一道题不该把「来自你的手写」的提醒弄丢。
            atom.subject = item.atom.subject
            atom.chapter = item.atom.chapter
            if atom.section.isEmpty { atom.section = item.atom.section }   // 没写节就沿用原来的
            if atom.basis == nil { atom.basis = item.atom.basis }
            if atom.prep == nil { atom.prep = item.atom.prep }
            item.atom = atom
            item.items = parsed.items.filter { $0.atomID == atom.id }
            item.problems = parsed.problems.filter { $0.hasPrefix(atom.title) }
            item.droppedItems = parsed.droppedItems[atom.title]
            inbox.update(item)
            report.append("\(label)：「\(title)」换成了新写的「\(atom.title)」（你出的 \(atom.quizzes.count) 道，书上的 \(item.items.count) 道）"
                + (item.problems.isEmpty ? "" : "。要留意：" + item.problems.joined(separator: "；")))
        default:
            report.append("\(label)：不认识「\(action)」，只认 replace / remove / remove_quiz / remove_item，没改")
        }
    }
    return report.joined(separator: "\n")
}

/// 这一章书上的每道题：编号（题 id 头 6 位）、挂在哪条下面、题面开头、已经标了用到哪几条。
/// 给 Claude 补「用到了哪几条知识点」时对着看。
@MainActor
func listBookItems(subject: String, chapter: String) -> String {
    guard let shelf = loadShelf() else { return "题库读不出来" }
    let atoms = shelf.atoms.compactMap(\.value)
    let byID = Dictionary(atoms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let mine = Set(atoms.filter { $0.subject == subject && $0.chapter == chapter }.map(\.id))
    let books = (shelf.items ?? []).compactMap(\.value)
        .filter { $0.origin == .manual && !$0.retired && mine.contains($0.atomID) }
    guard !books.isEmpty else { return "「\(subject) / \(chapter)」里没有书上的题。" }
    var lines = ["「\(subject) / \(chapter)」书上的题 \(books.count) 道（方括号里是编号，annotate 的 uses 里写它）："]
    for book in books {
        let home = byID[book.atomID]?.title ?? "？"
        lines.append("")
        lines.append("[\(shortID(book.id))] 挂在「\(home)」下 · \(String(book.payload.displayPrompt.prefix(120)))")
        let used = (book.uses ?? []).compactMap { byID[$0]?.title }
        lines.append(used.isEmpty ? "  还没标用到哪几条" : "  已标用到：" + used.map { "「\($0)」" }.joined(separator: "、"))
    }
    return lines.joined(separator: "\n")
}

// MARK: - 只改标注：给题库里已有的知识点分节

/// 题库里已有的知识点补分节（用户 2026-10-16 要的：一章一百多条平铺着翻起来累）。
///
/// **照旧不碰题库**：每条知识点原样抄一份、只记下「放进哪一节」，成一批放进待审（`Pending.edits`）。
/// 他在软件里整批收下才生效，收下时只改节名，内容、题、进度一概不动（`Library.applyEdits`）。
/// 标题对不上的报回给 Claude，那几条不放 —— 猜一个最像的放进去，分错了他不一定看得出来。
@MainActor
func annotate(_ args: [String: Any]) throws -> String {
    guard let subject = args["subject"] as? String, let chapter = args["chapter"] as? String else {
        throw ToolError(why: "要写 subject 和 chapter（照 list_library 里的名字）")
    }
    let groups = args["sections"] as? [[String: Any]] ?? []
    let tags = args["uses"] as? [[String: Any]] ?? []
    guard !groups.isEmpty || !tags.isEmpty else {
        throw ToolError(why: "sections 和 uses 都是空的 —— 格式见工具说明")
    }
    guard let shelf = loadShelf() else { throw ToolError(why: "题库读不出来") }
    let atoms = shelf.atoms.compactMap(\.value)
    let mine = atoms.filter { $0.subject == subject && $0.chapter == chapter }
    guard !mine.isEmpty else { return "「\(subject) / \(chapter)」里没有知识点 —— 科目、章节名对一下 list_library。" }
    let books = (shelf.items ?? []).compactMap(\.value)
        .filter { $0.origin == .manual && !$0.retired && mine.map(\.id).contains($0.atomID) }

    // 每条知识点攒一份改动（节 + 它底下书上的题用到哪几条），最后一条知识点一条待审。
    var edits: [UUID: PendingEdits] = [:]
    var report: [String] = []
    var unknown: [String] = []
    var same = 0
    var placed = Set<UUID>()
    for group in groups {
        let section = (group["section"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for title in group["titles"] as? [String] ?? [] {
            guard let atom = mine.first(where: { $0.title == title }) else { unknown.append(title); continue }
            guard !placed.contains(atom.id) else { continue }
            placed.insert(atom.id)
            if atom.section == section { same += 1; continue }
            edits[atom.id, default: PendingEdits()].section = section
            edits[atom.id]?.fromSection = atom.section
        }
    }

    // 「用到」：标题在**同一门课**里找（同一章的优先），题自己挂的那条不算。
    var tagged = Set<UUID>()
    var missingTitles: [String] = []
    for tag in tags {
        let key = (tag["item"] as? String ?? "").uppercased()
        let hits = books.filter { !key.isEmpty && $0.id.uuidString.hasPrefix(key) }
        guard hits.count == 1, let book = hits.first else {
            report.append("书上的题「\(key)」\(hits.isEmpty ? "找不到" : "对上了好几道，写长一点")，没标")
            continue
        }
        let titles = (tag["uses"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var ids: [UUID] = []
        for title in titles {
            let named = atoms.filter { $0.subject == subject && $0.title == title && $0.id != book.atomID }
            if let pick = named.first(where: { $0.chapter == chapter }) ?? named.first {
                if !ids.contains(pick.id) { ids.append(pick.id) }
            } else {
                missingTitles.append(title)
            }
        }
        guard !ids.isEmpty else { continue }
        edits[book.atomID, default: PendingEdits()].uses = (edits[book.atomID]?.uses ?? [:])
            .merging([book.id.uuidString: ids]) { _, new in new }
        tagged.insert(book.id)
    }

    let batch = UUID()
    let pending: [Pending] = mine.compactMap { atom in
        guard let edit = edits[atom.id] else { return nil }
        // 带上它底下书上的题，待审卡片上才摆得出「这题用到」。收下时不走 merge，题不会多出一份。
        let items = edit.uses == nil ? [] : books.filter { $0.atomID == atom.id }
        return Pending(atom: atom, items: items, batch: batch, origin: "Claude 补标注 · \(chapter)", edits: edit)
    }
    if !pending.isEmpty { Inbox(directory: dataDirectory).add(pending) }
    report.insert("放进待审 \(pending.count) 条（只改标注：分节 \(edits.values.filter { $0.section != nil }.count) 条、"
                  + "标「用到」\(tagged.count) 道题；他整批收下才生效）。", at: 0)
    if same > 0 { report.append("\(same) 条本来就在那一节，没放。") }
    if !unknown.isEmpty {
        report.append("这 \(unknown.count) 个标题在这一章里找不到，没放（标题要一字不差，照 list_library 抄）："
                      + unknown.map { "「\($0)」" }.joined(separator: "、"))
    }
    if !missingTitles.isEmpty {
        report.append("「用到」里这些标题在这门课里找不到，没标："
                      + Array(Set(missingTitles)).sorted().map { "「\($0)」" }.joined(separator: "、"))
    }
    if !groups.isEmpty {
        let left = mine.filter { !placed.contains($0.id) && $0.section.isEmpty }
        if !left.isEmpty {
            report.append("这一章还有 \(left.count) 条没分节：" + left.prefix(12).map { "「\($0.title)」" }.joined(separator: "、")
                          + (left.count > 12 ? "…" : ""))
        }
    }
    if !tags.isEmpty {
        let bare = books.filter { !tagged.contains($0.id) && ($0.uses ?? []).isEmpty }
        if !bare.isEmpty { report.append("这一章还有 \(bare.count) 道书上的题没标用到哪几条。") }
    }
    return report.joined(separator: "\n")
}

// MARK: - MCP 那一层

func reply(_ id: Any, result: [String: Any]) {
    send(["jsonrpc": "2.0", "id": id, "result": result])
}

func reply(_ id: Any, error code: Int, _ message: String) {
    send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
}

func send(_ object: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return }
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

@MainActor
func handle(_ message: [String: Any]) {
    let method = message["method"] as? String ?? ""
    // 没有 id 的是通知（比如 initialized），不用回。
    guard let id = message["id"] else { return }
    let params = message["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        reply(id, result: [
            "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "recall", "title": "记得", "version": "1.0"],
            "instructions": "这是用户自用的记忆 App「记得」。他让你抽题时：先 extraction_guide 读规矩（每次都读，"
                + "规矩会改），再 read_material 看资料，复查之后 add_to_inbox 放进待审，最后用大白话跟他汇报。"
                + "他让你加生词时（从 Notion 生词本导，或者精读时直接说的）：先 extraction_guide 读「背单词」那一节，"
                + "list_library 对一遍已经导过的，新词用 look_up 查牛津英汉、照抄释义，add_to_inbox 放进待审。"
                + "他让你看错题、问自己老错在哪时：read_mistakes 读错题集，按他记的错因给针对性的意见。"
                + "他让你改他标的「出得不好」的题时：read_flagged 读，先把改法讲给他听，他同意了再 fix_flagged。他是零基础自学考研数学，别甩术语。",
        ])
    case "ping":
        reply(id, result: [:])
    case "tools/list":
        reply(id, result: ["tools": tools])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        do {
            let content: [[String: Any]]
            switch name {
            case "extraction_guide": content = [["type": "text", "text": try guide()]]
            case "read_material": content = try readMaterial(args)
            case "list_library": content = [["type": "text", "text": listLibrary(args)]]
            case "add_to_inbox": content = [["type": "text", "text": try addToInbox(args)]]
            case "read_inbox": content = [["type": "text", "text": readInbox(args)]]
            case "look_up": content = [["type": "text", "text": try lookUp(args)]]
            case "read_mistakes": content = [["type": "text", "text": readMistakes(args)]]
            case "read_flagged": content = [["type": "text", "text": readFlagged(args)]]
            case "fix_flagged": content = [["type": "text", "text": try fixFlagged(args)]]
            case "annotate": content = [["type": "text", "text": try annotate(args)]]
            case "edit_inbox": content = [["type": "text", "text": try editInbox(args)]]
            default: reply(id, error: -32602, "没有这件工具：\(name)"); return
            }
            reply(id, result: ["content": content])
        } catch {
            // 工具本身出的错要当成结果回去（isError），Claude 才看得见原因、能改了再试。
            let why = (error as? ToolError)?.why ?? error.localizedDescription
            reply(id, result: ["content": [["type": "text", "text": why]], "isError": true])
        }
    default:
        reply(id, error: -32601, "不认识这个请求：\(method)")
    }
}

@main
struct Connector {
    @MainActor
    static func main() {
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty,
                  let data = line.data(using: .utf8),
                  let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            handle(message)
        }
    }
}
