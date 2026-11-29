import SwiftUI

/// 一段可能带公式的字。**自己挑走哪条路。**
///
/// - 换字够看的（`x²`、`α`、`≤`、`½`）→ 普通 `Text`，快、能选中、不占内存
/// - 换不动的（分式上下叠、根号盖住整个式子、`lim` 的下标）→ `MathView` 真排版
///
/// 挑的依据是 `MathText.needsRealLayout`：**看换完之后还剩什么**，
/// 不是「有没有 LaTeX」。实测用户那 90 道题里 50 道走快的、40 道走真排版 ——
/// 一屏顶多一两块浏览器，不会因为这个卡。
struct FormulaText: View {
    let text: String
    var font: Font = .system(size: 14)
    /// 网页那条路要知道像素大小 —— CSS 认不了 SwiftUI 的 `Font`。
    var size: CGFloat = 14
    var color: Color = Palette.text
    var webColor: String = Palette.textHex
    /// 摆在按钮里的时候关掉 —— 否则浏览器把点击吃了，选项按不动。
    var interactive: Bool = true

    var body: some View {
        if MathText.needsRealLayout(text) {
            MathView(text: MathText.delimited(text), size: size, color: webColor)
                .allowsHitTesting(interactive)
        } else {
            Text(RichText.line(text))
                .font(font)
                .foregroundStyle(color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
