import SwiftUI
#if os(iOS)
import UIKit
#endif

/// 能拖着选中一个词的文字（单词背面的释义、例句用）。
///
/// 他在手机上看释义时想选里面的词去查（用户 2026-10-21 说的）。SwiftUI 的 `Text` 加了 `.textSelection`
/// 在 iPhone 上也只能长按**整段**复制，选不了其中一个词，也没有「查询」。系统的文字框（`UITextView`）能：
/// 拖着选、弹出的菜单里有「查询」「翻译」，跟备忘录、Safari 里一样。Mac 上 `Text` 本来就能选、右键能查，不用换。
struct SelectableText: View {
    let text: String
    var size: CGFloat = 15
    var dim = false
    var centered = false

    var body: some View {
        #if os(iOS)
        SelectableTextView(text: text, size: size, dim: dim, centered: centered)
        #else
        Text(text)
            .font(.system(size: size))
            .foregroundStyle(dim ? Palette.textDim : Palette.text)
            .multilineTextAlignment(centered ? .center : .leading)
            .lineSpacing(4)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        #endif
    }
}

#if os(iOS)
private struct SelectableTextView: UIViewRepresentable {
    let text: String
    let size: CGFloat
    let dim: Bool
    let centered: Bool

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        // 不自己滚：高度由外面那层按内容给足，滚动交给整张卡片。
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        style.alignment = centered ? .center : .natural
        view.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size),
            .foregroundColor: UIColor.white.withAlphaComponent(dim ? 0.62 : 1),
            .paragraphStyle: style,
        ])
    }

    /// 宽度听外面的，高度按这个宽度下排出来要多高 —— 不写这个，文字框不知道该多高，要么一行要么撑满一屏。
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? UIScreen.main.bounds.width - 80
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(fitted.height))
    }
}
#endif
