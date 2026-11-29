import Foundation

// MARK: - 计算题的答案规格

/// 计算题的标准答案。
///
/// **不调模型判算术** —— 慢、贵，而且同一个式子两次可能判出不同结果。
/// 数值题的判定是能写死的，就该写死。
struct NumericAnswer: Codable, Hashable {
    var value: Double
    /// 期望单位。留空表示不管单位。
    var unit: String = ""
    var tolerance: Tolerance = .relative(0.01)
    /// 另外接受这些写法：分数、百分数、中文数字、带单位的口语说法。
    /// 归一化之后按字符串比。
    var alternates: [String] = []
    /// 展示用的写法。留空就自动格式化。
    var literal: String = ""

    /// 有效数字没有单独做一个字段：它想表达的「答案精确到几位」，
    /// 用相对容差就能说清（三位有效数字 ≈ 相对容差 0.5%），
    /// 多一个字段只会让出题的人纠结该填哪个。
    enum Tolerance: Codable, Hashable {
        /// 相对误差，0.01 就是允许差 1%。
        case relative(Double)
        /// 绝对误差。
        case absolute(Double)
        /// 一分不差。整数答案（长度、个数、编号）用这个。
        case exact

        func accepts(_ input: Double, expected: Double) -> Bool {
            switch self {
            case .exact:
                return abs(input - expected) < 1e-9 * max(1, abs(expected))
            case .absolute(let delta):
                return abs(input - expected) <= delta + 1e-12
            case .relative(let ratio):
                let allowed = abs(expected) * ratio
                // 期望值是 0 时相对误差没意义，退化成一个很小的绝对误差。
                return abs(input - expected) <= max(allowed, 1e-9)
            }
        }

        var label: String {
            switch self {
            case .exact: return "精确"
            case .absolute(let d): return "±\(NumericAnswer.format(d))"
            case .relative(let r): return "±\(NumericAnswer.format(r * 100))%"
            }
        }
    }

    var display: String {
        if !literal.isEmpty { return unit.isEmpty ? literal : "\(literal) \(unit)" }
        let number = NumericAnswer.format(value)
        return unit.isEmpty ? number : "\(number) \(unit)"
    }

    // MARK: 判定

    /// 用户输入算不算对。
    func accepts(_ raw: String) -> Bool {
        let text = NumericParser.normalize(raw)
        guard !text.isEmpty else { return false }

        // 先看等价写法。分数、百分数、「一半」这类，直接字符串比。
        for alternate in alternates where NumericParser.normalize(alternate) == text {
            return true
        }
        if !literal.isEmpty, NumericParser.normalize(literal) == text { return true }

        guard let parsed = NumericParser.parse(text, expectedUnit: unit) else { return false }

        // 单位对不上就是错的 —— 毫秒和秒差一千倍，这种错必须抓出来。
        if !unit.isEmpty {
            guard let scaled = Units.convert(parsed.value, from: parsed.unit, to: unit) else { return false }
            return tolerance.accepts(scaled, expected: value)
        }
        return tolerance.accepts(parsed.value, expected: value)
    }

    /// 判错时给一句具体的提示，比干巴巴一个「错」有用得多。
    func hint(for raw: String) -> String? {
        let text = NumericParser.normalize(raw)
        guard let parsed = NumericParser.parse(text, expectedUnit: unit) else { return nil }
        if !unit.isEmpty, !parsed.unit.isEmpty,
           Units.convert(parsed.value, from: parsed.unit, to: unit) == nil {
            return "单位对不上：你写的是 \(parsed.unit)，要的是 \(unit)"
        }
        if !unit.isEmpty, let scaled = Units.convert(parsed.value, from: parsed.unit, to: unit),
           !tolerance.accepts(scaled, expected: value) {
            let ratio = value == 0 ? 0 : scaled / value
            if ratio > 0 {
                for (factor, text) in [(1000.0, "1000"), (1024.0, "1024"), (8.0, "8"), (60.0, "60")] {
                    if abs(ratio - factor) < factor * 0.02 { return "差了 \(text) 倍，检查一下单位换算" }
                    if abs(ratio - 1 / factor) < 0.02 / factor { return "小了 \(text) 倍，检查一下单位换算" }
                }
            }
        }
        return nil
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(format: "%.0f", value)
        }
        if abs(value) >= 1e6 || (abs(value) < 1e-4 && value != 0) {
            return String(format: "%g", value)
        }
        return String(format: "%g", value)
    }
}

// MARK: - 把用户敲的东西解析成数

enum NumericParser {

    struct Parsed {
        var value: Double
        var unit: String
    }

    /// 归一化：全角转半角、去空白、统一各种减号和乘号。
    static func normalize(_ text: String) -> String {
        var s = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        s = s.replacingOccurrences(of: "−", with: "-")   // U+2212
        s = s.replacingOccurrences(of: "–", with: "-")
        s = s.replacingOccurrences(of: "×", with: "*")
        s = s.replacingOccurrences(of: "·", with: "*")
        s = s.replacingOccurrences(of: "^", with: "^")
        for (sup, plain) in superscripts { s = s.replacingOccurrences(of: sup, with: plain) }
        s = s.components(separatedBy: .whitespacesAndNewlines).joined()
        return s
    }

    private static let superscripts: [(String, String)] = [
        ("⁰", "^0"), ("¹", "^1"), ("²", "^2"), ("³", "^3"), ("⁴", "^4"),
        ("⁵", "^5"), ("⁶", "^6"), ("⁷", "^7"), ("⁸", "^8"), ("⁹", "^9"),
        ("⁻", "^-"),
    ]

    /// 支持：`1234`、`1,234`、`3.5e2`、`3.5*10^2`、`2^10`、`1/2`、`50%`、`5ms`。
    ///
    /// - Parameter expectedUnit: 期望单位。只用来消歧 `%`：
    ///   答案单位本来就是百分号时，`50%` 就是 50；否则 `50%` 是 0.5。
    static func parse(_ normalized: String, expectedUnit: String = "") -> Parsed? {
        var text = normalized
        guard !text.isEmpty else { return nil }
        text = text.replacingOccurrences(of: ",", with: "")

        // 先把尾巴上的单位切下来。
        var unit = ""
        while let last = text.last, !isNumericTail(last) {
            unit.insert(last, at: unit.startIndex)
            text.removeLast()
        }
        guard !text.isEmpty else { return nil }

        var percent = false
        if unit.hasPrefix("%") {
            percent = true
            unit.removeFirst()
        }

        guard var value = evaluate(text) else { return nil }
        if percent, NumericParser.normalize(expectedUnit) != "%" { value /= 100 }
        if percent, NumericParser.normalize(expectedUnit) == "%" { unit = "%" }
        return Parsed(value: value, unit: unit)
    }

    /// 从尾巴往前剥单位，剥到数字为止。
    /// 百分号算单位的一部分 —— 上面那段要靠它来区分「50%」是 0.5 还是 50。
    private static func isNumericTail(_ c: Character) -> Bool {
        c.isNumber || c == "."
    }

    /// 认得这几种写法：`a/b`、`a*10^b`、`aeb`、`a^b`、裸数字。
    private static func evaluate(_ text: String) -> Double? {
        if let slash = text.firstIndex(of: "/"), slash != text.startIndex {
            let top = String(text[text.startIndex..<slash])
            let bottom = String(text[text.index(after: slash)...])
            guard let a = evaluate(top), let b = evaluate(bottom), b != 0 else { return nil }
            return a / b
        }
        if let star = text.firstIndex(of: "*") {
            let left = String(text[text.startIndex..<star])
            let right = String(text[text.index(after: star)...])
            guard let a = evaluate(left), let b = evaluate(right) else { return nil }
            return a * b
        }
        if let caret = text.firstIndex(of: "^") {
            let base = String(text[text.startIndex..<caret])
            let exponent = String(text[text.index(after: caret)...])
            guard let a = Double(base), let b = Double(exponent) else { return nil }
            return pow(a, b)
        }
        return Double(text)
    }
}

// MARK: - 单位

/// 只做一件事：把用户写的单位换算到答案要求的单位。
///
/// 不追求通用的量纲系统 —— 这个 App 的计算题就那么几类
/// （时间、比特和字节、速率、频率、长度），一张表够用了。
/// `k` 一律按 1000 算；要 1024 的话，出题时把答案直接写成那个数。
enum Units {

    /// 前缀 → 倍数。注意 `K` 和 `k` 都收，网络材料里两种写法都有。
    private static let prefixes: [(String, Double)] = [
        ("T", 1e12), ("G", 1e9), ("M", 1e6), ("k", 1e3), ("K", 1e3),
        ("d", 1e-1), ("c", 1e-2), ("m", 1e-3), ("µ", 1e-6), ("μ", 1e-6), ("u", 1e-6),
        ("n", 1e-9), ("p", 1e-12),
    ]

    /// 同义写法 → 规范写法。
    private static let aliases: [String: String] = [
        "秒": "s", "毫秒": "ms", "微秒": "µs", "纳秒": "ns", "分钟": "min", "小时": "h",
        "位": "bit", "比特": "bit", "b": "bit", "bits": "bit",
        "字节": "B", "byte": "B", "bytes": "B", "个字节": "B",
        "赫兹": "Hz", "米": "m", "字符": "char", "轮": "round", "次": "", "个": "", "位数": "bit",
    ]

    /// 能识别的基本单位。
    private static let bases: Set<String> = ["s", "bit", "B", "Hz", "m", "bps", "min", "h", "%", "char", "round"]

    /// 跨基本单位的固定换算（值是「1 个 from 等于多少个 to」）。
    private static let crossings: [String: (base: String, factor: Double)] = [
        "B": (base: "bit", factor: 8),
        "min": (base: "s", factor: 60),
        "h": (base: "s", factor: 3600),
    ]

    /// 把 `value from` 换算成以 `to` 为单位的数值。换不了返回 nil。
    static func convert(_ value: Double, from: String, to: String) -> Double? {
        let target = canonical(to)
        // 用户没写单位：认为他答的就是要求的那个单位。判太严只会让人烦。
        if from.trimmingCharacters(in: .whitespaces).isEmpty { return value }
        guard let source = split(canonical(from)), let dest = split(target) else { return nil }

        var (sourceBase, sourceScale) = (source.base, source.scale)
        var (destBase, destScale) = (dest.base, dest.scale)

        if sourceBase != destBase {
            if let cross = crossings[sourceBase], cross.base == destBase {
                sourceScale *= cross.factor
                sourceBase = cross.base
            } else if let cross = crossings[destBase], cross.base == sourceBase {
                destScale *= cross.factor
                destBase = cross.base
            } else {
                return nil
            }
        }
        return value * sourceScale / destScale
    }

    private static func canonical(_ unit: String) -> String {
        let trimmed = unit.trimmingCharacters(in: .whitespaces)
        return aliases[trimmed] ?? trimmed
    }

    /// 拆成「前缀倍数 + 基本单位」。
    private static func split(_ unit: String) -> (base: String, scale: Double)? {
        if unit.isEmpty { return nil }
        if bases.contains(unit) { return (unit, 1) }
        for (prefix, scale) in prefixes where unit.hasPrefix(prefix) && unit.count > prefix.count {
            let rest = String(unit.dropFirst(prefix.count))
            let base = aliases[rest] ?? rest
            if bases.contains(base) { return (base, scale) }
        }
        return nil
    }
}
