import Foundation

/// 把模型吐出来的那一段话拆成一块一块。
///
/// **为什么要自己拆：** SwiftUI 的 `Text` 认识 Markdown，但只认行内的那几样
/// （粗体、斜体、行内代码、链接）。标题、列表、代码块、表格它一概当普通字，
/// 于是聊天框里会出现光秃秃的 `## 三、` 和 `- ` —— 模型写得越用心，看着越乱。
///
/// 这一层只管**拆**，不管画。拆出来的块交给 `RichTextView` 去画。
/// 拆和画分开是为了能测：这个文件不 import SwiftUI，所以 `./Tools/run-tests.sh` 编得动它。
enum RichText {

    /// 一块。行内的粗斜体不在这里管，交给 `AttributedString` 现成的解析器。
    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(depth: Int, text: String)
        case numbered(depth: Int, label: String, text: String)
        case quote(String)
        case code(language: String, text: String)
        /// 独占一行的公式，**原样的 LaTeX**。
        ///
        /// 解析器只负责把它挑出来，换不换字由渲染那边定 ——
        /// 走换字那条要 `MathText.plain`，走 MathJax 那条要的恰恰是原样。
        /// 当场换掉的话，原文就再也拿不回来了。
        case math(String)
        case table(header: [String], rows: [[String]])
        case divider
    }

    // MARK: - 拆块

    static func blocks(_ source: String) -> [Block] {
        let lines = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var out: [Block] = []
        var paragraph: [String] = []

        // 连着的普通行算一段。**用换行连，不用空格连** ——
        // Markdown 的规矩是软换行等于空格，但中文里一句话被拆成两行是作者有意断的，
        // 拼成一行反而丢了语气。
        func flush() {
            guard !paragraph.isEmpty else { return }
            out.append(.paragraph(paragraph.joined(separator: "\n")))
            paragraph = []
        }

        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)

            if line.isEmpty { flush(); i += 1; continue }

            // ``` 代码块：里面一个字都不许改，原样留到闭合那一行
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                let fence = String(line.prefix(3))
                let language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                i += 1
                while i < lines.count,
                      !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    body.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }        // 吃掉闭合那一行
                out.append(.code(language: language, text: body.joined(separator: "\n")))
                continue
            }

            // $$ … $$ 或 \[ … \]：独占一行的公式，可能横跨好几行
            if let opener = ["$$", "\\["].first(where: { line.hasPrefix($0) }) {
                flush()
                let closer = opener == "$$" ? "$$" : "\\]"
                var body = String(line.dropFirst(opener.count))
                if body.hasSuffix(closer) {
                    body = String(body.dropLast(closer.count))
                } else {
                    var more = [body]
                    i += 1
                    while i < lines.count {
                        let l = lines[i]
                        if let end = l.range(of: closer) {
                            more.append(String(l[..<end.lowerBound]))
                            break
                        }
                        more.append(l)
                        i += 1
                    }
                    body = more.joined(separator: " ")
                }
                i += 1
                let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { out.append(.math(text)) }
                continue
            }

            // 分割线。得放在列表前面判：`- ` 有空格，`---` 没有，撞不上。
            if line.count >= 3,
               line.allSatisfy({ $0 == "-" }) || line.allSatisfy({ $0 == "*" })
                || line.allSatisfy({ $0 == "_" }) || line.allSatisfy({ $0 == "—" }) {
                flush()
                out.append(.divider)
                i += 1
                continue
            }

            // # 标题
            if line.hasPrefix("#") {
                let hashes = line.prefix(while: { $0 == "#" }).count
                let rest = String(line.dropFirst(hashes))
                if hashes <= 6, rest.isEmpty || rest.hasPrefix(" ") {
                    flush()
                    out.append(.heading(level: hashes,
                                        text: rest.trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }

            // > 引用，连着的几行算一块
            if line.hasPrefix(">") {
                flush()
                var body: [String] = []
                while i < lines.count {
                    var l = lines[i].trimmingCharacters(in: .whitespaces)
                    guard l.hasPrefix(">") else { break }
                    l.removeFirst()
                    body.append(l.trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                out.append(.quote(body.joined(separator: "\n")))
                continue
            }

            // | 表格 |：**第二行必须是 |---|---| 才算**。
            // 不看第二行的话，一句带竖线的普通话会被当成表格。
            if line.hasPrefix("|"), i + 1 < lines.count, isRule(lines[i + 1]) {
                flush()
                let header = cells(line)
                i += 2
                var rows: [[String]] = []
                while i < lines.count,
                      lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[i]))
                    i += 1
                }
                out.append(.table(header: header, rows: rows))
                continue
            }

            let depth = min(indent(raw) / 2, 3)

            // - 无序列表
            if let marker = ["- ", "* ", "+ ", "• "].first(where: { line.hasPrefix($0) }) {
                flush()
                out.append(.bullet(depth: depth,
                                   text: String(line.dropFirst(marker.count))
                                       .trimmingCharacters(in: .whitespaces)))
                i += 1
                continue
            }

            // 1. 有序列表。`1、` 也认 —— 中文模型经常这么写。
            let digits = line.prefix(while: { $0.isNumber })
            if !digits.isEmpty, digits.count <= 3 {
                let rest = line.dropFirst(digits.count)
                if let mark = [". ", ") ", "、", "．", "）"].first(where: { rest.hasPrefix($0) }) {
                    flush()
                    out.append(.numbered(depth: depth, label: digits + ".",
                                         text: String(rest.dropFirst(mark.count))
                                             .trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }

            paragraph.append(line)
            i += 1
        }
        flush()
        return out
    }

    private static func indent(_ raw: String) -> Int {
        raw.prefix(while: { $0 == " " || $0 == "\t" })
            .reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    private static func isRule(_ line: String) -> Bool {
        let parts = cells(line)
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { cell in
            !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
                && cell.contains("-")
        }
    }

    private static func cells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("|") else { return [] }
        s.removeFirst()
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    // MARK: - 一行字（题面、选项、解析用这个）

    /// 把一行字里的公式换成能直接看的普通字符，别的一个字不动。
    ///
    /// 返回 `AttributedString` 而不是 SwiftUI 的 `Text`，是为了**调用方一行样式都不用改**：
    /// 题面原来多大字号、什么颜色，换完还是那样，公式跟着正文走。
    ///
    /// **故意不认 Markdown。** 聊天框里认是对的（那是模型写的），
    /// 题面和解析是教辅原文，里面的 `_` 和 `*` 多半是数学符号不是排版记号 ——
    /// 认了的话 `a_1 … b_2` 中间那一整段会被吞成斜体，原题就被改了。
    static func line(_ raw: String) -> AttributedString {
        var out = AttributedString()
        for span in spans(raw) {
            switch span {
            // 没包在 $…$ 里的公式也认：教辅里一大半是直接写 `lim_{x→0}`、`x^2` 的，
            // 非要人家包起来才转，等于大部分题白转。
            // **花括号留着**（`max{a,b,c}`），不认识的命令原样留着（`C:\Users` 不会被吃掉）。
            case .text(let text): out += AttributedString(MathText.plain(text, keepBraces: true))
            case .math(let text): out += AttributedString(MathText.plain(text))
            }
        }
        return out
    }

    // MARK: - 一行里的公式

    /// 一行普通字里夹着的公式。画的时候要换字体，所以得分开还回去。
    enum Span: Equatable {
        case text(String)
        /// **原样的 LaTeX**，没换字。理由同上：换掉就拿不回来了。
        case math(String)
    }

    /// 把 `$…$` 和 `\( … \)` 挑出来。
    ///
    /// **必须在 Markdown 解析之前做。** 公式里全是 `_` 和 `^`，
    /// 交给 Markdown 解析器的话 `a_1 … b_2` 中间那一段会被当成斜体，下划线还被吃掉。
    static func spans(_ line: String) -> [Span] {
        var out: [Span] = []
        var plain = ""
        let chars = Array(line)
        var i = 0

        func push() {
            if !plain.isEmpty { out.append(.text(plain)); plain = "" }
        }

        while i < chars.count {
            // \( … \)
            if chars[i] == "\\", i + 1 < chars.count, chars[i + 1] == "(" {
                if let close = find(chars, from: i + 2, closing: ")") {
                    push()
                    out.append(.math(String(chars[(i + 2)..<close])))
                    i = close + 2
                    continue
                }
            }
            // $$ … $$ 夹在一行中间（真正独占一行的在 blocks 里已经处理了）
            if chars[i] == "$", i + 1 < chars.count, chars[i + 1] == "$" {
                if let close = findDollars(chars, from: i + 2) {
                    push()
                    out.append(.math(String(chars[(i + 2)..<close])))
                    i = close + 2
                    continue
                }
            }
            // $ … $
            if chars[i] == "$", let close = dollar(chars, from: i + 1) {
                push()
                out.append(.math(String(chars[(i + 1)..<close])))
                i = close + 1
                continue
            }
            // 转义过的 \$ 是个真的美元号，别当公式的开头
            if chars[i] == "\\", i + 1 < chars.count, chars[i + 1] == "$" {
                plain.append("$")
                i += 2
                continue
            }
            plain.append(chars[i])
            i += 1
        }
        push()
        return out
    }

    /// 找 `\)` 这种「反斜杠 + 一个字」的收尾。
    private static func find(_ chars: [Character], from: Int, closing: Character) -> Int? {
        var i = from
        while i + 1 < chars.count {
            if chars[i] == "\\", chars[i + 1] == closing { return i }
            i += 1
        }
        return nil
    }

    private static func findDollars(_ chars: [Character], from: Int) -> Int? {
        var i = from
        while i + 1 < chars.count {
            if chars[i] == "$", chars[i + 1] == "$" { return i }
            i += 1
        }
        return nil
    }

    /// 单个 `$` 的收尾。
    ///
    /// 「$ 后面不许紧跟空格、$ 前面不许紧跟空格」这条老规矩是为了躲开钱：
    /// 「便宜的 $5 到 $20 都有」里那两个 `$` 配不上对，不会把中间那半句吞成公式。
    private static func dollar(_ chars: [Character], from: Int) -> Int? {
        guard from < chars.count, chars[from] != " " else { return nil }
        var i = from
        while i < chars.count {
            if chars[i] == "\n" { return nil }
            if chars[i] == "$" {
                guard i > from, chars[i - 1] != " ", chars[i - 1] != "\\" else { return nil }
                return i
            }
            i += 1
        }
        return nil
    }
}

// MARK: - 拼成 HTML，交给 MathJax

extension RichText {

    /// 把一整段回复拼成 HTML。
    ///
    /// 走这条路的时候，**Markdown 和公式是一起交给网页的** —— 标题、列表、表格
    /// 变成真的 HTML 标签，`$…$` 留给 MathJax。这比「SwiftUI 画版式 + 换字画公式」
    /// 那条路强在公式，弱在没法跟 App 的控件混排，所以只在真需要排版时才走。
    ///
    /// **公式段原样透出去，不许转义成实体**：`\frac` 里的反斜杠、`<` 都得原样到
    /// MathJax 手里。所以转义只发生在普通字那一半。
    /// 代码块的标签是不是一种图（「问一下」里的配图，用户 2026-10-17 要的）。
    ///
    /// 模型写什么标签不一定听话，常见的叫法都归到四种上：函数图像、流程图（含时序图、概率树）、
    /// 数轴、韦恩图。格式说明在 `PromptSlot.tutorFigures`，画法在 `Resources/figures.js`。
    static func figureKind(_ language: String) -> String? {
        switch language.trimmingCharacters(in: .whitespaces).lowercased() {
        case "plot", "graph", "function", "函数图", "函数图像", "图像": return "plot"
        case "mermaid", "flowchart", "流程图", "时序图", "概率树": return "mermaid"
        case "numberline", "number-line", "数轴", "区间": return "numberline"
        case "venn", "韦恩图", "文氏图": return "venn"
        default: return nil
        }
    }

    /// 这段回复里有没有图。有就得走网页那条路 —— 图只能在网页里画。
    static func hasFigure(_ source: String) -> Bool {
        guard source.contains("```") else { return false }
        return blocks(source).contains {
            if case .code(let language, _) = $0 { return figureKind(language) != nil }
            return false
        }
    }

    static func html(_ source: String) -> String {
        blocks(source).map(html(for:)).joined(separator: "\n")
    }

    private static func html(for block: Block) -> String {
        switch block {
        case .heading(let level, let text):
            // 聊天框里的标题不该比正文大太多，整体降两级
            let tag = "h\(min(level + 2, 6))"
            return "<\(tag)>\(inlineHTML(text))</\(tag)>"
        case .paragraph(let text):
            return "<p>\(inlineHTML(text).replacingOccurrences(of: "\n", with: "<br>"))</p>"
        case .bullet(let depth, let text):
            return "<div class=\"li\" style=\"margin-left:\(depth * 14)px\">"
                + "<span class=\"dot\">\(depth == 0 ? "•" : "◦")</span>\(inlineHTML(text))</div>"
        case .numbered(let depth, let label, let text):
            return "<div class=\"li\" style=\"margin-left:\(depth * 14)px\">"
                + "<span class=\"dot\">\(escape(label))</span>\(inlineHTML(text))</div>"
        case .quote(let text):
            return "<blockquote>\(inlineHTML(text).replacingOccurrences(of: "\n", with: "<br>"))</blockquote>"
        case .code(let language, let text):
            // 图：描述原样（转义后）放进去，网页那边 `Figures.renderAll` 照着画。
            // `tex2jax_ignore`：别让 MathJax 去碰描述里的 $ 和图里的字。
            if let kind = figureKind(language) {
                return "<div class=\"fig tex2jax_ignore\" data-kind=\"\(kind)\">\(escape(text))</div>"
            }
            return "<pre><code>\(escape(text))</code></pre>"
        case .math(let latex):
            // 独占一行的公式：交给 MathJax 的 display 模式，它会自己居中放大
            return "<div class=\"disp\">$$\(latex)$$</div>"
        case .table(let header, let rows):
            let head = header.map { "<th>\(inlineHTML($0))</th>" }.joined()
            let body = rows.map { row in
                "<tr>" + row.map { "<td>\(inlineHTML($0))</td>" }.joined() + "</tr>"
            }.joined()
            return "<div class=\"scroll\"><table><tr>\(head)</tr>\(body)</table></div>"
        case .divider:
            return "<hr>"
        }
    }

    /// 一行字：普通字转义 + 认行内 Markdown，公式原样留着。
    private static func inlineHTML(_ raw: String) -> String {
        spans(raw).map { span in
            switch span {
            case .text(let text): return inlineMarkdown(escape(text))
            // 公式**必须原样**：`\frac` 的反斜杠、下标的 `_` 都不能被 Markdown 碰，
            // 也不能被转义 —— MathJax 要的是原文。
            case .math(let latex): return "$\(latex)$"
            }
        }.joined()
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// 行内的 `**粗**`、`*斜*`、`` `代码` ``。
    ///
    /// 自己写而不是用系统那个解析器，是因为这条路的产物是 HTML 不是 `AttributedString`。
    /// 只认这三样够了 —— 再多的（链接、删除线）模型在答疑里基本不用。
    private static func inlineMarkdown(_ escaped: String) -> String {
        var text = escaped
        for (pattern, tag) in [("\\*\\*(.+?)\\*\\*", "strong"),
                               ("(?<![\\*\\w])\\*(?!\\*)(.+?)(?<!\\*)\\*(?!\\*)", "em"),
                               ("`([^`]+?)`", "code")] {
            text = text.replacingOccurrences(of: pattern, with: "<\(tag)>$1</\(tag)>",
                                             options: .regularExpression)
        }
        return text
    }
}
