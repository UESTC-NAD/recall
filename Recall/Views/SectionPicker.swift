import SwiftUI

/// 「放进哪一节…」：章节页里多选或右键一个知识点时弹的。
///
/// 跟 `ChapterPicker` 一个路子：**先列这一章已有的节点选，打字是后路** ——
/// 名字差一个字（「1.3 函数」和「1.3函数」）就凭空多出一节。
/// 「不分节」放最前面：分错了得有地方拿回来。
struct SectionPicker: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    let title: String
    let subject: String
    let chapter: String
    var done: (String) -> Void

    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(Palette.text)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    choice("不分节", value: "")
                    ForEach(library.sections(in: subject, chapter: chapter), id: \.self) { section in
                        choice(section, value: section)
                    }
                }
            }
            .frame(maxHeight: 320)
            Text("或者新起一节（照书上的节标题写，带上编号，比如「1.3 函数」）")
                .font(.caption).foregroundStyle(Palette.textFaint)
            TextField("新的节名", text: $typed)
                .textFieldStyle(.roundedBorder)
                .onSubmit(commitTyped)
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("放进这一节", action: commitTyped)
                    .disabled(typed.trimmingCharacters(in: .whitespaces).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20)
        .frame(minWidth: 380)
        .background(Palette.inkSoft)
    }

    private func choice(_ label: String, value: String) -> some View {
        Button {
            done(value)
            dismiss()
        } label: {
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(value.isEmpty ? Palette.textDim : Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.surface))
        }
        .buttonStyle(.plain)
    }

    private func commitTyped() {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        done(name)
        dismiss()
    }
}
