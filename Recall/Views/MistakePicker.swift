import SwiftUI

/// 「这道为什么错？」那一行：六个错因可以多选，旁边能自己写一句（用户拍的板）。
///
/// 练里答错时摆在解析下面，回顾和错题集里也是这一份。**不选也能翻页** —— 不拦人，
/// 拦了的话人会为了翻页随手点一个，那样的错因比没有还糟。
///
/// 它只管收，存不存、存到哪儿由调用方定：练、回顾、错题集当场交给 `Library.record`；
/// 刷里答错时那条作答还没写（要等你按完档），先攒着，按档那一下再一起记。
struct MistakePicker: View {
    let initial: Mistake
    var tint: Color = Palette.violet
    var commit: (Mistake) -> Void

    @State private var picked: Set<MistakeReason> = []
    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("这道为什么错？（可以多选，也可以不选）")
                .font(.caption).foregroundStyle(Palette.textFaint)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(MistakeReason.allCases, id: \.self) { reason in
                    let on = picked.contains(reason)
                    Button {
                        if on { picked.remove(reason) } else { picked.insert(reason) }
                        send()
                    } label: {
                        Text(reason.label)
                            .font(.system(size: 13, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? tint : Palette.textDim)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 9).fill(tint.opacity(on ? 0.18 : 0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(on ? tint.opacity(0.6) : Palette.hairline))
                    }
                    .buttonStyle(.plain)
                }
            }
            TextField("自己写一句（可以不写，回车记下）", text: $note, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .lineLimit(1...4)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 9).fill(Palette.hairline.opacity(0.4)))
                .onSubmit(send)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            picked = Set(initial.picked)
            note = initial.note
        }
        // 写了一半就翻走了，也算数 —— 人不会记得先按回车。
        .onDisappear(perform: send)
    }

    private func send() {
        var mistake = initial
        mistake.reasons = MistakeReason.allCases.filter(picked.contains).map(\.rawValue)
        mistake.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        commit(mistake)
    }
}
