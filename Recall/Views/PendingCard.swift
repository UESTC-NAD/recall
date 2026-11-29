import SwiftUI
import UniformTypeIdentifiers

/// 待审的第二层：**这一条收下之后，长什么样。**
///
/// 用户提的，原话：「我在审核题目的时候，并不能完全看到题目的信息。
/// 我希望我审核题目的页面和刷题页面一样，只不过没有答题选项。
/// 这样才能容易暴露有 bug 的题目。」
///
/// 所以这一屏摆的不是摘要，是**真题**：
///
/// - 「刷」那半边，拿 `ItemFactory` **真造一遍**给你看 ——
///   摆的就是将来会撞见的那几道，不是「会出 4 道题」这种话。
///   那条「合上书，说出『几个常用的泰勒公式』」的荒唐题，
///   摆出来一眼就看见了，摆成数字你一辈子发现不了
/// - 「练」那半边，教辅原题原样摆出来，带正确答案和解析
///
/// 题面、选项、解析这几块跟回顾那一屏**是同一份代码**
/// （`QuestionFace` / `ExplanationBlock`）—— 这正是「跟刷题界面一样」的兑现方式。
struct PendingCard: View {
    @Environment(Library.self) private var library
    @Environment(Inbox.self) private var inbox

    /// 整个待审队列，按界面上的顺序摊平。⌘↑ / ⌘↓ 在它里面走。
    let all: [Pending]
    @Binding var index: Int
    var back: () -> Void

    /// 「刷」里会出成什么题 —— 算一次存着。
    ///
    /// **不能每次重画都重造**：判断题一半概率出真陈述、选择题的干扰项是抽的，
    /// 每重画一次就换一副面孔，那没法审。
    @State private var previews: [Item] = []

    private var entry: Pending { all[index] }
    private var atom: Atom { entry.atom }
    private var ink: FaceInk { FaceInk(mode: .drill) }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider().overlay(Palette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    head
                    if let old = entry.replacing { replacingBlock(old) }
                    knowledge
                    drillSide
                    studySide
                }
                .padding(22)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            // **换一条就把滚动条拨回顶上。** 不拨的话，⌘↓ 翻到下一条时
            // 落在上一条滚到的那个高度上 —— 一睁眼在人家卡片的中间，
            // 还以为这条没有标题。给 ScrollView 换个身份，它就是新的。
            .id(entry.id)
        }
        .task(id: entry.id) { rebuild() }
    }

    // MARK: 顶栏

    private var bar: some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Label("全部", systemImage: "chevron.left").font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.textDim)
            .keyboardShortcut(.cancelAction)

            Text("第 \(index + 1) 条　·　共 \(all.count) 条")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.textDim)
            Spacer()
            // 快捷键带 ⌘：光秃秃的方向键留给滚动（一条底下摆着好几道题，滚不动更难受）。
            Button { step(-1) } label: { Image(systemName: "chevron.up").font(.caption) }
                .buttonStyle(.plain).foregroundStyle(Palette.textDim)
                .disabled(index == 0)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("上一条（⌘↑）")
            Button { step(1) } label: { Image(systemName: "chevron.down").font(.caption) }
                .buttonStyle(.plain).foregroundStyle(Palette.textDim)
                .disabled(index >= all.count - 1)
                .keyboardShortcut(.downArrow, modifiers: .command)
                .help("下一条（⌘↓）")

            Divider().frame(height: 14).overlay(Palette.hairline)

            Button("丢掉") { inbox.reject(entry) }
                .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.bad)
            // **收下绑 ⌘回车，不绑光秃秃的回车。** 这一屏有输入框（要点的关键词），
            // 而按下去就是往题库里塞东西 —— 跟「开抽」那个花钱的按钮同一条规矩。
            Button("收下") { inbox.approve(entry, into: library) }
                .font(.caption)
                .keyboardShortcut(.return, modifiers: .command)
                .help("收下，并进题库（⌘回车）")
        }
        .padding(14)
    }

    /// 这道书上的题收下之后「用到」哪几条：只改标注的看它要补的那几条；新抽的按标题现找
    /// （题库里的 + 同在待审里的），找不到的摆出来。
    private func usesPreview(_ item: Item) -> (atoms: [Atom], missing: [String]) {
        let waiting = all.map(\.atom)
        let lookup = { (id: UUID) in library.atom(id) ?? waiting.first { $0.id == id } }
        if let ids = entry.edits?.uses?[item.id.uuidString] { return (ids.compactMap(lookup), []) }
        if let titles = item.usesTitles {
            let found = library.resolveUses(titles, for: item, extra: waiting)
            return (found.ids.compactMap(lookup), found.missing)
        }
        return (library.usedAtoms(of: item), [])
    }

    private func step(_ delta: Int) {
        let next = index + delta
        guard all.indices.contains(next) else { return }
        index = next
    }

    // MARK: 头

    private var head: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                let where_ = [atom.subject, atom.chapter, atom.section].filter { !$0.isEmpty }.joined(separator: " · ")
                if !where_.isEmpty { Text(where_) }
                Text("【\(atom.kind.label)】").foregroundStyle(Palette.violet)
                Spacer()
                if !entry.origin.isEmpty { Text(entry.origin) }
            }
            .font(.caption)
            .foregroundStyle(Palette.textFaint)

            FormulaText(text: atom.title, font: .system(size: 22, weight: .bold), size: 22,
                        color: ink.text, webColor: ink.textHex, interactive: false)

            HStack(spacing: 8) {
                if let basis = atom.basis {
                    badge(basis.label, color: basis == .marked ? Palette.violet : Palette.gold)
                }
                if let prep = atom.prep {
                    badge(prep.label, color: prep == .preview ? Palette.cyan : Palette.good)
                }
                let drillCount = previews.count + atom.quizzes.count
                badge(drillCount == 0 ? "刷里出不了题" : "刷 \(drillCount) 道",
                      color: drillCount == 0 ? Palette.textFaint : Palette.violet)
                badge(entry.items.isEmpty ? "没带原题" : "练 \(entry.items.count) 道",
                      color: entry.items.isEmpty ? Palette.textFaint : Palette.cyan)
                if let dropped = entry.droppedItems, dropped > 0 {
                    badge("丢了 \(dropped) 道", color: Palette.bad)
                }
            }

            if let edits = entry.edits {
                Text("只改标注：\(edits.summary)。知识点的内容、题、进度都不动，下面摆的是它现在的样子。")
                    .font(.caption.bold())
                    .foregroundStyle(Palette.cyan)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // **手写认出来的要逐字对**：手写比印刷体容易认错得多，实测还凭空编出过一条
            // 页面上根本没有的。认错一个符号，他会照着错的背下去。
            if atom.basis == .handwriting {
                Text("✍︎ 这条是从你的手写认出来的。手写容易认错，逐字对一遍再收下。")
                    .font(.caption.bold())
                    .foregroundStyle(Palette.gold)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // 打包警告这类话就摆在最上面 —— 审这一屏的目的是逮毛病，不是欣赏。
            ForEach(entry.problems, id: \.self) { problem in
                Text("⚠︎ \(problem)")
                    .font(.caption)
                    .foregroundStyle(Palette.gold)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }

    // MARK: 这条知识点

    private var knowledge: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(atom.kind == .word ? "这个词" : "这条知识点")
            if atom.kind == .word {
                HStack(spacing: 14) {
                    SpeakButton(word: atom.title, phonetic: atom.phonetic).font(.callout)
                    DictionaryLink(word: atom.title)
                }
            }
            if !atom.statement.isEmpty {
                FormulaText(text: atom.statement, font: .system(size: 15), size: 15,
                            color: ink.dim, webColor: ink.dimHex, interactive: false)
            }
            if let formula = atom.formula, !formula.latex.isEmpty {
                LabeledBlock("公式（「写出××的公式」那道题的标准答案）",
                             formula.latex, color: Palette.good, mode: .drill)
            }
            if atom.points.isEmpty {
                Text("没有要点。**这多半是正常的** —— 一页全是题、没有讲解的时候，"
                     + "每道题挂的这条只是个归档标签，进不了刷。")
                    .font(.caption).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(atom.points) { point in
                    PointRow(point: point, entry: entry) { rebuild() }
                }
            }
        }
    }

    // MARK: 「刷」那半边

    private var drillSide: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("进「刷」之后会出成这样的题")
            if !atom.quizzes.isEmpty {
                Text(LocalizedStringKey("这几道是**出题老师写的**，刷的时候轮着出。"
                     + "答案是它标的 —— **标错了就丢掉那一道**，别让错的背进去。"))
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(atom.quizzes) { quiz in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(quiz.kind.label)
                                .font(.caption2.bold()).foregroundStyle(Palette.violet)
                            Spacer()
                            // 只改标注的条目收下时只换节名，这儿改了也不会生效 —— 干脆不给改。
                            if entry.edits == nil {
                                Button("丢掉这道") { drop(quiz) }
                                    .buttonStyle(.plain).font(.caption2).foregroundStyle(Palette.bad)
                            }
                        }
                        QuestionFace(payload: quiz.payload, mode: .drill, promptSize: 17)
                        if !quiz.note.isEmpty {
                            LabeledBlock("为什么", quiz.note, color: ink.dim, mode: .drill)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(radius: 14)
                }
            }
            if previews.isEmpty && atom.quizzes.isEmpty {
                Text(reasonItCannotDrill)
                    .font(.caption).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // 拼起来的字串不认 `**`，得包成 LocalizedStringKey（见 CLAUDE.md「界面上踩过的四个坑」）。
                Text(LocalizedStringKey("下面这几道是**现造出来给你看的**，不是存下来的题。"
                     + "干扰项是从同章节别的知识点那儿借的，真出题时也这么借。"))
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(previews) { item in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(item.kind.label)
                            .font(.caption2.bold()).foregroundStyle(Palette.violet)
                        QuestionFace(payload: item.payload, mode: .drill, promptSize: 17)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard(radius: 14)
                }
            }
        }
    }

    /// 出不了题时要说清是**哪一种**空。摆个 0 会让人以为软件坏了。
    private var reasonItCannotDrill: String {
        if atom.points.isEmpty && atom.formula == nil {
            return "这条进不了刷：没有要点也没有公式，它只是这道题的归档标签 —— "
                + "只有一个名字的条目进刷会冒出「合上书，说出『××』」这种假题，所以挡住了。"
        }
        if !atom.points.contains(where: \.quizzable) {
            return "这条出不了判断题和选择题：一条要点都指不出「哪个词是答案」。"
                + "在上面那几个框里补一个词就能出了 —— 比重抽一趟便宜得多。"
        }
        return "这条出不了刷的题。"
    }

    // MARK: 「练」那半边

    private var studySide: some View {
        VStack(alignment: .leading, spacing: 14) {
            section("进「练」的教辅原题")
            if entry.items.isEmpty {
                Text("这一条没带原题。练只出书上印着的题，一道都不现造 —— 所以练那边不会出现它。")
                    .font(.caption).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(entry.items) { item in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Text(item.kind.label).font(.caption2.bold()).foregroundStyle(Palette.cyan)
                        if item.payload.answerText.isEmpty {
                            Text("没有答案").font(.caption2.bold()).foregroundStyle(Palette.bad)
                        }
                    }
                    QuestionFace(payload: item.payload, mode: .study, promptSize: 17, figure: item.figure)
                    if entry.edits == nil { FigureControls(item: item, entry: entry) }
                    let uses = usesPreview(item)
                    UsesRow(atoms: uses.atoms, missing: uses.missing)
                    // **这儿只摆解析，不摆要点和出处。**
                    // `ExplanationBlock` 那一份还会连着知识点和要点一起摆 ——
                    // 一条底下五道题就重复五遍，而那两样就在这一屏上面，抬头就看得见。
                    let note = PromptText.stripAnswerLetter(item.readableNote)
                    if !note.isEmpty {
                        LabeledBlock("解析（书上印的）", note, color: ink.dim, mode: .study)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassCard(radius: 14)
            }
            if let dropped = entry.droppedItems, dropped > 0 {
                Text("还有 \(dropped) 道在门口就被丢了 —— 上面那几行 ⚠︎ 说了是为什么。")
                    .font(.caption.bold()).foregroundStyle(Palette.bad)
            }
        }
    }

    // MARK: Claude 改的题

    /// 这一条是 Claude 改「出得不好的题」交上来的：把换掉的那道原样摆出来，跟下面的新题对着看。
    private func replacingBlock(_ old: Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("这是 Claude 改的题。收下之后，下面「练」或「刷」里的新题换掉这一道（进度不动）：")
                .font(.caption.bold()).foregroundStyle(Palette.gold)
            if let summary = old.complaint?.summary, !summary.isEmpty {
                Text("你当时说的毛病：\(summary)").font(.caption).foregroundStyle(Palette.bad)
            }
            QuestionFace(payload: old.payload, mode: old.origin == .manual ? .study : .drill,
                         promptSize: 15, figure: old.figure)
                .opacity(0.7)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.gold.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
    }

    // MARK: 小件

    private func section(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider().overlay(Palette.hairline)
            Text(title).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.textDim)
        }
    }

    /// 真造一遍「刷」会出的题。
    ///
    /// `pool` 是借干扰项的邻居：题库里同科目同章节的，**加上同一批待审里的别人** ——
    /// 这一条将来收下之后，就是跟这些人借词。拿别的池子预览等于预览了个假的。
    private func rebuild() {
        let atom = entry.atom
        var pool = library.atoms(in: atom.subject, chapter: atom.chapter)
        pool += all.map(\.atom).filter { $0.id != atom.id }

        var made: [Item] = []
        // 老师写过的那种题在上面整摞摆着，这儿只造剩下的（回忆、自述，或者老师没写的那种）。
        for (offset, kind) in atom.availableKinds(in: .drill).enumerated()
        where ItemFactory.authored(kind, for: atom).isEmpty {
            // 种子从知识点的 id 来：同一条每次看都是同一副面孔。
            var rng = SeededGenerator(seed: PendingCard.seed(atom.id) &+ UInt64(offset))
            if let item = ItemFactory.make(kind, for: atom, pool: pool, using: &rng) {
                made.append(item)
            }
        }
        previews = made
    }

    /// 丢掉出题老师写的一道。答案标错、问得含糊的，留着就会被背进去。
    private func drop(_ quiz: Quiz) {
        var edited = entry
        edited.atom.quizzes.removeAll { $0.id == quiz.id }
        inbox.update(edited)
        rebuild()
    }

    /// UUID 揉成一个稳定的种子。`hashValue` 不行 —— Swift 的哈希每次运行都换种子，
    /// 那样关掉重开预览就变了样。
    private static func seed(_ id: UUID) -> UInt64 {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        withUnsafeBytes(of: id.uuid) { bytes in
            for byte in bytes { value = (value ^ UInt64(byte)) &* 0x100_0000_01b3 }
        }
        return value
    }
}

/// 一条要点，**能当场改**。
///
/// 为什么要能改：提示词里现在明说「指不出哪个词是答案就留空，留空比硬凑一个好」——
/// 于是留空的要点会变多，而留空的要点出不了判断题和选择题。
/// 在这儿补一个词，比重抽一趟便宜得多（重抽是花钱的）。
///
/// 改完要**重造预览**（`changed`）：补了个词，上面那几道题当场就该多出来一道，
/// 否则你不知道自己补对了没有。
private struct PointRow: View {
    @Environment(Inbox.self) private var inbox
    let point: KeyPoint
    let entry: Pending
    var changed: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            FormulaText(text: point.text, font: .system(size: 13), size: 13,
                        color: Palette.text, webColor: Palette.textHex, interactive: false)
            HStack(spacing: 8) {
                TextField("哪个词是答案（留空就只能用来复述）", text: Binding(
                    get: { point.keyword },
                    set: { setKeyword($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.caption2)
                .frame(maxWidth: 240)
                .disabled(entry.edits != nil)       // 只改标注的条目：改了收下也不生效
                if point.quizzable {
                    Text("出得了判断/选择").font(.caption2).foregroundStyle(Palette.good)
                } else if !point.keyword.isEmpty {
                    Text(point.text.contains(point.keyword) ? "这个词不像答案，像名头" : "这个词不在上面那句话里")
                        .font(.caption2).foregroundStyle(Palette.gold)
                }
                Spacer()
                if entry.edits == nil {
                    Button("删掉这条") { remove() }
                        .buttonStyle(.plain).font(.caption2).foregroundStyle(Palette.bad)
                }
            }
            if !point.distractors.isEmpty {
                Text("干扰项：\(point.distractors.joined(separator: " / "))")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
            }
        }
        .padding(.leading, 4)
    }

    private func setKeyword(_ text: String) {
        guard let at = entry.atom.points.firstIndex(where: { $0.id == point.id }) else { return }
        var edited = entry
        edited.atom.points[at].keyword = text.trimmingCharacters(in: .whitespaces)
        inbox.update(edited)
        changed()
    }

    /// 删一条要点 = 「这句话不该当知识点背」。
    ///
    /// 模型偶尔会把某道题的解题步骤当成知识点交上来。那种句子离了那道题就不成立，
    /// 拿它出判断题会出成病句。删掉它，题那边一个字不受影响 ——
    /// 书上的解析本来就跟着题走。
    private func remove() {
        var edited = entry
        edited.atom.points.removeAll { $0.id == point.id }
        inbox.update(edited)
        changed()
    }
}

/// 原题配图的那两三个按钮。Claude 剪歪了、画错了，或者漏配了，在这儿当场改。
///
/// 只认粘贴和拖进来：截图（⌘⇧4 截完直接 ⌘V，或者把截图缩略图拖过来）是最顺手的，
/// 再弄一个「选文件」的对话框，就得先存成文件再去找。
private struct FigureControls: View {
    @Environment(Inbox.self) private var inbox
    let item: Item
    let entry: Pending
    @State private var targeted = false
    @State private var trouble: String?

    var body: some View {
        HStack(spacing: 14) {
            Button(item.figure == nil ? "配一张图（粘贴剪贴板里的）" : "换成剪贴板里的图") { paste() }
            if item.figure != nil {
                Button("去掉图") { set(nil) }.foregroundStyle(Palette.bad)
            }
            Text(targeted ? "松手就换上这张" : "也可以把图片直接拖到这一行")
                .foregroundStyle(targeted ? Palette.good : Palette.textFaint)
            if let trouble { Text(trouble).foregroundStyle(Palette.bad) }
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(Palette.cyan)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onDrop(of: [.image], isTargeted: $targeted) { providers in
            guard let provider = providers.first else { return false }
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                Task { @MainActor in store(data) }
            }
            return true
        }
    }

    private func paste() {
        store(Clipboard.imageData())
    }

    private func store(_ data: Data?) {
        guard let data else { trouble = "剪贴板里没有图"; return }
        do {
            set(try Figures.save(data: data, in: DataLocation.current))
        } catch {
            trouble = "这张图存不下来：\(error.localizedDescription)"
        }
    }

    private func set(_ name: String?) {
        trouble = nil
        var edited = entry
        guard let index = edited.items.firstIndex(where: { $0.id == item.id }) else { return }
        edited.items[index].figure = name
        inbox.update(edited)
    }
}
