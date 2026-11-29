import SwiftUI

/// 回顾：这一轮到现在为止答过的每一道。
///
/// 两层。**列表只是索引，点进去是那道题原来的样子** ——
/// 摘要看不出当时发生了什么，你要回看的恰恰是「题面、我按的那个、答案」摆在一起的那一屏。
///
/// 第二层（`ReviewCard`）是**只读版的答题界面**：该有的都在，
/// 但一个能动进度的控件都没有。在历史里点一下就多记一次进度，
/// 这种毛病不报错，要过几天才发现某个知识点莫名跳了两档，最难查。
///
/// 只读**不包括「问一下」** —— 那一栏照常能开。答完才能问这条规矩，
/// 在这儿天然就成立（能翻到的都是答过的），而"刚才那道到底为什么错"
/// 正是最该问的时候。
struct ReviewSheet: View {
    let mode: Mode
    let past: [Answered]

    /// 正在看第几道（`past` 里的下标）。nil = 还在列表上。
    @State private var showing: Int?

    var body: some View {
        Group {
            if let showing, past.indices.contains(showing) {
                ReviewCard(mode: mode, past: past, index: Binding(
                    get: { showing },
                    set: { self.showing = $0 }
                ), back: { self.showing = nil })
            } else {
                list
            }
        }
        .background(mode == .drill ? Palette.ink : Palette.calmInk)
        .windowSize(width: 880, height: 700)
    }

    // MARK: 第一层：题号

    private var list: some View {
        VStack(spacing: 0) {
            ReviewBar(mode: mode, title: "回顾",
                      subtitle: "这一轮答过 \(past.count) 道　·　点开哪一道都能看当时那一屏")
            Divider().overlay(Palette.hairline)
            if past.isEmpty {
                // 一道都没答时按钮是灰的，理论上进不来；真进来了也得说句人话
                Spacer()
                Text("这一轮还没答过题。").font(.callout).foregroundStyle(Palette.textFaint)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        // 倒着排：想回看的十有八九是刚才那张
                        ForEach(Array(past.enumerated()).reversed(), id: \.element.id) { pair in
                            row(pair.element, number: pair.offset + 1) { showing = pair.offset }
                        }
                    }
                    .padding(14)
                }
            }
        }
    }

    private func row(_ entry: Answered, number: Int, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                Text("\(number)")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.textFaint)
                    .frame(width: 24, alignment: .trailing)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(RichText.line(entry.atom.title))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Text(entry.kind.label).font(.caption2).foregroundStyle(Palette.textFaint)
                    }
                    // 光看标题常认不出是哪道，给一行题面
                    Text(RichText.line(entry.question.item.payload.displayPrompt))
                        .font(.caption)
                        .foregroundStyle(Palette.textDim)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                VerdictBadge(entry: entry)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.textFaint)
            }
            .padding(12)
            .contentShape(Rectangle())
            .glassCard(radius: 14)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 第二层：那道题当时的样子

/// 只读版的答题界面。
///
/// 看着跟当时那一屏一样（题面、选项、答案、解析），差别只有两处：
/// 选项按不动，多一行「你当时按的是这个」。
private struct ReviewCard: View {
    @Environment(AIStore.self) private var ai
    @Environment(Library.self) private var library
    @State private var flagging = false
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    let mode: Mode
    let past: [Answered]
    @Binding var index: Int
    var back: () -> Void

    @State private var asking = false
    /// 这一道的「问一下」对话：收起再打开接着聊，翻到别的一道才换（见 `TutorKeeper`）。
    @State private var tutors = TutorKeeper()

    private var entry: Answered { past[index] }
    private var tint: Color { Palette.accent(mode) }
    private var dim: Color { mode == .drill ? Palette.textDim : Palette.calmDim }

    private var narrow: Bool {
        #if os(macOS)
        return false
        #else
        return widthClass == .compact
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            bar
            Divider().overlay(Palette.hairline)
            // 窄屏上左右并排等于两边都只剩一条缝，那就让「问一下」整个顶上来，
            // 给一个明显的回头路。Mac 上永远并排 —— 并排才看得见题。
            if asking, narrow {
                tutor
            } else {
                card
                    .padding(.trailing, asking ? TutorPanel.width : 0)
                    .overlay(alignment: .trailing) {
                        if asking {
                            HStack(spacing: 0) {
                                Divider().overlay(Palette.hairline)
                                tutor
                            }
                            .frame(width: TutorPanel.width)
                            .transition(.move(edge: .trailing))
                        }
                    }
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Label("全部", systemImage: "chevron.left").font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(dim)
            .keyboardShortcut(.cancelAction)

            Text("第 \(index + 1) 道　·　共 \(past.count) 道")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(dim)
            Spacer()
            // 上一道 / 下一道。刷一轮答四十次，每看一道都退回列表再点一次太慢。
            //
            // 快捷键带 ⌘：**光秃秃的方向键得留给滚动**，
            // 一道题带解析带要点，滚不动比翻不动难受得多。
            Button { step(-1) } label: { Image(systemName: "chevron.up").font(.caption) }
                .buttonStyle(.plain).foregroundStyle(dim)
                .disabled(index == 0)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("上一道（⌘↑）")
            Button { step(1) } label: { Image(systemName: "chevron.down").font(.caption) }
                .buttonStyle(.plain).foregroundStyle(dim)
                .disabled(index >= past.count - 1)
                .keyboardShortcut(.downArrow, modifiers: .command)
                .help("下一道（⌘↓）")
        }
        .padding(14)
    }

    private func step(_ delta: Int) {
        let next = index + delta
        guard past.indices.contains(next) else { return }
        index = next
        asking = false      // 换了一道题，上一道的对话对它毫无意义
    }

    /// 「问一下」。跟做题时是同一栏、同一份上下文 ——
    /// 它知道这道题、选项、正确答案、**你当时按的那个**。
    private var tutor: some View {
        TutorPanel(tutor: tutors.tutor(for: entry.id) {
                       AITutor(provider: ai.provider, prompt: ai.tutorPrompt,
                               context: AITutor.context(for: entry.question,
                                                        chose: entry.log.answer,
                                                        wasCorrect: entry.log.outcome.isRight,
                                                        mistake: library.mistakes[entry.log.id],
                                                        uses: library.usedAtoms(of: entry.question.item)))
                   },
                   title: entry.atom.title,
                   close: { withAnimation(.snappy(duration: 0.2)) { asking = false } })
            // 换一道题就重开一栏，别把上一道的对话带过来
            .id(entry.id)
    }

    // MARK: 那一屏

    private var card: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    if !entry.atom.chapter.isEmpty {
                        Text(entry.atom.chapter)
                        Text("·")
                    }
                    Text(RichText.line(entry.atom.title))
                    Text("·")
                    Text(entry.kind.label).foregroundStyle(tint)
                    if entry.question.item.origin == .manual {
                        Text("课本原题").foregroundStyle(Palette.gold)
                    }
                    Spacer()
                    VerdictBadge(entry: entry)
                    FlagButton(item: entry.question.item, open: $flagging).id(entry.question.item.id)
                }
                .font(.caption)
                .foregroundStyle(Palette.textFaint)

                // 题面 + 选项 + 解析这三块跟**待审**那一屏是同一份
                // （`QuestionFace` / `ExplanationBlock`）。用户要的就是
                // 「审题的页面和刷题页面一样」—— 共用一份，才保证以后不会各长各的。
                QuestionFace(payload: entry.question.item.payload, mode: mode,
                             chose: entry.log.answer, scratch: entry.log.scratch,
                             figure: entry.question.item.figure)
                ExplanationBlock(atom: entry.atom, note: entry.question.item.note,
                                 mode: mode, hits: entry.log.pointHits)
                UsesRow(atoms: library.usedAtoms(of: entry.question.item), tint: tint)
                // 错因能补记、改记。**这不算「能改进度的控件」**：错因不碰任何进度（见 `Mistake`），
                // 回顾「只读」那条规矩守的是进度。做题时没顾上记的，翻回来正好补上。
                if MistakeBook.counts(entry.log, noted: false) {
                    MistakePicker(initial: library.mistakes[entry.log.id]
                                    ?? Mistake(logID: entry.log.id, atomID: entry.log.atomID, itemID: entry.log.itemID),
                                  tint: tint) { library.record($0) }
                        .id(entry.log.id)
                }

                HStack {
                    Spacer()
                    if ai.provider.isUsable {
                        // 答完才能问 —— 在这儿天然成立，翻得到的都是答过的。
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { asking.toggle() }
                        } label: {
                            Label(asking ? "收起" : "问一下",
                                  systemImage: "bubble.left.and.text.bubble.right")
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
    }

}

// MARK: - 小件

/// 刷看的是「你按的哪一档」，练看的是「对了没有」—— 两条模式的反馈本来就不是一回事。
private struct VerdictBadge: View {
    let entry: Answered

    var body: some View {
        let (text, color) = look
        return Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }

    private var look: (String, Color) {
        if let grade = entry.log.grade {
            switch grade {
            case .known: return (grade.label, Palette.good)
            case .fuzzy: return (grade.label, Palette.gold)
            case .unknown: return (grade.label, Palette.bad)
            }
        }
        switch entry.log.outcome {
        case .right: return ("对了", Palette.good)
        case .half: return ("半对", Palette.gold)
        case .wrong: return ("没对", Palette.bad)
        case .skipped: return ("跳过", Palette.textFaint)
        }
    }
}

private struct ReviewBar: View {
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Palette.text)
                Text(subtitle).font(.caption2).foregroundStyle(Palette.textFaint)
            }
            Spacer()
            Button { dismiss() } label: { Image(systemName: "xmark").font(.caption) }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.textDim)
                .keyboardShortcut(.cancelAction)
        }
        .padding(14)
    }
}
