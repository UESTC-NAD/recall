import SwiftUI

/// 题目右上角那面小旗子：「这题出得不好」。刷、练、回顾三处共用。
///
/// 标的时候能选原因、写一句（可以不写），Claude 照着改。**标了先不出**（用户拍的板），
/// 标错了点开同一面旗子「取消标记」。不动任何进度：题有毛病不是知识点的错。
///
/// 跟错因不一样，这儿要按一下「标成出得不好」才算数，不是点了选项就存：
/// 标了这道题就不再出，那是个动作，得让人明明白白按下去。
struct FlagButton: View {
    @Environment(Library.self) private var library
    let item: Item
    @Binding var open: Bool

    @State private var picked: Set<ComplaintReason> = []
    @State private var note = ""

    private var stored: Item? { library.item(item.id, of: item.atomID) }
    private var flagged: Bool { stored?.stats.flagged == true }

    var body: some View {
        Button {
            open = true
        } label: {
            Image(systemName: flagged ? "flag.fill" : "flag")
                .font(.caption)
                .foregroundStyle(flagged ? Palette.bad : Palette.textFaint)
        }
        .buttonStyle(.plain)
        .help(flagged ? "已经标成「出得不好」了" : "这题出得不好")
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 10) {
                if flagged {
                    Text("已经标成「出得不好」了，这道题先不出。").font(.callout)
                    if let summary = stored?.complaint?.summary, !summary.isEmpty {
                        Text("你写的：\(summary)").font(.caption).foregroundStyle(Palette.textDim)
                    }
                    Text("在 Claude 聊天页说「改一下我标的题」，它改好放进待审，你收下就换上。")
                        .font(.caption).foregroundStyle(Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("取消标记（照旧出）") {
                            library.unflagItem(item)
                            open = false
                        }
                    }
                } else {
                    Text("这题哪儿不好？（可以多选，也可以不选）").font(.caption).foregroundStyle(Palette.textFaint)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(ComplaintReason.allCases, id: \.self) { reason in
                            let on = picked.contains(reason)
                            Button {
                                if on { picked.remove(reason) } else { picked.insert(reason) }
                            } label: {
                                Text(reason.label)
                                    .font(.system(size: 12, weight: on ? .semibold : .regular))
                                    .foregroundStyle(on ? Palette.bad : Palette.textDim)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.bad.opacity(on ? 0.16 : 0.04)))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Palette.bad.opacity(0.6) : Palette.hairline))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    TextField("具体说一句（可以不写）", text: $note, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .lineLimit(1...4)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.hairline.opacity(0.4)))
                    Text("标了之后这道题先不出，等 Claude 改好换上；你的记忆进度不动。")
                        .font(.caption2).foregroundStyle(Palette.textFaint)
                    HStack {
                        Button("算了") { open = false }
                        Spacer()
                        Button("标成出得不好") {
                            library.flagItem(item, complaint: Complaint(
                                reasons: ComplaintReason.allCases.filter(picked.contains).map(\.rawValue),
                                note: note.trimmingCharacters(in: .whitespacesAndNewlines)))
                            open = false
                        }
                        .keyboardShortcut(.return, modifiers: .command)
                    }
                }
            }
            .padding(16)
            .frame(width: 360)
        }
    }
}
