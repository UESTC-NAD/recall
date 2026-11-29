import Foundation

/// 错题集里的一行：**一道题**（按题算，不按作答次数算），带着错了几次、最近一次怎么错的、记过哪些错因。
struct WrongEntry: Identifiable, Hashable {
    /// 题的 id；题找不到时用知识点的 id 顶上。
    var id: UUID
    var atom: Atom
    var item: Item?
    var mode: Mode
    var times: Int
    /// 最近一次答错的那条流水 —— 「你当时选的」就从它来，错因也默认记在它头上。
    var lastWrong: ReviewLog
    /// 历次记过的错因（去重，按选项原来的顺序）和写过的话（新的在前）。
    var reasons: [MistakeReason]
    var notes: [String]
    /// 错了之后又答对过（最近一次作答是对的）。错题集里照样留着，只是标一下。
    var fixedLater: Bool
}

/// 错题集怎么从流水里数出来。软件和连接器共用这一份，两边数出来的才是同一本。
///
/// **不另存一份错题集**：错题就是流水里答错的那些，多存一份就多一个对不上的机会
/// （跟「今天学了几个」不另存是同一条）。
enum MistakeBook {

    /// 哪些算「错题」：
    /// - 练里答错、半对的（书上的题）
    /// - 刷里**判断、选择**答错的（`Grade` 只是自评；回忆、自述按「不认识」是忘了，不是做错了一道题，
    ///   全算进来的话错题集会被几十条「没想起来」淹掉）
    /// - 不管哪种，**自己记过错因的**一律算 —— 你专门记了，就是你认为它错了
    /// 按了「我觉得我答对了」的不算。
    static func counts(_ log: ReviewLog, noted: Bool) -> Bool {
        if log.overridden { return false }
        if noted { return true }
        switch log.mode {
        case .study: return log.outcome == .wrong || log.outcome == .half
        case .drill: return log.outcome == .wrong && (log.kind == .judge || log.kind == .choice)
        }
    }

    /// 整份流水读出来（不是 `recentLogs` 那 800 条尾巴 —— 错题集要从第一天算起）。
    static func loadLogs(_ url: URL, decoder: JSONDecoder) -> [ReviewLog] {
        guard let data = CloudFile.read(url), let text = String(data: data, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(ReviewLog.self, from: data)
        }
    }

    /// 错因：逐行读，**同一次作答以最后一行为准**（补记、改记都是往后追加）。坏的那行跳过。
    static func loadMistakes(_ url: URL, decoder: JSONDecoder) -> [UUID: Mistake] {
        guard let data = CloudFile.read(url), let text = String(data: data, encoding: .utf8) else { return [:] }
        var latest: [UUID: Mistake] = [:]
        for line in text.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let mistake = try? decoder.decode(Mistake.self, from: data) else { continue }
            latest[mistake.logID] = mistake
        }
        return latest
    }

    /// 按题归并，最近错的排最前。知识点已经删掉的那几道不列（流水里的孤儿行）。
    static func collect(logs: [ReviewLog], mistakes: [UUID: Mistake],
                        atoms: [UUID: Atom], items: [UUID: Item]) -> [WrongEntry] {
        // 每道题的作答按时间排好：「错了之后又答对过」要看最后一次。
        let byKey = Dictionary(grouping: logs) { $0.itemID ?? $0.atomID }
        var entries: [WrongEntry] = []
        for (key, history) in byKey {
            let ordered = history.sorted { $0.at < $1.at }
            let wrong = ordered.filter { log in
                counts(log, noted: !(mistakes[log.id]?.isEmpty ?? true))
            }
            guard let last = wrong.last, let atom = atoms[last.atomID] else { continue }
            let noted = wrong.compactMap { mistakes[$0.id] }.filter { !$0.isEmpty }
            let picked = Set(noted.flatMap(\.picked))
            let notes = noted.sorted { $0.at > $1.at }.map(\.note)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            entries.append(WrongEntry(
                id: key, atom: atom, item: last.itemID.flatMap { items[$0] }, mode: last.mode,
                times: wrong.count, lastWrong: last,
                reasons: MistakeReason.allCases.filter(picked.contains),
                notes: notes,
                fixedLater: ordered.last.map { $0.id != last.id && $0.outcome == .right } ?? false))
        }
        return entries.sorted { $0.lastWrong.at > $1.lastWrong.at }
    }

    /// 这道错题**牵连到哪几条知识点**：书上的题看它标的「用到了哪几条」；刷的题本身就是那条知识点。
    /// 书上的题还没标的，牵连不到任何一条（不拿它挂的题型标签凑数 —— 那不是能回头背的东西）。
    static func implicated(_ entry: WrongEntry) -> [UUID] {
        if let uses = entry.item?.uses, !uses.isEmpty { return uses }
        return entry.mode == .drill ? [entry.atom.id] : []
    }

    /// 按知识点归拢：哪条知识点被几道错题牵连，多的在前（一样多的，最近错的在前）。
    static func byKnowledge(_ entries: [WrongEntry]) -> [(atomID: UUID, entries: [WrongEntry])] {
        var order: [UUID] = []
        var groups: [UUID: [WrongEntry]] = [:]
        for entry in entries {                      // entries 本来就是最近错的在前
            for id in implicated(entry) {
                if groups[id] == nil { order.append(id) }
                groups[id, default: []].append(entry)
            }
        }
        let count = { (id: UUID) -> Int in groups[id]?.count ?? 0 }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let sorted = order.sorted { left, right in
            count(left) != count(right) ? count(left) > count(right) : rank[left]! < rank[right]!
        }
        return sorted.map { (atomID: $0, entries: groups[$0] ?? []) }
    }

    /// 错题集里「重练这些」要出什么（用户 2026-10-20 要的）。按眼前筛出来的那几行算，分两摞：
    /// - **练**：书上的那几道原题，原样再做一遍。**今天露过面的不出** —— 刚看完答案再做，
    ///   考的是三秒前的短期记忆（练的老规矩，`Library.studyQuestions` 也是这么挡的）；数目报出来，界面上说「明天再练」。
    /// - **刷**：刷里错的是那条知识点，重刷的也是那条知识点（题型照它的档位出，不是原来那道）。
    /// 退役的、标了出得不好的、标了简单的都不出 —— 平时不出的，这儿也不出。
    static func redo(_ entries: [WrongEntry], now: Date = .now,
                     calendar: Calendar = .current) -> (items: [UUID], atoms: [UUID], today: Int) {
        var items: [UUID] = [], atoms: [UUID] = [], today = 0
        for entry in entries {
            switch entry.mode {
            case .study:
                guard let item = entry.item, item.origin == .manual, !item.retired,
                      !item.stats.flagged, item.easyAt == nil, !items.contains(item.id) else { continue }
                if let last = item.stats.lastShownAt, calendar.isDate(last, inSameDayAs: now) {
                    today += 1
                    continue
                }
                items.append(item.id)
            case .drill:
                guard entry.atom.easyAt == nil, !atoms.contains(entry.atom.id) else { continue }
                atoms.append(entry.atom.id)
            }
        }
        return (items, atoms, today)
    }

    /// 写给 Claude 看的那一份（连接器的 `read_mistakes`）。一道题一段，字段都用大白话。
    /// - Parameter atoms: 用来把「这题用到了哪几条知识点」翻成标题。
    static func describe(_ entries: [WrongEntry], mistakes: [UUID: Mistake], atoms: [UUID: Atom] = [:]) -> String {
        guard !entries.isEmpty else { return "错题集是空的：还没有答错过的题。" }
        let format = DateFormatter()
        format.dateFormat = "M 月 d 日"
        var lines = ["错题集一共 \(entries.count) 道（最近错的在前）。"]
        let tally = Dictionary(grouping: entries.flatMap(\.reasons), by: { $0 }).mapValues(\.count)
        if !tally.isEmpty {
            lines.append("记过的错因：" + MistakeReason.allCases.compactMap { reason in
                tally[reason].map { "\(reason.label) \($0) 道" }
            }.joined(separator: "，"))
        }
        let unnoted = entries.filter { $0.reasons.isEmpty && $0.notes.isEmpty }.count
        if unnoted > 0 { lines.append("其中 \(unnoted) 道他没记错因。") }
        let hot = byKnowledge(entries).filter { $0.entries.count > 1 }.prefix(8).compactMap { group in
            atoms[group.atomID].map { "「\($0.title)」\(group.entries.count) 道" }
        }
        if !hot.isEmpty { lines.append("被好几道错题牵连的知识点：" + hot.joined(separator: "，")) }
        for (index, entry) in entries.enumerated() {
            lines.append("")
            let place = [entry.atom.subject, entry.atom.chapter, entry.atom.section].filter { !$0.isEmpty }.joined(separator: " / ")
            lines.append("## \(index + 1). \(entry.atom.title)（\(place)）")
            lines.append("\(entry.mode == .study ? "练（书上的题）" : "刷")，错了 \(entry.times) 次，最近一次 \(format.string(from: entry.lastWrong.at))"
                + (entry.fixedLater ? "，之后又答对了" : ""))
            if let item = entry.item {
                lines.append("题：\(item.payload.displayPrompt)" + (item.figure == nil ? "" : "（带图）"))
                if case .choice(_, let options, _) = item.payload {
                    lines += options.enumerated().map { "  \(Character(UnicodeScalar(65 + $0.offset)!)). \($0.element)" }
                }
                if !item.payload.answerText.isEmpty { lines.append("正确答案：\(item.payload.answerText)") }
            }
            let used = (entry.item?.uses ?? []).compactMap { atoms[$0]?.title }
            if !used.isEmpty { lines.append("这题用到的知识点：" + used.map { "「\($0)」" }.joined(separator: "、")) }
            if let chose = entry.lastWrong.answer, !chose.isEmpty { lines.append("他答的：\(chose)") }
            if !entry.reasons.isEmpty { lines.append("错因：\(entry.reasons.map(\.label).joined(separator: "、"))") }
            for note in entry.notes { lines.append("他写的：\(note)") }
            if !entry.atom.statement.isEmpty { lines.append("这个知识点：\(entry.atom.statement)") }
        }
        return lines.joined(separator: "\n")
    }
}
