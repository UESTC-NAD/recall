import SwiftUI

/// 「出得不好的题」：标过、还没改好的那些。标错了在这儿取消；改题是 Claude 的事（连接器的 `fix_flagged`），
/// 改好的进待审，收下才换上 —— 这一屏只看、只撤，不改题。
struct FlaggedView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let pairs = library.flaggedItems()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("出得不好的题").font(.system(size: 18, weight: .bold)).foregroundStyle(Palette.text)
                Text("\(pairs.count) 道").font(.caption).foregroundStyle(Palette.textFaint)
                Spacer()
                Button("关上") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider().overlay(Palette.hairline)
            if pairs.isEmpty {
                Text("没有标过的题。做题时觉得哪道出得不好，点题目右上角的小旗子。")
                    .font(.callout).foregroundStyle(Palette.textFaint)
                    .padding(24)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        Text("这些题现在都不出。在 Claude 聊天页说「改一下我标的题」，它改好放进待审，你收下就换上。")
                            .font(.caption).foregroundStyle(Palette.textFaint)
                        ForEach(pairs, id: \.item.id) { pair in card(pair.atom, pair.item) }
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(Palette.ink.ignoresSafeArea())
        .windowSize(width: 880, height: 700)
    }

    private func card(_ atom: Atom, _ item: Item) -> some View {
        let mode: Mode = item.origin == .manual ? .study : .drill
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(mode == .study ? "练" : "刷").font(.caption2.bold())
                    .foregroundStyle(mode == .study ? Palette.cyan : Palette.violet)
                FormulaText(text: atom.title, font: .system(size: 14, weight: .semibold), size: 14,
                            color: Palette.text, webColor: Palette.textHex, interactive: false)
                Spacer()
                if let at = item.complaint?.at {
                    Text(at.formatted(.dateTime.month().day())).font(.caption).foregroundStyle(Palette.textFaint)
                }
            }
            if let summary = item.complaint?.summary, !summary.isEmpty {
                Text("你说的毛病：\(summary)").font(.caption.bold()).foregroundStyle(Palette.bad)
            } else {
                Text("没写原因").font(.caption).foregroundStyle(Palette.textFaint)
            }
            QuestionFace(payload: item.payload, mode: mode, promptSize: 15, figure: item.figure)
            let note = PromptText.stripAnswerLetter(item.readableNote)
            if !note.isEmpty { LabeledBlock("解析", note, color: Palette.textDim, mode: mode) }
            HStack {
                Spacer()
                Button("取消标记（照旧出）") { library.unflagItem(item) }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.textDim)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 12)
    }
}
