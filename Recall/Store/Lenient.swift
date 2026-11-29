import Foundation

/// 解不出来就当没有，而不是让整个数组跟着失败。
///
/// 不能直接在 unkeyed container 上 `try?` —— 解码失败时游标不一定往前走，
/// 会卡在坏数据上。套一层永远不抛错的壳子是稳妥的做法。
///
/// 凡是存「一整排东西」的文件都该用它：题库、待审队列。
/// 一条坏的丢掉，其余照收 —— 一条丢了可以再造，整个文件读不出来就完了。
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

// MARK: - 模型写岔了的数字和真假

/// 模型很爱把数字写成字符串（`"answerIndex": "1"`）、把选项写成字母（`"B"`）、
/// 把真假写成「对」。**提示词管不住，代码管得住** —— 收到什么都认。
///
/// 不认的后果不是「这一条不对」，是**整批全丢**：
/// 一个字段类型对不上，`JSONDecoder` 会让整个数组解码失败。
struct LooseInt: Decodable {
    let value: Int?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) { value = number; return }
        if let number = try? container.decode(Double.self), number.isFinite { value = Int(number); return }
        if let text = try? container.decode(String.self) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let number = Int(trimmed) { value = number; return }
            if let number = Double(trimmed), number.isFinite { value = Int(number); return }
            // 「B」这种字母答案：A 是第 0 个。
            if trimmed.count == 1, let code = trimmed.uppercased().unicodeScalars.first?.value,
               code >= 65, code <= 90 {
                value = Int(code) - 65
                return
            }
        }
        value = nil
    }
}

struct LooseDouble: Decodable {
    let value: Double?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) { value = number; return }
        if let number = try? container.decode(Int.self) { value = Double(number); return }
        if let text = try? container.decode(String.self) {
            // 「4950 把」「1,024」这种：把数字抠出来。抠不出来就当没有。
            value = Double(text.filter { $0.isNumber || $0 == "." || $0 == "-" })
            return
        }
        value = nil
    }
}

struct LooseBool: Decodable {
    let value: Bool?
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) { value = flag; return }
        if let number = try? container.decode(Int.self) { value = number != 0; return }
        if let text = try? container.decode(String.self) {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "y", "t", "1", "对", "是", "正确": value = true
            case "false", "no", "n", "f", "0", "错", "否", "错误": value = false
            default: value = nil
            }
            return
        }
        value = nil
    }
}

/// 一串字：写成数组、写成一个字符串（「、」「，」隔开也行）都收。写坏了当没写，不连累整道题。
struct LooseStrings: Decodable {
    let values: [String]
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let list = try? container.decode([String].self) {
            values = list
        } else if let text = try? container.decode(String.self) {
            values = text.components(separatedBy: CharacterSet(charactersIn: "、，,;；\n"))
        } else {
            values = []
        }
    }
}
