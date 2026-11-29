import SwiftUI

/// 待审队列。模型抽出来的知识点先在这儿排队，你点头才进题库。
///
/// 界面上刻意把「毛病」摆在最显眼处：审这一屏的目的不是欣赏模型写得多好，
/// 是**逮住它编错的那几条**。
struct InboxView: View {
    @Environment(Library.self) private var library
    @Environment(Inbox.self) private var inbox
    @Environment(\.dismiss) private var dismiss

    /// 正在看第几条（`flat` 里的下标）。nil = 还在列表上。
    ///
    /// **两层，跟回顾那一屏一个路子**：列表只是索引，点进去是这一条收下之后
    /// 真正会长成的样子。原来是就地展开一个要点列表 —— 题只数个数，
    /// 题面、选项、答案一个字都看不见，而「这道题出得烂」只有摆成做题时那个样子
    /// 才看得出来。用户是刷到一半才发现题有毛病的。
    @State private var showing: Int?
    /// 正在给哪一批换章节。
    @State private var moving: Moving?

    struct Moving: Identifiable {
        var id: UUID
        var subject: String
        var chapter: String
    }

    /// 队列按界面上的顺序摊平。⌘↑ / ⌘↓ 在它里面走，收下一条之后下一条自动顶上来。
    private var flat: [Pending] { inbox.batches.flatMap(\.items) }

    var body: some View {
        Group {
            if let showing, flat.indices.contains(showing) {
                PendingCard(all: flat,
                            index: Binding(get: { showing }, set: { self.showing = $0 }),
                            back: { self.showing = nil })
            } else {
                list
            }
        }
        .windowSize(width: 880, height: 700)
        .background(Palette.ink)
        .sheet(item: $moving) { target in
            ChapterPicker(title: "这一批放进哪一章", confirm: "放过去",
                          subject: target.subject, chapter: target.chapter) { subject, chapter in
                inbox.move(batch: target.id, subject: subject, chapter: chapter)
            }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Palette.hairline)
            if inbox.isEmpty {
                empty
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(inbox.batches, id: \.id) { batch in
                            batchSection(batch)
                        }
                    }
                    .padding(18)
                }
            }
        }
    }

    /// 这一条在摊平的队列里排第几 —— 点「看看」要跳到它那儿去。
    private func position(of item: Pending) -> Int? {
        flat.firstIndex { $0.id == item.id }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("待审").font(.title2.bold()).foregroundStyle(Palette.text)
                Text(inbox.isEmpty ? "模型抽出来的知识点会先到这儿" : "\(inbox.count) 条等着你点头")
                    .font(.caption).foregroundStyle(Palette.textDim)
            }
            Spacer()
            Button("关掉") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(18)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "tray").font(.system(size: 38)).foregroundStyle(Palette.textFaint)
            Text("这儿是空的").font(.headline).foregroundStyle(Palette.textDim)
            Text("按右上角那个抽资料的按钮，抽出来的东西会先到这里排队，\n你一条条看过、点头，才会进题库。\n资料里的**题**归「练」，讲解整理成的**知识点**归「刷」，这儿分两摞摆给你看。")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.textFaint)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func batchSection(_ batch: (id: UUID, origin: String, at: Date, items: [Pending])) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(batch.origin.isEmpty ? "不知道从哪儿来的" : batch.origin)
                        .font(.headline).foregroundStyle(Palette.text)
                    // **两摞分开数。** 原来只说「39 条」，说的是知识点的条数 ——
                    // 而这本书没印讲解，那 39 条底下一条要点都没有，
                    // 进了题库一道「刷」的题都出不了。不分开数，你看不出这件事。
                    let forDrill = batch.items.filter { !$0.atom.availableKinds(in: .drill).isEmpty }.count
                    let forStudy = batch.items.reduce(0) { $0 + $1.items.count }
                    // 「两个都要」时分开数：他标的几条、模型补的几条。
                    let supplemented = batch.items.filter { $0.atom.basis == .supplement }.count
                    // 来自手写的单独数：这几条要逐字对。
                    let handwritten = batch.items.filter { $0.atom.basis == .handwriting }.count
                    let edits = batch.items.filter { $0.edits != nil }.count
                    HStack(spacing: 8) {
                        if edits == batch.items.count {
                            Text("只改标注 \(edits) 条：内容、题、进度都不动").foregroundStyle(Palette.cyan)
                        } else {
                        // 整批是预习还是复习（连接器按批填的，一批里都一样）。
                        if let prep = batch.items.first?.atom.prep, batch.items.allSatisfy({ $0.atom.prep == prep }) {
                            Text(prep.label).foregroundStyle(prep == .preview ? Palette.cyan : Palette.good)
                            Text("·").foregroundStyle(Palette.textFaint)
                        }
                        Text("能进「刷」\(forDrill) 条")
                            .foregroundStyle(forDrill > 0 ? Palette.violet : Palette.textFaint)
                        Text("·").foregroundStyle(Palette.textFaint)
                        Text("题 \(forStudy) 道，进「练」")
                            .foregroundStyle(forStudy > 0 ? Palette.cyan : Palette.textFaint)
                        if supplemented > 0 {
                            Text("·").foregroundStyle(Palette.textFaint)
                            Text("其中 \(supplemented) 条是补充的").foregroundStyle(Palette.gold)
                        }
                        if handwritten > 0 {
                            Text("·").foregroundStyle(Palette.textFaint)
                            Text("\(handwritten) 条来自你的手写，要逐字对").foregroundStyle(Palette.gold)
                        }
                        }
                        Text("·").foregroundStyle(Palette.textFaint)
                        Text(batch.at.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(Palette.textFaint)
                    }
                    .font(.caption2)
                }
                Spacer()
                // 章节定错了不用整批重抽：抽的时候是先定好的（Claude 是照书的页眉自己定的），
                // 在这儿换一章就是。
                Button("放进哪一章…") {
                    let first = batch.items.first?.atom
                    moving = Moving(id: batch.id, subject: first?.subject ?? "", chapter: first?.chapter ?? "")
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(Palette.violet)
                Button("整批丢掉") { inbox.rejectBatch(batch.id) }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(Palette.bad)
                Button("整批收下") { inbox.approveBatch(batch.id, into: library) }
                    .font(.caption)
            }
            ForEach(batch.items) { item in
                pendingRow(item)
            }
        }
    }

    private func pendingRow(_ item: Pending) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    // 标题里现在普遍带公式（「$e^x$ 的麦克劳林展开」）—— 一条只装一件事
                    // 之后，每条的名字就是那个公式本身。生的 `$…$` 摆在列表里没法看。
                    Text(RichText.line(item.atom.title))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.text)
                    Text([item.atom.subject, item.atom.chapter, item.atom.section].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(Palette.textFaint)
                    // 带回来几道题、丢了几道题，摆在标题底下 ——
                    // 「丢了」这件事不能只躺在底下那一串毛病里，人不会一条条读。
                    // 有来源记号也得摆这一行 —— 原来只在「带题 / 丢题 / 出不了题」时才摆，
                    // 他标的、能正常出题的那几条，「你的手写」「补充的」整行被藏掉了（装上去才看见）。
                    if let edits = item.edits {
                        // 只改标注的条目：内容一个字不动，摆「能进刷」那些徽标只会让人以为来了新东西。
                        Text("只改标注 · \(edits.summary)（内容和进度不变）")
                            .font(.caption2).foregroundStyle(Palette.cyan)
                    } else if !item.items.isEmpty || (item.droppedItems ?? 0) > 0
                        || item.atom.availableKinds(in: .drill).isEmpty || item.atom.basis != nil {
                        HStack(spacing: 6) {
                            // 这一条到底能干什么，一眼看清：
                            // 出不了刷的题的，多半是「只有个名字、没有要点」——
                            // 那是题的归档标签，不是能背的东西。
                            if item.atom.availableKinds(in: .drill).isEmpty {
                                Text(item.items.isEmpty ? "刷练都出不了题" : "只是题的名字，刷里出不了题")
                                    .font(.caption2).foregroundStyle(Palette.textFaint)
                            } else {
                                Text("能进刷")
                                    .font(.caption2).foregroundStyle(Palette.violet)
                            }
                            if let basis = item.atom.basis {
                                Text(basis.label).font(.caption2)
                                    .foregroundStyle(basis == .marked ? Palette.violet : Palette.gold)
                            }
                            if !item.items.isEmpty {
                                Text("原题 \(item.items.count) 道，进练")
                                    .font(.caption2).foregroundStyle(Palette.cyan)
                            }
                            if let dropped = item.droppedItems, dropped > 0 {
                                Text("丢了 \(dropped) 道")
                                    .font(.caption2.bold()).foregroundStyle(Palette.bad)
                            }
                        }
                    }
                    if !item.problems.isEmpty {
                        ForEach(item.problems, id: \.self) { problem in
                            Text("⚠︎ \(problem)").font(.caption2).foregroundStyle(Palette.gold)
                        }
                    }
                }
                Spacer()
                // 「看看」开的是第二层：题面、选项、答案、解析，摆成做题时那个样子。
                Button("看看题") { showing = position(of: item) }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.violet)
                Button("丢掉") { inbox.reject(item) }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.bad)
                Button("收下") { inbox.approve(item, into: library) }
                    .font(.caption)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // 整行都能点开 —— 「看看题」那三个字是个小靶子，而这一屏的正事就是点开看。
        .onTapGesture { showing = position(of: item) }
        .glassCard(radius: 14)
    }
}

/// 挑一个科目和章节。待审里整批换章节、题库里挪一个知识点，都用它。
///
/// **先摆题库里已有的章节，点一下就选中**；新名字才去打字。名字差一个字
/// （「第一章 函数」和「第一章　函数」），收下时就认不出是同一章，题库里凭空多出一章 ——
/// 让人挑比让人打可靠。
struct ChapterPicker: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    let title: String
    let confirm: String
    @State var subject: String
    @State var chapter: String
    let done: (String, String) -> Void

    private var trimmedSubject: String { subject.trimmingCharacters(in: .whitespaces) }
    private var trimmedChapter: String { chapter.trimmingCharacters(in: .whitespaces) }

    /// 打的名字题库里有没有 —— 没有就明说「这是新的一章」，免得以为并进了老的那章。
    private var isNew: Bool {
        !library.chapters(in: trimmedSubject).contains(trimmedChapter)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.title3.bold()).foregroundStyle(Palette.text)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(18)
            Divider().overlay(Palette.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if library.subjects.isEmpty {
                        Text("题库里还没有章节，在下面打一个名字。")
                            .font(.caption).foregroundStyle(Palette.textDim)
                    }
                    ForEach(library.subjects, id: \.self) { name in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(name.isEmpty ? "未分科" : name)
                                .font(.caption.bold()).foregroundStyle(Palette.textDim)
                            ForEach(library.chapters(in: name), id: \.self) { existing in
                                let chosen = name == trimmedSubject && existing == trimmedChapter
                                Button {
                                    subject = name
                                    chapter = existing
                                } label: {
                                    HStack {
                                        Text(existing).foregroundStyle(Palette.text)
                                        Spacer()
                                        if chosen {
                                            Image(systemName: "checkmark").foregroundStyle(Palette.violet)
                                        }
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .background(chosen ? Palette.violet.opacity(0.15) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                }
                .padding(18)
            }

            Divider().overlay(Palette.hairline)
            VStack(alignment: .leading, spacing: 8) {
                Text("或者打一个新名字").font(.caption).foregroundStyle(Palette.textDim)
                HStack {
                    TextField("科目", text: $subject).textFieldStyle(.roundedBorder).frame(width: 160)
                    TextField("章节", text: $chapter).textFieldStyle(.roundedBorder)
                }
                HStack {
                    if !trimmedChapter.isEmpty {
                        Text(isNew ? "这是新的一章，题库里会多出这一章"
                                   : "题库里已经有这一章，会并进去")
                            .font(.caption2)
                            .foregroundStyle(isNew ? Palette.gold : Palette.textFaint)
                    }
                    Spacer()
                    Button(confirm) {
                        done(trimmedSubject, trimmedChapter)
                        dismiss()
                    }
                    .disabled(trimmedChapter.isEmpty)
                }
            }
            .padding(18)
        }
        .windowSize(width: 520, height: 560)
        .background(Palette.ink)
    }
}

/// 把一整章挪到别的课下面，或者单独成一门课。
///
/// 只挑课，不挑章：章名不变（要改名有「改名…」）。目标课里已经有同名的章就并进去。
struct ChapterMoveSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    let subject: String
    let chapter: String
    /// 挪完的结果：没挪成时是理由。
    let done: (String?) -> Void

    @State private var target: String?
    @State private var newCourse = ""

    private var others: [String] { library.subjects.filter { $0 != subject } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("把「\(chapter.isEmpty ? "未分章" : chapter)」挪到…")
                        .font(.title3.bold()).foregroundStyle(Palette.text)
                    Text("这一章底下的知识点和题一起走，进度一点不动")
                        .font(.caption).foregroundStyle(Palette.textDim)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(18)
            Divider().overlay(Palette.hairline)

            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if others.isEmpty {
                        Text("题库里没有别的课。在下面打一个名字，让这一章单独成一门课。")
                            .font(.caption).foregroundStyle(Palette.textDim)
                    }
                    ForEach(others, id: \.self) { name in
                        let chosen = target == name
                        Button {
                            target = name
                            newCourse = ""
                        } label: {
                            HStack {
                                Text(name.isEmpty ? "未分科" : name).foregroundStyle(Palette.text)
                                Spacer()
                                if library.chapters(in: name).contains(chapter) {
                                    Text("已有同名的章，会并进去").font(.caption2).foregroundStyle(Palette.gold)
                                }
                                if chosen { Image(systemName: "checkmark").foregroundStyle(Palette.violet) }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .background(chosen ? Palette.violet.opacity(0.15) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .padding(18)
            }

            Divider().overlay(Palette.hairline)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("或者单独成一门课").font(.caption).foregroundStyle(Palette.textDim)
                    // 多数时候新课就叫这一章原来的名字，点一下填上，要改再改。
                    Button("用这一章的名字") { newCourse = chapter.isEmpty ? "未分章" : chapter }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.violet)
                }
                HStack {
                    TextField("新课的名字", text: $newCourse)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: newCourse) { _, typed in
                            if !typed.trimmingCharacters(in: .whitespaces).isEmpty { target = nil }
                        }
                    Button("挪过去") {
                        let course = newCourse.trimmingCharacters(in: .whitespaces)
                        let destination = course.isEmpty ? (target ?? subject) : course
                        done(library.relocateChapter(chapter, from: subject, to: destination))
                        dismiss()
                    }
                    .disabled(target == nil && newCourse.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(18)
        }
        .windowSize(width: 480, height: 520)
        .background(Palette.ink)
    }
}
