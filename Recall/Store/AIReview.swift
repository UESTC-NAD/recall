import Foundation

/// 抽完自查一遍。
///
/// 用户提的：「让提取题目的大模型再次检查一次自己出的题目是否完全涵盖划线部分以及包含所有的习题。」
/// 实测第一遍每页都会漏一两处标记、多收一两条没标的（见 CLAUDE.md「刷只收他标过的」）。
///
/// **第二遍只要差别，不要整份重写。** 让它把整份交回来，第一遍对了的东西
/// 就得在第二遍里再写对一次 —— 多一次写错、写漏的机会，钱也多花一倍。
/// 只交「漏了哪些、哪些不该有」，合并由这儿的代码做，第一遍对的一个字都不动。
///
/// **拿掉的一条一条报出名字**，不悄悄消失 —— 它说「这条你没标过」也可能是它看错了。
/// **带着原题的条目不整条拿掉**：只去掉知识点那部分，题照留。题跟标记无关，一道都不能少。
enum AIReview {

    /// 一次自查带回来的改动。
    struct Change {
        var merged: Data
        /// 第一遍漏了、自查补进来的（按标题）。
        var added: [String] = []
        /// 自查说不该有、拿掉了的（按标题）。
        var removed: [String] = []
    }

    /// 把自查交回来的差别并进第一遍的结果。读不懂就返回 nil —— 调用方照用第一遍的。
    ///
    /// 自查交回来的是 `{"atoms": [漏了的], "extra": ["不该有的标题"]}`。
    static func merge(_ first: Data, correction: Data) -> Change? {
        guard var root = (try? JSONSerialization.jsonObject(with: first)) as? [String: Any],
              let fix = (try? JSONSerialization.jsonObject(with: correction)) as? [String: Any]
        else { return nil }
        var atoms = root["atoms"] as? [[String: Any]] ?? []
        var change = Change(merged: first)

        // 先拿掉不该有的。
        let extra = Set((fix["extra"] as? [Any] ?? []).compactMap { $0 as? String }.map(key))
        if !extra.isEmpty {
            var kept: [[String: Any]] = []
            for atom in atoms {
                guard let title = atom["title"] as? String, extra.contains(key(title)) else {
                    kept.append(atom); continue
                }
                change.removed.append(title)
                // 挂着原题的只拆掉知识点那部分：题跟标记无关，一道都不能少。
                if let items = atom["items"] as? [Any], !items.isEmpty {
                    kept.append(["title": title, "items": items])
                }
            }
            atoms = kept
        }

        // 再补上漏了的。标题撞上现有的，就把题和要点并进去，不另起一条。
        for addition in fix["atoms"] as? [[String: Any]] ?? [] {
            guard let title = addition["title"] as? String, !title.trimmed.isEmpty else { continue }
            if let index = atoms.firstIndex(where: { ($0["title"] as? String).map(key) == key(title) }) {
                var existing = atoms[index]
                let items = (existing["items"] as? [Any] ?? []) + (addition["items"] as? [Any] ?? [])
                if !items.isEmpty { existing["items"] = items }
                // 自查补的题接在后面：第一遍出的题一道不动。
                let quiz = (existing["quiz"] as? [Any] ?? []) + (addition["quiz"] as? [Any] ?? [])
                if !quiz.isEmpty { existing["quiz"] = quiz }
                var points = existing["points"] as? [[String: Any]] ?? []
                let known = Set(points.compactMap { ($0["text"] as? String).map(key) })
                for point in addition["points"] as? [[String: Any]] ?? []
                where !known.contains((point["text"] as? String).map(key) ?? "") {
                    points.append(point)
                }
                if !points.isEmpty { existing["points"] = points }
                atoms[index] = existing
            } else {
                atoms.append(addition)
                change.added.append(title)
            }
        }

        root["atoms"] = atoms
        guard let data = try? JSONSerialization.data(withJSONObject: root) else { return nil }
        change.merged = data
        return change
    }

    /// 标题比对用：去空格、全角转半角。模型第二遍抄标题常差一个空格。
    private static func key(_ title: String) -> String {
        PromptText.normalize(title).replacingOccurrences(of: " ", with: "")
    }

    // MARK: - 每条来自第几号框（不用模型判断）

    /// 一页的框对上了没有。
    struct Attribution {
        var data: Data
        /// 一条知识点都没对上的框（编号从 1 起）。
        var uncovered: [Int] = []
        /// 模型压根没说每条来自第几号框 —— 这时候没法核对，别报一堆假的「漏了」。
        var unmarked = false
    }

    /// 模型在每条知识点上写 `"mark": 3`（或 `[3, 4]`），这儿把它跟软件画的框对上：
    ///
    /// - 用到了手写框的，记成「你的手写」（`"from": "handwriting"`）。**哪个框是手写是软件数出来的**，
    ///   不用模型判断 —— 它只需要说「这条来自第几号框」，这件事它看着编号就答得准
    /// - 一条都没对上的框，就是漏了。这是「自查」里代码做得准的那一半：
    ///   模型第二遍找漏的，会把没标的当成漏的；框的编号对不上，是实打实的漏
    ///
    /// 补充的（`"from": "supplement"`）不改：它说自己是补的，就不该算到哪个框头上。
    static func attribute(_ data: Data, regions: [MarkRegion]) -> Attribution {
        var result = Attribution(data: data)
        guard !regions.isEmpty,
              var root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              var atoms = root["atoms"] as? [[String: Any]] else { return result }
        var covered = Set<Int>()
        var anyMarked = false
        for index in atoms.indices {
            let numbers = frameNumbers(atoms[index]["mark"]).filter { regions.indices.contains($0 - 1) }
            guard !numbers.isEmpty else { continue }
            anyMarked = true
            covered.formUnion(numbers)
            let from = (atoms[index]["from"] as? String).flatMap(Basis.init(loose:))
            guard from != .supplement else { continue }
            // 有框的页面上，「你标的」只给**说得出来自第几号框**的那几条。
            // 原来是「没写来源、又有要点」就算他标的 —— 书上的例 10 他根本没标，也被记成了「你标的」。
            atoms[index]["from"] = numbers.contains(where: { regions[$0 - 1].kind == .handwriting })
                ? "handwriting" : "marked"
        }
        guard anyMarked else { result.unmarked = true; return result }
        result.uncovered = (1...regions.count).filter { !covered.contains($0) }
        root["atoms"] = atoms
        if let rewritten = try? JSONSerialization.data(withJSONObject: root) { result.data = rewritten }
        return result
    }

    /// `3`、`[3, 4]`、`"3"`、`"第 3、4 处"` 都认。
    static func frameNumbers(_ value: Any?) -> [Int] {
        switch value {
        case let number as Int: return [number]
        case let number as Double: return [Int(number)]
        case let list as [Any]: return list.flatMap { frameNumbers($0) }
        case let text as String:
            return text.split { !$0.isNumber }.compactMap { Int($0) }
        default: return []
        }
    }

    // MARK: - 题号连不连得上（不用模型）

    /// 书上的题号中间断了一截 —— 多半是漏抄了。
    ///
    /// **数得出来的事不交给模型。** 「题一道不少」有一半能靠代码查：
    /// 161、163 都在，162 不在，那 162 多半是漏了（也可能书上本来就跳号，所以只说「可能」）。
    /// 只认纯数字的题号，「例 5」「3.2」这种不管；只报小缺口（缺 1～3 道），
    /// 大缺口多半是隔了一节、换了一套编号，报出来是噪音。
    static func numberGaps(_ numbers: [String]) -> [String] {
        let values = Set(numbers.compactMap { Int(PromptText.normalize($0).trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".、．"))) }).sorted()
        var lines: [String] = []
        for (previous, next) in zip(values, values.dropFirst()) where next - previous >= 2 && next - previous <= 4 {
            let missing = ((previous + 1)..<next).map(String.init).joined(separator: "、")
            lines.append("题号 \(previous) 之后直接到了 \(next) —— 第 \(missing) 题可能漏抄了（也可能书上本来就跳号）")
        }
        return lines
    }
}
