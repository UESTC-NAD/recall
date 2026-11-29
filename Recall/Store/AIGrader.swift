import Foundation

/// 让模型判「合上书复述」答得怎么样。
///
/// **它只负责勾勾，不负责定成绩。** 判定规则（命中 ≥80% 算过、50–80% 半对、
/// 低于一半算错）还是本地那套，一个字不改 —— 换的只是这几个勾是谁打的。
///
/// 勾完你还能自己改。模型判错的时候，改一下比跟它吵有用；
/// 而且这一屏的目的是让你知道自己漏了什么，不是给你一个分数。
enum AIGrader {

    struct Result {
        /// 跟要点一一对应，长度必须一样。
        var hits: [Bool]
        /// 一句话点评。空着就不显示。
        var comment: String
    }

    struct Failure: LocalizedError {
        var why: String
        var errorDescription: String? { why }
    }

    static func grade(
        answer: String,
        points: [String],
        title: String,
        statement: String,
        prompt: String,
        provider: AIProvider
    ) async throws -> Result {
        guard !points.isEmpty else { throw Failure(why: "这个知识点没有要点，没法逐条判") }
        guard !answer.trimmed.isEmpty else { throw Failure(why: "还没写东西呢") }

        var lines = ["知识点：\(title)"]
        if !statement.isEmpty { lines.append("标准说法：\(statement)") }
        lines.append("")
        lines.append("要点（一共 \(points.count) 条，hits 要按这个顺序给 \(points.count) 个真假）：")
        lines += points.enumerated().map { "\($0.offset + 1). \($0.element)" }
        lines.append("")
        lines.append("学生写的：")
        lines.append(answer.trimmed)

        let reply = try await AIClient.complete(
            provider, system: prompt, user: lines.joined(separator: "\n"))
        let data = try AIClient.extractJSON(reply)

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(why: "模型没吐出能用的 JSON")
        }
        // 它爱把真假写成 "true"、"是"、1 —— 跟别处一样，照单全收。
        let raw = root["hits"] as? [Any] ?? []
        var hits = raw.map { value -> Bool in
            if let flag = value as? Bool { return flag }
            if let number = value as? NSNumber { return number.intValue != 0 }
            if let text = value as? String {
                return ["true", "yes", "y", "1", "对", "是", "正确"].contains(text.trimmed.lowercased())
            }
            return false
        }
        guard !hits.isEmpty else { throw Failure(why: "模型没给出逐条的判断") }
        // 条数对不上时**按位置对齐、缺的算没说到**，别整个作废 ——
        // 判错一条你自己点一下就改回来了，整趟失败还得重新问一次。
        if hits.count < points.count {
            hits += Array(repeating: false, count: points.count - hits.count)
        } else if hits.count > points.count {
            hits = Array(hits.prefix(points.count))
        }
        let comment = (root["comment"] as? String)?.trimmed ?? ""
        return Result(hits: hits, comment: comment)
    }
}
