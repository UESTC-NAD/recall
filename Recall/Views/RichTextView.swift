import SwiftUI

/// 把一段 Markdown（带公式）画出来。
///
/// 拆块的活在 `RichText` 里（那边不 import SwiftUI，所以测得了），
/// 这里只管每一块长什么样。
///
/// **行内的粗斜体不自己解析**：`AttributedString(markdown:)` 是系统自带的，
/// 边界情况比我写得全。但它只认行内那几样，所以标题、列表、表格得先拆走 ——
/// 两边各干各擅长的。
struct RichTextView: View {
    let source: String
    var size: CGFloat = 13
    var color: Color = Palette.textDim
    /// 走 MathJax 那条时用的颜色。CSS 认不了 SwiftUI 的 Color。
    var webColor: String = Palette.textDimHex

    var body: some View {
        // 有换不动的公式（分式、lim 的下标、积分上下限）就整段交给 MathJax：
        // **版式和公式一起交出去**，Markdown 变成真的 HTML 标签。
        // 一段纯中文的答疑永远不走这条 —— 为几句话开个浏览器是浪费。
        // 带图的也走这条：图只能在网页里画（`Resources/figures.js`）。
        if MathText.needsRealLayout(source) || RichText.hasFigure(source) {
            MathView(text: RichText.html(source), size: size, color: webColor, isHTML: true)
        } else {
            blocks
        }
    }

    private var blocks: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(RichText.blocks(source).enumerated()), id: \.offset) { pair in
                block(pair.element)
            }
        }
        .foregroundStyle(color)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func block(_ block: RichText.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            inline(text)
                .font(.system(size: size + (level <= 2 ? 3 : 1), weight: .bold))
                .foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)

        case .paragraph(let text):
            inline(text)
                .font(.system(size: size))
                .fixedSize(horizontal: false, vertical: true)

        case .bullet(let depth, let text):
            // 圆点跟第一行文字的基线对齐；第二行开始要缩进到圆点右边，
            // 不然长条目会绕回圆点底下，看着不像一条。
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(depth == 0 ? "•" : "◦")
                    .font(.system(size: size))
                    .foregroundStyle(Palette.violet)
                inline(text)
                    .font(.system(size: size))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 14)

        case .numbered(let depth, let label, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(label)
                    .font(.system(size: size).monospacedDigit())
                    .foregroundStyle(Palette.violet)
                inline(text)
                    .font(.system(size: size))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 14)

        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                Capsule().fill(Palette.violet.opacity(0.5)).frame(width: 2)
                inline(text)
                    .font(.system(size: size))
                    .fixedSize(horizontal: false, vertical: true)
            }

        case .code(_, let text):
            // 代码不折行 —— 折了就看不出缩进和对齐，宁可横着滑。
            ScrollView(.horizontal, showsIndicators: false) {
                Text(text)
                    .font(.system(size: size - 1, design: .monospaced))
                    .foregroundStyle(Palette.cyan)
                    .textSelection(.enabled)
                    .padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))

        case .math(let text):
            // 独占一行的公式给它一点地方，别跟前后的话挤在一起
            Text(MathText.plain(text))
                .font(.system(size: size + 1, design: .serif))
                .foregroundStyle(Palette.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 4)

        case .table(let header, let rows):
            table(header, rows)

        case .divider:
            Divider().overlay(Palette.hairline)
        }
    }

    // MARK: - 表格

    private func table(_ header: [String], _ rows: [[String]]) -> some View {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        // 一栏才 320 宽，两列以上必然放不下。横着滑总比挤成一团强。
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 5) {
                GridRow {
                    ForEach(Array(0..<columns), id: \.self) { column in
                        inline(column < header.count ? header[column] : "")
                            .font(.system(size: size, weight: .semibold))
                            .foregroundStyle(Palette.text)
                    }
                }
                Divider().overlay(Palette.hairline).gridCellUnsizedAxes(.horizontal)
                ForEach(Array(rows.enumerated()), id: \.offset) { pair in
                    GridRow {
                        ForEach(Array(0..<columns), id: \.self) { column in
                            inline(column < pair.element.count ? pair.element[column] : "")
                                .font(.system(size: size))
                        }
                    }
                }
            }
            .padding(8)
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
    }

    // MARK: - 一行字

    /// 一行里普通字和公式交替，**公式换个字体**（衬线体）：
    /// 换字体不是为了好看，是为了一眼看出「这是个式子」，
    /// 免得 `n` 和正文里的字母混在一起。
    private func inline(_ raw: String) -> Text {
        RichText.spans(raw).reduce(Text("")) { accumulated, span in
            switch span {
            case .text(let text):
                return accumulated + Text(markdown(text))
            case .math(let text):
                return accumulated + Text(MathText.plain(text))
                    .font(.system(size: size + 1, design: .serif))
                    .foregroundColor(Palette.cyan)
            }
        }
    }

    /// 行内的 `**粗**`、`*斜*`、`` `代码` ``、链接交给系统。
    /// **`.inlineOnlyPreservingWhitespace`** 这个选项是必须的：
    /// 默认那档会把换行当段落边界重排，中文里那一下断行就没了。
    private func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(
            allowsExtendedAttributes: true,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)))
            ?? AttributedString(text)
    }
}
