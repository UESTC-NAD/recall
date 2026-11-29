import SwiftUI

/// 提示词：**全都摆出来，一格不藏。**
///
/// 以前只给一个「额外要求」的空框，默认那几段藏在代码里 ——
/// 于是你根本不知道自己在往什么上面加要求，而这些字直接决定了抽出来的东西对不对。
/// 现在每一格里摆的就是**现在实际发出去的那段字**，改了就是你的，没改就是默认的。
struct PromptsView: View {
    @Environment(AIStore.self) private var ai
    @Environment(\.dismiss) private var dismiss

    private enum Tab: String, CaseIterable, Identifiable {
        case extract, tutor, grader
        var id: String { rawValue }

        var label: String {
            switch self {
            case .extract: return "抽资料"
            case .tutor:   return "问一下"
            case .grader:  return "判自述题"
            }
        }

        var slots: [PromptSlot] {
            switch self {
            case .extract: return [.extractSystem, .extractBody, .extractMarks, .extractSupplement, .extractNote, .extractReview]
            case .tutor:   return [.tutor]
            case .grader:  return [.grader]
            }
        }

        var blurb: String {
            switch self {
            case .extract:
                return "抽资料时发出去的话。一趟同时要两样：资料里印着的**题**，和讲解部分整理成的**知识点**。真正发出去的顺序是：身份和规矩 → 正文 → 标记的规矩（PDF 和照片才有）→ 你的额外要求 → 资料原文。打开了自查的话，每一页再发一趟，末尾接上「自查」和第一遍的结果。"
            case .tutor:
                return "做题答完之后按「问一下」时发出去的话。上下文（题面、选项、你选的那个）由程序自动带上，这儿只管口气。"
            case .grader:
                return "「合上书复述」时按「让模型判」发出去的话。它只负责逐条勾要点，**过没过还是本地按命中比例算**，规则一个字没改。"
            }
        }
    }

    @State private var tab: Tab = .extract
    /// 按了「恢复默认」之后逼 `TextEditor` 重新取一次值。
    @State private var refresh = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("提示词").font(.title2.bold()).foregroundStyle(Palette.text)
                Text("每一格摆的就是**现在实际发出去的那段字**。改过的标「你改过」，没改的标「默认」。")
                    .font(.caption).foregroundStyle(Palette.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()

            Text(tab.blurb)
                .font(.caption2).foregroundStyle(Palette.textFaint)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(tab.slots) { editor($0) }
                }
                .padding(.bottom, 8)
            }

            HStack {
                // 没改过的那几格会跟着以后的版本自动升级 —— 这句得说清楚，
                // 否则人会以为「手动抄一份默认的存下来」更保险，其实正相反。
                Text("标「默认」的那几格，以后软件更新时会自动跟着升级；\n你改过的那几格永远按你写的来。")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("好") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .windowSize(width: 660, height: 720)
        .background(Palette.inkSoft)
    }

    private func editor(_ slot: PromptSlot) -> some View {
        let custom = ai.isCustom(slot)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(slot.label).font(.headline).foregroundStyle(Palette.text)
                if custom {
                    Text("你改过")
                        .font(.caption2)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(Palette.gold.opacity(0.22)))
                        .foregroundStyle(Palette.gold)
                } else {
                    Text("默认").font(.caption2).foregroundStyle(Palette.textFaint)
                }
                Spacer()
                if custom {
                    Button("恢复默认") {
                        ai.reset(slot)
                        refresh += 1
                    }
                    .buttonStyle(.plain).font(.caption2).foregroundStyle(Palette.violet)
                }
            }

            Text(slot.hint)
                .font(.caption2).foregroundStyle(Palette.textDim)
                .fixedSize(horizontal: false, vertical: true)

            if slot.fragile {
                Text("⚠️ 这一段里写着 JSON 的格式。改坏了模型吐回来的东西解析器认不出，那一趟钱就白花了。")
                    .font(.caption2).foregroundStyle(Palette.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 等宽字：提示词里全是 JSON 和缩进，比例字体下对不齐就看不出结构。
            TextEditor(text: binding(slot))
                .font(.system(size: 11, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(height: height(slot))
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
                .id("\(slot.rawValue)-\(refresh)")
        }
    }

    private func height(_ slot: PromptSlot) -> CGFloat {
        switch slot {
        case .extractBody: return 300
        case .tutor:                         return 220
        case .grader:                        return 220
        default:                             return 90
        }
    }

    private func binding(_ slot: PromptSlot) -> Binding<String> {
        Binding(get: { ai.prompt(slot) }, set: { ai.set($0, for: slot) })
    }
}
