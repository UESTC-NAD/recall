import SwiftUI

/// 错题集。两层，跟待审、回顾一个路子：列表只是索引，点进去是那道题原来的样子。
///
/// 每次打开现从流水里数（`Library.wrongBook`），不另存一份 —— 见 `MistakeBook`。
/// 这儿**一个能动进度的控件都没有**；错因能改，它不碰进度。
struct MistakesView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    /// 「重练这些」：关上错题集、开一轮（由首页那层推进导航）。
    var start: (SessionTarget) -> Void = { _ in }

    @State private var entries: [WrongEntry] = []
    /// 按错因筛。nil = 全部；`.none` 那一档单独用 `unnoted` 表示。
    @State private var filter: MistakeReason?
    @State private var unnoted = false
    @State private var opened: WrongEntry?
    /// 「按知识点」：列出被错题牵连最多的知识点（`MistakeBook.byKnowledge`）。
    @State private var byKnowledge = false
    /// 点了某一条知识点：只看牵连到它的那几道错题。
    @State private var focus: UUID?

    private var shown: [WrongEntry] {
        var list = entries
        if let focus { list = list.filter { MistakeBook.implicated($0).contains(focus) } }
        if unnoted { return list.filter { $0.reasons.isEmpty && $0.notes.isEmpty } }
        guard let filter else { return list }
        return list.filter { $0.reasons.contains(filter) }
    }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            if let opened {
                detail(opened)
            } else {
                list
            }
        }
        .windowSize(width: 880, height: 700)
        .onAppear(perform: reload)
    }

    private func reload() { entries = library.wrongBook() }

    // MARK: 列表

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("错题集").font(.system(size: 18, weight: .bold)).foregroundStyle(Palette.text)
                Text("\(entries.count) 道").font(.caption).foregroundStyle(Palette.textFaint)
                Spacer()
                Button("关上") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)

            if !entries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("全部 \(entries.count)", on: filter == nil && !unnoted && !byKnowledge && focus == nil) {
                            filter = nil; unnoted = false; byKnowledge = false; focus = nil
                        }
                        // 按知识点归拢：书上的题标了「用到哪几条」，刷的题本身就是那一条。
                        if !MistakeBook.byKnowledge(entries).isEmpty {
                            chip("按知识点", on: byKnowledge) { byKnowledge = true; focus = nil; filter = nil; unnoted = false }
                        }
                        if let focus, let atom = library.atom(focus) {
                            chip("只看「\(MathText.plain(atom.title).replacingOccurrences(of: "$", with: ""))」 ✕", on: true) {
                                self.focus = nil
                            }
                        }
                        ForEach(MistakeReason.allCases, id: \.self) { reason in
                            let count = entries.filter { $0.reasons.contains(reason) }.count
                            if count > 0 {
                                chip("\(reason.label) \(count)", on: filter == reason) { filter = reason; unnoted = false; byKnowledge = false }
                            }
                        }
                        let bare = entries.filter { $0.reasons.isEmpty && $0.notes.isEmpty }.count
                        if bare > 0 {
                            chip("没记错因 \(bare)", on: unnoted) { filter = nil; unnoted = true; byKnowledge = false }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 10)
            }
            Divider().overlay(Palette.hairline)

            if entries.isEmpty {
                // 说清是哪一种空：不是坏了，是真没错过（或者错题都是很早以前、知识点已经删掉的）。
                Text("还没有错题。练里答错、半对的题，刷里判断、选择答错的题，都会出现在这儿。")
                    .font(.callout).foregroundStyle(Palette.textFaint)
                    .padding(24)
                Spacer()
            } else if byKnowledge {
                knowledgeList
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        redoBar
                        ForEach(shown) { entry in
                            Button { opened = entry } label: { row(entry) }
                                .buttonStyle(.plain)
                        }
                        Text("想让 Claude 帮你看看老错在哪：在 Claude 聊天页里说「看看我的错题」。")
                            .font(.caption).foregroundStyle(Palette.textFaint)
                            .padding(.top, 8)
                    }
                    .padding(16)
                }
            }
        }
    }

    /// 「重练这些」：按眼前筛出来的那几行（全部 / 某个错因 / 牵连某条知识点的）开一轮。
    ///
    /// 书上的题和刷的知识点**分两个按钮**：两条模式的界面、节奏完全不同，混不进一轮。
    /// 照常记进度（跟突击一样）—— 这是真做了一遍，不是翻看。
    @ViewBuilder
    private var redoBar: some View {
        let plan = MistakeBook.redo(shown)
        if !plan.items.isEmpty || !plan.atoms.isEmpty || plan.today > 0 {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if !plan.items.isEmpty {
                        redoButton("练这 \(plan.items.count) 道书上的题", tint: Palette.cyan) {
                            start(SessionTarget(title: "错题重练", mode: .study,
                                                atomIDs: [], isCram: true, itemIDs: plan.items))
                        }
                    }
                    if !plan.atoms.isEmpty {
                        redoButton("刷这 \(plan.atoms.count) 个知识点", tint: Palette.violet) {
                            start(SessionTarget(title: "错题重刷", mode: .drill,
                                                atomIDs: plan.atoms, isCram: true))
                        }
                    }
                }
                if plan.today > 0 {
                    // 说清为什么少了几道：不说的话，人会以为按钮上的数算错了。
                    Text("今天刚做过的 \(plan.today) 道明天再练：刚看完答案再做，考的是短期记忆。")
                        .font(.caption).foregroundStyle(Palette.textFaint)
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func redoButton(_ text: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: "arrow.counterclockwise")
                .font(.callout.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Capsule().fill(tint.opacity(0.18)))
                .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }

    /// 被错题牵连的知识点，多的在前。点一条就回到错题列表、只看牵连到它的。
    private var knowledgeList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(MistakeBook.byKnowledge(entries), id: \.atomID) { group in
                    if let atom = library.atom(group.atomID) {
                        Button {
                            focus = group.atomID
                            byKnowledge = false
                        } label: {
                            HStack(spacing: 10) {
                                FormulaText(text: atom.title, font: .system(size: 15, weight: .semibold), size: 15,
                                            color: Palette.text, webColor: Palette.textHex, interactive: false)
                                Spacer()
                                Text("牵连 \(group.entries.count) 道错题")
                                    .font(.caption).foregroundStyle(group.entries.count > 1 ? Palette.bad : Palette.textFaint)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassCard(radius: 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("书上的题要先标上「用到了哪几条知识点」才算得进来：在 Claude 聊天页说「给第一章的题标上用到的知识点」。")
                    .font(.caption).foregroundStyle(Palette.textFaint)
                    .padding(.top, 8)
            }
            .padding(16)
        }
    }

    private func row(_ entry: WrongEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(entry.mode == .study ? "练" : "刷")
                    .font(.caption2.bold())
                    .foregroundStyle(entry.mode == .study ? Palette.cyan : Palette.violet)
                FormulaText(text: entry.atom.title, font: .system(size: 15, weight: .semibold), size: 15,
                            color: Palette.text, webColor: Palette.textHex, interactive: false)
                Spacer()
                Text("错 \(entry.times) 次 · \(entry.lastWrong.at.formatted(.dateTime.month().day()))")
                    .font(.caption).foregroundStyle(Palette.textFaint)
            }
            if let item = entry.item {
                // 先换字、再让 lineLimit 截：原来先截 80 个字再换，截在公式中间就露出「$f(x)=\be」这种生肉。
                Text(RichText.line(item.payload.displayPrompt))
                    .font(.caption).foregroundStyle(Palette.textDim).lineLimit(2)
            }
            HStack(spacing: 6) {
                ForEach(entry.reasons, id: \.self) { reason in
                    Text(reason.label).font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Palette.violet.opacity(0.16)))
                        .foregroundStyle(Palette.violet)
                }
                if let note = entry.notes.first {
                    Text("「\(note)」").font(.caption2).foregroundStyle(Palette.textDim).lineLimit(1)
                }
                if entry.reasons.isEmpty && entry.notes.isEmpty {
                    Text("没记错因").font(.caption2).foregroundStyle(Palette.textFaint)
                }
                Spacer()
                if entry.fixedLater {
                    Text("后来答对了").font(.caption2).foregroundStyle(Palette.good)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 12)
        .contentShape(Rectangle())
    }

    private func chip(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.caption)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(on ? Palette.violet.opacity(0.22) : Palette.hairline.opacity(0.4)))
                .foregroundStyle(on ? Palette.violet : Palette.textDim)
        }
        .buttonStyle(.plain)
    }

    // MARK: 一道题

    private func detail(_ entry: WrongEntry) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    opened = nil
                    reload()      // 刚改过错因，列表上的记号跟着变
                } label: {
                    Label("全部", systemImage: "chevron.left").font(.caption)
                }
                .buttonStyle(.plain).foregroundStyle(Palette.textDim)
                .keyboardShortcut(.cancelAction)
                Spacer()
                Text("错了 \(entry.times) 次，最近一次 \(entry.lastWrong.at.formatted(.dateTime.month().day()))"
                     + (entry.fixedLater ? "，后来答对了" : ""))
                    .font(.caption).foregroundStyle(Palette.textFaint)
            }
            .padding(14)
            Divider().overlay(Palette.hairline)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let place = [entry.atom.subject, entry.atom.chapter, entry.atom.section].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !place.isEmpty { Text(place).font(.caption).foregroundStyle(Palette.textFaint) }
                    if let item = entry.item {
                        // 跟回顾那一屏同一份：题面、选项、你当时选的、正确答案。
                        QuestionFace(payload: item.payload, mode: entry.mode,
                                     chose: entry.lastWrong.answer, scratch: entry.lastWrong.scratch,
                                     figure: item.figure)
                    } else {
                        Text("这道题本身找不到了（多半是刷里代码拼的题被换掉了），知识点还在。")
                            .font(.caption).foregroundStyle(Palette.textFaint)
                    }
                    ExplanationBlock(atom: entry.atom, note: entry.item?.readableNote ?? "",
                                     mode: entry.mode, hits: entry.lastWrong.pointHits)
                    if let item = entry.item { UsesRow(atoms: library.usedAtoms(of: item), tint: Palette.violet) }
                    MistakePicker(initial: library.mistakes[entry.lastWrong.id]
                                    ?? Mistake(logID: entry.lastWrong.id, atomID: entry.atom.id, itemID: entry.item?.id),
                                  tint: Palette.violet) { library.record($0) }
                        .id(entry.lastWrong.id)
                    if entry.notes.count > 1 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("以前几次写的").font(.caption).foregroundStyle(Palette.textFaint)
                            ForEach(entry.notes.dropFirst(), id: \.self) { Text("「\($0)」").font(.caption).foregroundStyle(Palette.textDim) }
                        }
                    }
                }
                .padding(22)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            .id(entry.id)
        }
    }
}
