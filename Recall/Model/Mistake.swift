import Foundation

/// 答错之后自己记下的错因。用户 2026-10-16 要的：错题要记错因，Claude 拿错因针对性给意见，也方便做错题集。
///
/// **跟作答流水分开存**（`mistakes.jsonl`），不往 `ReviewLog` 上加字段：
/// 流水是只追加、从不改写的，而错因是答完**之后**才选的，事后还能在回顾、错题集里补记、改记 ——
/// 改它就得改流水。所以另起一份，也只追加；**同一次作答记了几回，以最后一回为准**。
///
/// **错因不动任何进度。** 它是给人（和 Claude）看的笔记，不是一次测量 ——
/// 这道题什么时候再出，还是两条进度轨照原来的规矩算。
struct Mistake: Codable, Hashable {
    /// 是哪一次作答（`ReviewLog.id`）。
    var logID: UUID
    var atomID: UUID
    var itemID: UUID?
    /// 选了哪几个（`MistakeReason` 的原名）。存成字符串：以后改了选项，老记录里认不出来的那个丢掉就是，别整条读不出来。
    var reasons: [String] = []
    /// 自己写的那句。
    var note: String = ""
    var at = Date()

    var picked: [MistakeReason] { reasons.compactMap(MistakeReason.init(rawValue:)) }
    var isEmpty: Bool { picked.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// 一句话说清，「问一下」和连接器都用它。
    var summary: String {
        let words = picked.map(\.label)
        let said = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return (words + (said.isEmpty ? [] : ["「\(said)」"])).joined(separator: "、")
    }
}

extension Mistake {
    /// 手写的宽容解码器：除了 `logID` 和 `atomID`，缺什么给什么缺省值（跟 `Atom` 同一条铁律）。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        logID = try c.decode(UUID.self, forKey: .logID)
        atomID = try c.decode(UUID.self, forKey: .atomID)
        itemID = try c.decodeIfPresent(UUID.self, forKey: .itemID)
        reasons = (try? c.decodeIfPresent([String].self, forKey: .reasons)) ?? []
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        at = (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? Date()
    }
}

/// 错因的几个选项。**可以多选**，旁边还能自己写一句（用户拍的板）。
enum MistakeReason: String, CaseIterable, Codable, Hashable {
    case forgot, confused, misread, arithmetic, clueless, other

    var label: String {
        switch self {
        case .forgot: return "概念没记住"
        case .confused: return "记混了"
        case .misread: return "审题不仔细"
        case .arithmetic: return "计算出错"
        case .clueless: return "完全不会"
        case .other: return "其他"
        }
    }
}
