import Foundation

/// 把 LaTeX 写的公式换成一行能直接看的普通字符。
///
/// **只换字，不排版。** 真做数学排版（分式上下叠、根号盖住整个式子）只有两条路：
/// 拖一个渲染引擎进来 —— 这个仓库没有包管理器；或者为了一行 x² 开一个 WebView 跑
/// MathJax —— 一栏聊天框里塞个浏览器，慢、闪、还选不中字。
///
/// 而这个 App 里模型写的公式，九成是上下标、希腊字母、乘除号和一层分式，
/// Unicode 里全都有现成的字，换完就能看，还能选中复制。
///
/// 换不动的（矩阵、三层分式、不认识的命令）**原样留着**：
/// 看见 `\frac{a}{b}` 至少还知道是个分式，猜错或者吞掉就什么都不剩了。
enum MathText {

    /// 入口。给一段 LaTeX，还一段普通字。
    ///
    /// - Parameter keepBraces: 花括号留不留。
    ///   包在 `$…$` 里的那是 LaTeX 的**分组符号**，得扔掉；
    ///   但**裸写在正文里的花括号是内容** —— `max{a,b,c}` 扔掉就成了 `maxa,b,c`，
    ///   把原题改坏了。教辅里集合、区间到处都是花括号，这条不能含糊。
    static func plain(_ latex: String, keepBraces: Bool = false) -> String {
        let converted = convert(Array(latex), keepBraces: keepBraces)
        // 只有「整段就是一个公式」时才修边（`$ x^2 $` 两头那点空格是写法，不是内容）。
        // 正文里那条路**一个空格都不许动** —— 「周期为 2π」的那个空格是句子的一部分。
        return keepBraces ? converted : converted.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - 主循环

    private static func convert(_ chars: [Character], keepBraces: Bool = false) -> String {
        var out = ""
        var i = 0
        while i < chars.count {
            switch chars[i] {
            case "\\":
                // 命令名后面那个空格只是分隔符（`\\to 0` = 「→0」），本该吃掉。
                // 但**只在作者自己没留空格时才吃**：`A \\cap B` 两边都留了空格，
                // 那是他要的排版，吃掉就成了「A ∩B」。照抄他的对称写法最稳。
                let tight = !(i == 0 || chars[i - 1] == " ")
                let step = command(chars, i, eatTrailingSpace: tight)
                out += step.text
                i = step.next
            case "^", "_":
                let up = chars[i] == "^"
                let arg = argument(chars, i + 1)
                out += script(arg.text, up: up)
                i = arg.next
            case "{", "}":
                // 走到这儿的花括号没被任何命令当成参数吃掉，所以它要么是分组
                // （`$…$` 里），要么就是内容本身（正文里的 `{a,b,c}`）。
                if keepBraces { out.append(chars[i]) }
                i += 1
            // 这两个只在公式里是 LaTeX 记号。正文那条路（`keepBraces`）上它们就是字本身：
            // C 语言的 `scanf("%f", &weight)`、路径 `~/Library`，摊成空白等于把题改了（2026-10-25 撞过，& 整个没了）。
            case "~" where !keepBraces:
                out += " "          // 不折行的空格，换成普通空格
                i += 1
            case "&" where !keepBraces:
                out += "  "         // 表格环境的对齐点，摊平成空白
                i += 1
            default:
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    /// 读一个「参数」：`{…}` 整组、`\命令` 一个、或者光秃秃一个字。
    /// 这正是 `x^2` 和 `x^{2n}` 能用同一套代码处理的原因。
    private static func argument(_ chars: [Character], _ from: Int) -> (text: String, next: Int) {
        var i = from
        while i < chars.count, chars[i] == " " { i += 1 }
        guard i < chars.count else { return ("", i) }
        if chars[i] == "{" {
            let g = group(chars, i)
            return (convert(g.body), g.next)
        }
        if chars[i] == "\\" {
            let c = command(chars, i)
            return (c.text, c.next)
        }
        return (String(chars[i]), i + 1)
    }

    /// 从 `{` 读到配对的 `}`，中间的花括号要数层数。
    /// `\{` 这种转义过的括号不算数 —— 不数的话 `\{a\}` 会把后面整段都吞进来。
    private static func group(_ chars: [Character], _ open: Int) -> (body: [Character], next: Int) {
        var depth = 0
        var i = open
        var body: [Character] = []
        while i < chars.count {
            let c = chars[i]
            if c == "\\", i + 1 < chars.count {
                if depth > 0 { body.append(c); body.append(chars[i + 1]) }
                i += 2
                continue
            }
            if c == "{" {
                depth += 1
                if depth > 1 { body.append(c) }
                i += 1
                continue
            }
            if c == "}" {
                depth -= 1
                if depth == 0 { return (body, i + 1) }
                body.append(c)
                i += 1
                continue
            }
            if depth > 0 { body.append(c) }
            i += 1
        }
        return (body, i)            // 没闭合就吃到底，总比丢掉强
    }

    // MARK: - 一条命令

    private static func command(_ chars: [Character], _ at: Int,
                                eatTrailingSpace: Bool = false) -> (text: String, next: Int) {
        var i = at + 1
        guard i < chars.count else { return ("", i) }

        // 反斜杠后面不是字母，那是转义出来的符号或者间距
        if !chars[i].isLetter {
            let c = chars[i]
            i += 1
            switch c {
            case "\\":                              return ("\n", i)   // 换行（矩阵、方程组）
            case "{", "}", "$", "%", "#", "&", "_": return (String(c), i)
            case ",", ";", ":", " ":                return (" ", i)    // 各种细空格
            case "!":                               return ("", i)     // 负空格，没法表达
            case "|":                               return ("‖", i)
            default:                                return (String(c), i)
            }
        }

        var name = ""
        while i < chars.count, chars[i].isLetter { name.append(chars[i]); i += 1 }

        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let a = argument(chars, i)
            let b = argument(chars, a.next)
            return (fraction(a.text, b.text), b.next)

        case "sqrt":
            var j = i
            while j < chars.count, chars[j] == " " { j += 1 }
            var index = ""                          // \sqrt[3]{x} 的那个 3
            if j < chars.count, chars[j] == "[" {
                var k = j + 1
                while k < chars.count, chars[k] != "]" { index.append(chars[k]); k += 1 }
                j = min(k + 1, chars.count)
            }
            let a = argument(chars, j)
            let sign = index == "3" ? "∛" : (index == "4" ? "∜" : "√")
            return (sign + wrap(a.text), a.next)

        // 字体命令：这一栏里所有字都是一个字体，换字体的指令直接摊掉，内容留下
        case "text", "textrm", "textbf", "textit", "textsf", "texttt",
             "mathrm", "mathbf", "mathit", "mathsf", "mathtt", "mathcal", "mathbb",
             "mathfrak", "mathscr", "boldsymbol", "operatorname", "mbox", "underline", "emph":
            let a = argument(chars, i)
            return (a.text, a.next)

        // 括号大小、显示模式：跟一行普通字没关系。`\left.` 那个占位的点要顺手吃掉，
        // 否则会凭空多出一个句号。
        case "left", "right", "big", "Big", "bigg", "Bigg",
             "bigl", "bigr", "Bigl", "Bigr", "biggl", "biggr",
             "displaystyle", "textstyle", "limits", "nolimits":
            var j = i
            while j < chars.count, chars[j] == " " { j += 1 }
            if name == "left" || name == "right", j < chars.count, chars[j] == "." { j += 1 }
            return ("", j)

        // 带字的长箭头：`\\xrightarrow{拼接}` 画出来是一支箭，字骑在箭上。
        // 一行普通字里没法把字放到箭上面，就摆到箭中间 —— 「—拼接→」，读法一样。
        case "xrightarrow", "xto", "xmapsto":
            let a = labelled(chars, i)
            return (a.text.isEmpty ? "→" : "—\(a.text)→", a.next)
        case "xleftarrow":
            let a = labelled(chars, i)
            return (a.text.isEmpty ? "←" : "←\(a.text)—", a.next)
        case "xRightarrow", "xLongrightarrow":
            let a = labelled(chars, i)
            return (a.text.isEmpty ? "⇒" : "—\(a.text)⇒", a.next)
        case "xLeftarrow":
            let a = labelled(chars, i)
            return (a.text.isEmpty ? "⇐" : "⇐\(a.text)—", a.next)
        case "xleftrightarrow", "xLeftrightarrow":
            let a = labelled(chars, i)
            return (a.text.isEmpty ? "↔" : "←\(a.text)→", a.next)

        // 上下叠字：`\\overset{def}{=}` 是「=」上面骑个 def。摊平成「=(def)」，
        // 不好看，但意思一个字没少。
        case "overset", "stackrel", "underset":
            let label = argument(chars, i)
            let base = argument(chars, label.next)
            let text = label.text.isEmpty ? base.text : "\(base.text)(\(label.text))"
            return (text, base.next)

        case "binom", "dbinom", "tbinom":
            let n = argument(chars, i)
            let k = argument(chars, n.next)
            return ("C(\(n.text),\(k.text))", k.next)

        case "pmod":
            let a = argument(chars, i)
            return (" (mod \(a.text))", a.next)

        // 装饰性的框和括号：内容留下，装饰扔掉
        case "underbrace", "overbrace", "cancel", "boxed", "bcancel", "sout":
            let a = argument(chars, i)
            return (a.text, a.next)

        case "phantom", "hphantom", "vphantom":
            let a = argument(chars, i)
            return (String(repeating: " ", count: a.text.count), a.next)

        case "hspace", "vspace", "mspace", "kern":
            let a = argument(chars, i)
            _ = a.text
            return (" ", a.next)

        case "space": return (" ", i)

        // 老式的字体开关，后面不跟花括号，直接扔掉
        case "rm", "bf", "it", "sf", "tt", "cal", "frak",
             "scriptstyle", "scriptscriptstyle", "normalsize",
             "tiny", "small", "footnotesize", "large", "Large", "LARGE", "huge", "Huge":
            return ("", i)

        // `\\not=` 是「=」上划一道。常见的几个有现成的字，其余的用组合斜杠。
        case "not":
            let a = argument(chars, i)
            switch a.text {
            case "=":  return ("≠", a.next)
            case "∈":  return ("∉", a.next)
            case "⊂":  return ("⊄", a.next)
            case "⊆":  return ("⊈", a.next)
            case "≤":  return ("≰", a.next)
            case "≥":  return ("≱", a.next)
            default:   return (a.text + "\u{0338}", a.next)
            }

        case "quad":  return ("  ", i)
        case "qquad": return ("    ", i)

        case "overline", "bar":     return accent(chars, i, "\u{0305}")
        case "hat", "widehat":      return accent(chars, i, "\u{0302}")
        case "vec":                 return accent(chars, i, "\u{20D7}")
        case "dot":                 return accent(chars, i, "\u{0307}")
        case "tilde", "widetilde":  return accent(chars, i, "\u{0303}")

        // 矩阵、方程组这类多行环境摊平成一行：排不出来，但每一项都还在，
        // 比整段丢掉强得多。`\\` 在上面已经变成换行了。
        case "begin", "end":
            var j = i
            while j < chars.count, chars[j] == " " { j += 1 }
            if j < chars.count, chars[j] == "{" { j = group(chars, j).next }
            return ("", j)

        default:
            if let symbol = symbols[name] {
                var j = i
                if eatTrailingSpace {
                    while j < chars.count, chars[j] == " " { j += 1 }
                }
                return (symbol, j)
            }
            // 函数名反过来要留一个空格：`\\log x` 读作「log x」，粘成「logx」更难认。
            if words.contains(name) { return (name, i) }
            // 不认识就原样留着，**连后面那组花括号一起**：
            // 看见 `\\foo{x}` 还知道是缺了个命令，剩个 `\\foox` 就成乱码了。
            var j = i
            while j < chars.count, chars[j] == " " { j += 1 }
            if j < chars.count, chars[j] == "{" {
                let g = group(chars, j)
                return ("\\" + name + "{" + convert(g.body) + "}", g.next)
            }
            return ("\\" + name, i)
        }
    }

    /// 长箭头可以写成 `\\xrightarrow[底下的字]{上面的字}`。
    /// 方括号那个位置**跳过不读**：一行字里只摆得下一个标签，塞两个反而看不清。
    private static func labelled(_ chars: [Character], _ from: Int) -> (text: String, next: Int) {
        var i = from
        while i < chars.count, chars[i] == " " { i += 1 }
        if i < chars.count, chars[i] == "[" {
            while i < chars.count, chars[i] != "]" { i += 1 }
            i = min(i + 1, chars.count)
        }
        guard i < chars.count, chars[i] == "{" else { return ("", i) }
        return argument(chars, i)
    }

    /// 上下加一横、一个帽子、一个箭头。
    /// 组合字符得**跟在每一个字后面**，只加在末尾的话只有最后一个字被盖住。
    private static func accent(_ chars: [Character], _ from: Int, _ mark: String) -> (text: String, next: Int) {
        let a = argument(chars, from)
        var out = ""
        for c in a.text { out.append(c); out += mark }
        return (out, a.next)
    }

    // MARK: - 分式和上下标

    private static func fraction(_ a: String, _ b: String) -> String {
        if let nice = vulgar["\(a)/\(b)"] { return nice }
        return wrap(a) + "/" + wrap(b)
    }

    /// 一眼看不出边界的才加括号：`(a+b)/c` 得加，`x/2` 加了反而难看。
    private static func wrap(_ s: String) -> String {
        s.contains(where: { " +-±×÷/=<>,".contains($0) }) ? "(" + s + ")" : s
    }

    /// 二分之一这种有专门的字，比 `1/2` 好看。
    private static let vulgar: [String: String] = [
        "1/2": "½", "1/3": "⅓", "2/3": "⅔", "1/4": "¼", "3/4": "¾",
        "1/5": "⅕", "2/5": "⅖", "3/5": "⅗", "4/5": "⅘",
        "1/6": "⅙", "5/6": "⅚", "1/8": "⅛", "3/8": "⅜", "5/8": "⅝", "7/8": "⅞",
    ]

    /// **有一个字换不成小字，整段就都不换。** 半大半小（`x²ᐩq`）比原样还难认，
    /// 退回 `^(2+q)` 这种写法虽然土，但一眼看得懂。
    private static func script(_ raw: String, up: Bool) -> String {
        // 上下标里的空格一律不算数。`_{x \\to 0}` 和 `_{x\\to 0}` 是同一个东西 ——
        // LaTeX 自己也忽略它们、另按符号类型排间距。留着就成了「_(x → 0)」，
        // 一个小小的下标里横着两个空格，比没转还难看。
        let arg = raw.replacingOccurrences(of: " ", with: "")
        guard !arg.isEmpty else { return "" }
        let table = up ? superscripts : subscripts
        var mapped = ""
        for c in arg {
            guard let small = table[c] else {
                return (up ? "^" : "_") + (arg.count == 1 ? arg : "(" + arg + ")")
            }
            mapped.append(small)
        }
        return mapped
    }

    // 上标没有 q，下标只有一小半字母 —— 缺的那些自动走上面的退路。
    private static let superscripts: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
        "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
        "+": "⁺", "-": "⁻", "−": "⁻", "=": "⁼", "(": "⁽", ")": "⁾",
        "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ", "e": "ᵉ", "f": "ᶠ", "g": "ᵍ",
        "h": "ʰ", "i": "ⁱ", "j": "ʲ", "k": "ᵏ", "l": "ˡ", "m": "ᵐ", "n": "ⁿ",
        "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ", "t": "ᵗ", "u": "ᵘ", "v": "ᵛ",
        "w": "ʷ", "x": "ˣ", "y": "ʸ", "z": "ᶻ",
    ]

    private static let subscripts: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
        "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
        "+": "₊", "-": "₋", "−": "₋", "=": "₌", "(": "₍", ")": "₎",
        "a": "ₐ", "e": "ₑ", "h": "ₕ", "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "l": "ₗ",
        "m": "ₘ", "n": "ₙ", "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ",
        "u": "ᵤ", "v": "ᵥ", "x": "ₓ",
    ]

    // MARK: - 符号表

    private static let symbols: [String: String] = [
        // 希腊字母
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ", "epsilon": "ε",
        "varepsilon": "ε", "zeta": "ζ", "eta": "η", "theta": "θ", "vartheta": "ϑ",
        "iota": "ι", "kappa": "κ", "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "omicron": "ο", "pi": "π", "rho": "ρ", "sigma": "σ", "tau": "τ",
        "upsilon": "υ", "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ", "Xi": "Ξ",
        "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ", "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // 运算
        "times": "×", "div": "÷", "pm": "±", "mp": "∓", "cdot": "·", "ast": "∗",
        "star": "⋆", "circ": "∘", "bullet": "•", "oplus": "⊕", "ominus": "⊖",
        "otimes": "⊗", "odot": "⊙", "sqrtsign": "√",
        // 关系
        "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥", "neq": "≠", "ne": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅",
        "propto": "∝", "ll": "≪", "gg": "≫", "doteq": "≐",
        // 逻辑
        "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨", "lnot": "¬", "neg": "¬",
        "veebar": "⊻", "oplusbar": "⊕", "models": "⊨", "vdash": "⊢",
        "forall": "∀", "exists": "∃", "nexists": "∄", "therefore": "∴", "because": "∵",
        // 集合
        "in": "∈", "notin": "∉", "ni": "∋", "subset": "⊂", "subseteq": "⊆",
        "supset": "⊃", "supseteq": "⊇", "cup": "∪", "cap": "∩", "setminus": "∖",
        "emptyset": "∅", "varnothing": "∅", "complement": "∁",
        "mathbbZ": "ℤ", "mathbbR": "ℝ", "mathbbN": "ℕ", "mathbbQ": "ℚ",
        // 箭头
        "to": "→", "rightarrow": "→", "longrightarrow": "⟶", "gets": "←",
        "leftarrow": "←", "longleftarrow": "⟵", "leftrightarrow": "↔",
        "mapsto": "↦", "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔",
        "implies": "⇒", "iff": "⇔", "uparrow": "↑", "downarrow": "↓",
        // 大符号
        "sum": "∑", "prod": "∏", "coprod": "∐", "int": "∫", "iint": "∬",
        "iiint": "∭", "oint": "∮", "bigcup": "⋃", "bigcap": "⋂", "bigoplus": "⨁",
        // 零碎
        "infty": "∞", "partial": "∂", "nabla": "∇", "angle": "∠", "perp": "⊥",
        "parallel": "∥", "triangle": "△", "square": "□", "Box": "□",
        "degree": "°", "prime": "′", "aleph": "ℵ", "hbar": "ℏ", "ell": "ℓ",
        "Re": "ℜ", "Im": "ℑ", "surd": "√", "checkmark": "✓", "dagger": "†",
        "ldots": "…", "dots": "…", "cdots": "⋯", "vdots": "⋮", "ddots": "⋱",
        "lceil": "⌈", "rceil": "⌉", "lfloor": "⌊", "rfloor": "⌋",
        "langle": "⟨", "rangle": "⟩", "bmod": "mod",
        "mid": "∣", "nmid": "∤", "colon": ":", "lvert": "|", "rvert": "|",
        "lVert": "‖", "rVert": "‖", "Vert": "‖", "vert": "|",
        // 更多箭头和关系 —— 模型讲「A 导致 B」「A 等价于 B」时随手就写出来了
        "longmapsto": "⟼", "hookrightarrow": "↪", "twoheadrightarrow": "↠",
        "rightleftharpoons": "⇌", "rightsquigarrow": "⇝", "leadsto": "⇝",
        "nearrow": "↗", "searrow": "↘", "swarrow": "↙", "nwarrow": "↖",
        "updownarrow": "↕", "Updownarrow": "⇕", "Uparrow": "⇑", "Downarrow": "⇓",
        "triangleq": "≜", "coloneqq": "≔", "eqqcolon": "≕", "asymp": "≍",
        "prec": "≺", "succ": "≻", "preceq": "⪯", "succeq": "⪰",
        "subsetneq": "⊊", "supsetneq": "⊋", "nsubseteq": "⊈",
        "nleq": "≰", "ngeq": "≱", "nless": "≮", "ngtr": "≯",
        "lesssim": "≲", "gtrsim": "≳", "gtrless": "≷",
        "sqsubseteq": "⊑", "sqsupseteq": "⊒", "uplus": "⊎", "amalg": "⨿",
        "bigwedge": "⋀", "bigvee": "⋁", "bigotimes": "⨂", "bigsqcup": "⨆",
        "top": "⊤", "bot": "⊥", "bigcirc": "◯", "diamond": "⋄", "wp": "℘",
    ]

    /// 这些是「函数名」不是符号，原样当普通词显示。
    private static let words: Set<String> = [
        "log", "ln", "lg", "exp", "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "max", "min", "sup", "inf", "lim", "limsup", "liminf",
        "gcd", "lcm", "det", "dim", "ker", "deg", "arg", "mod", "Pr", "XOR",
    ]
}

// MARK: - 什么时候该请真排版出场

extension MathText {

    /// 这段字换字够不够看，还是得开浏览器真排版。
    ///
    /// **判断标准是「换完之后还剩什么」**，不是「有没有 LaTeX」：
    /// `x^2` 换成 `x²` 就完事了，为它开个浏览器纯属浪费；
    /// 但分式、积分、`lim` 的下标换不动 —— 换完还留着 `(a+b)/c`、`_(x→0)`
    /// 这种痕迹，那就该请真排版出场了。
    ///
    /// 结果是：网络安全那种课一个浏览器都不会开，高数才开。
    static func needsRealLayout(_ raw: String) -> Bool {
        // 这几样换字**根本排不出来**：分式要上下叠、根号要盖住整个式子、
        // 求和积分的上下限要骑在符号上、矩阵要摆成方阵。
        let heavy = ["\\frac", "\\dfrac", "\\tfrac", "\\cfrac", "\\binom",
                     "\\int", "\\iint", "\\iiint", "\\oint",
                     "\\sum", "\\prod", "\\lim", "\\begin{",
                     "\\sqrt{", "\\overline", "\\underbrace", "\\overbrace"]
        if heavy.contains(where: { raw.contains($0) }) { return true }

        let converted = plain(raw, keepBraces: true)
        // 上下标退回了括号写法 = 塞不进小字 = 换字这条路已经尽力了
        if converted.contains("_(") || converted.contains("^(") { return true }
        // 还剩没认出来的命令
        if converted.range(of: "\\\\[a-zA-Z]{2,}", options: .regularExpression) != nil { return true }
        return false
    }

    /// 把裸写的公式包进 `$…$`，好交给 MathJax。
    ///
    /// **中文给了天然的边界。** 「设 lim_{x→0}f(x)=∞，则」里，公式那一段被汉字
    /// 和中文标点夹在中间，只要把「连着的数学字符、里面至少有一个 `_` `^` `\`」
    /// 的那一段挑出来包起来就行 —— 不用去猜哪里是公式的开头结尾，汉字替你划好了。
    ///
    /// 作者自己包好了（文里有 `$`）就一个字不动 —— 他知道自己在干什么。
    static func delimited(_ text: String) -> String {
        guard !text.contains("$"), !text.contains("\\(") else { return text }

        var out = ""
        var run = ""
        func flush() {
            guard !run.isEmpty else { return }
            // 只有真带公式记号的才包。`(A)a=-4` 这种不包 —— 包了 MathJax 会把
            // 普通字母排成斜体变量，看着像另一回事。
            let worth = run.contains("_") || run.contains("^") || run.contains("\\")
            if worth {
                // 两头的空白留在公式外面，不然 `$ x $` 会多出两块间距
                let core = run.trimmingCharacters(in: .whitespaces)
                let lead = String(run.prefix(while: { $0 == " " }))
                let tail = String(run.reversed().prefix(while: { $0 == " " }))
                out += lead + "$" + core + "$" + tail
            } else {
                out += run
            }
            run = ""
        }
        for character in text {
            if isMathish(character) {
                run.append(character)
            } else {
                flush()
                out.append(character)
            }
        }
        flush()
        return out
    }

    /// 这个字可能是公式的一部分。
    private static func isMathish(_ c: Character) -> Bool {
        if c == "\n" { return false }
        if c.isASCII { return true }
        return mathSymbols.contains(c)
    }

    private static let mathSymbols: Set<Character> = Set(
        "→←↔⇒⇐⇔↦∞±∓×÷·≤≥≠≈≡∼≅∝≪≫∈∉∋⊂⊆⊃⊇∪∩∅∖∀∃∄∴∵∑∏∫∬∮√∛∂∇∠⊥∥∧∨¬⊕⊗°′⋯…"
        + "αβγδεζηθικλμνξοπρστυφχψωΓΔΘΛΞΠΣΥΦΨΩ"
        + "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿⁱ₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎"
        + "½⅓⅔¼¾⅕⅖⅗⅘⅙⅚⅛⅜⅝⅞ℝℤℕℚℵℏℓ")
}
