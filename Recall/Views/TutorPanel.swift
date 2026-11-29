import SwiftUI

/// 问一下。刷和练共用这一栏。
///
/// **是并排的一栏，不是盖在上面的浮层。** 浮层会把题挡住 ——
/// 而你问它的每一句都是冲着那道题去的，看不见题就没法问下一句。
struct TutorPanel: View {
    let tutor: AITutor
    @State private var draft = ""

    /// 这一栏多宽。定在一处，题目那边要按它让位。
    static let width: CGFloat = 320

    let title: String
    /// 关掉这一栏。由外面那一屏管开关，所以不能用 dismiss。
    var close: () -> Void

    init(tutor: AITutor, title: String, close: @escaping () -> Void) {
        self.tutor = tutor
        self.title = title
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("问一下").font(.headline).foregroundStyle(Palette.text)
                    Text(title).font(.caption2).foregroundStyle(Palette.textFaint).lineLimit(1)
                }
                Spacer()
                Button {
                    close()
                } label: {
                    Image(systemName: "xmark").font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.textDim)
            }
            .padding(14)
            Divider().overlay(Palette.hairline)

            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if tutor.isEmpty {
                            Text("它已经知道这道题、选项、正确答案和你刚才选的是哪个 ——\n直接问就行，不用重复一遍题。")
                                .font(.caption)
                                .foregroundStyle(Palette.textFaint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(tutor.turns) { turn in
                            bubble(turn)
                        }
                        if tutor.asking {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("想着呢…").font(.caption).foregroundStyle(Palette.textDim)
                            }
                        }
                        if let error = tutor.errorMessage {
                            Text(error).font(.caption).foregroundStyle(Palette.bad)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Color.clear.frame(height: 1).id("底")
                    }
                    .padding(14)
                }
                .onChange(of: tutor.turns.count) {
                    withAnimation { scroll.scrollTo("底", anchor: .bottom) }
                }
            }

            if tutor.isEmpty {
                // 不用打字就能问出第一句 —— 做题的时候手是在键盘上的，
                // 让人现编一个问题，多数时候就直接跳过了。
                // 一栏宽度有限，四个开场白得能自己换行。
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
                    ForEach(AITutor.openers, id: \.self) { opener in
                        Button(opener) { tutor.ask(opener) }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(Palette.surface))
                            .foregroundStyle(Palette.violet)
                    }
                }
                .padding(.horizontal, 14)
            }

            HStack(spacing: 8) {
                TextField("接着问…", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onSubmit(send)
                Button("问") { send() }
                    .disabled(draft.trimmed.isEmpty || tutor.asking)
            }
            .padding(14)
        }
        .frame(maxHeight: .infinity)
        .background(Palette.inkSoft)
    }

    private func bubble(_ turn: AIClient.Turn) -> some View {
        HStack(spacing: 0) {
            if turn.role == .user { Spacer(minLength: 40) }
            Group {
                if turn.role == .user {
                    // 自己打的那半边**原样显示**：你敲的 `*` 就是个星号，
                    // 不该因为凑巧写成了 Markdown 就变成斜体。
                    Text(turn.text)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    // 模型那半边按 Markdown 和公式画。它爱写小标题、列表、对比表格、
                    // `$x^2$` 这种式子 —— 当成一坨普通字摊出来的话，它写得越用心看着越乱。
                    RichTextView(source: turn.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12)
                .fill(turn.role == .user ? Palette.surfaceStrong : Palette.surface))
            if turn.role == .assistant { Spacer(minLength: 16) }
        }
        .id(turn.id)
    }

    private func send() {
        let text = draft
        draft = ""
        tutor.ask(text)
    }
}

/// 「问一下」的对话**跟着题走，不跟着这一栏走**（用户 2026-10-19 要的）。
///
/// 手机上这一栏是盖上来的一层，想回去看一眼题就得先收起来；原来对话攥在这一栏自己手里，
/// 一收就没了，再打开从头问起。现在由那一屏攥着：同一道题收起再打开，接着原来的聊；
/// 换了一道题（`reset` 或者钥匙变了）才从头开始 —— 上一道的对话对下一道毫无意义。
@MainActor
final class TutorKeeper {
    private var key: AnyHashable?
    private var tutor: AITutor?

    func tutor(for key: AnyHashable, make: () -> AITutor) -> AITutor {
        if let tutor, self.key == key { return tutor }
        let fresh = make()
        self.key = key
        tutor = fresh
        return fresh
    }

    func reset() {
        key = nil
        tutor = nil
    }
}
