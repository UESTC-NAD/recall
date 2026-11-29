import SwiftUI

/// 「这题用到：」那一行 —— 书上的题用到了哪几条知识点，点一下翻开那一条。
///
/// 用户 2026-10-16 要的：书上的题原来挂在「判断函数的奇偶性」这种题型标签下，跟刷里背的定义互不相识，
/// 做错了不知道该回头看哪条。练里答完、回顾、错题集、待审都摆这一行（同一份，别各写各的）。
/// 只是指路，**不动任何进度**。一条都没标的不摆 —— 摆个空行等于说「这题什么都没用到」。
struct UsesRow: View {
    let atoms: [Atom]
    /// 待审里 Claude 写了、题库里却找不到的标题。收下时会被丢掉，所以要当面摆出来。
    var missing: [String] = []
    var tint: Color = Palette.calmAccent

    @State private var opened: Atom?

    var body: some View {
        if !atoms.isEmpty || !missing.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("这题用到").font(.caption).foregroundStyle(Palette.textFaint)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(atoms) { atom in
                        Button { opened = atom } label: {
                            FormulaText(text: atom.title, font: .system(size: 13, weight: .medium), size: 13,
                                        color: tint, webColor: Palette.textHex, interactive: false)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 9).fill(tint.opacity(0.10)))
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(tint.opacity(0.35)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("翻开这条知识点")
                    }
                }
                if !missing.isEmpty {
                    Text("题库里找不到：" + missing.map { "「\($0)」" }.joined(separator: "、") + "（收下时这几个会被丢掉）")
                        .font(.caption2).foregroundStyle(Palette.bad)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .sheet(item: $opened) { atom in
                AtomPeek(atomID: atom.id)
            }
        }
    }
}

/// 翻开一条知识点：就是题库里那一页详情，外面套个能关上的框。
private struct AtomPeek: View {
    @Environment(\.dismiss) private var dismiss
    let atomID: UUID

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("关上") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            .background(Palette.ink)
            AtomDetailView(atomID: atomID)
        }
        .windowSize(width: 760, height: 640)
    }
}
