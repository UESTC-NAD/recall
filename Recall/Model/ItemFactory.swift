import Foundation

/// 由知识点造题。
///
/// 关键在于**确定性**：题不是模型现编的，是由要点（文本 + 关键词 + 常见错法）
/// 按固定规则拼出来的。这样 AI 只需要负责它擅长的那部分 —— 把资料读成知识点 ——
/// 而干扰项像不像真的、空挖在哪个词上、题干会不会跑偏，全都由代码说了算。
///
/// 造好的题会落库保存，不是每次现编：留着才知道哪道题反复坑人、哪道题出得烂。
enum ItemFactory {

    /// 造一道指定题型的题。素材不够就返回 nil（比如没有关键词就出不了填空）。
    ///
    /// - Parameter pool: 同章节的其它知识点，用来借干扰项 —— 干扰项来自
    ///   隔壁那个容易混的概念，才像真的；随机造词一眼就能排除掉。
    static func make<G: RandomNumberGenerator>(
        _ kind: ItemKind, for atom: Atom, pool: [Atom], using rng: inout G
    ) -> Item? {
        // 出题老师写过这种题，就用它的，**不再挖空**（见 `Atom.quizzes`）。
        if let picked = authored(kind, for: atom).randomElement(using: &rng) { return picked }
        switch kind {
        case .judge:  return makeJudge(atom, pool: pool, using: &rng)
        case .choice: return makeChoice(atom, pool: pool, using: &rng)
        case .numeric: return makeNumeric(atom, using: &rng)
        case .recall: return makeRecall(atom)
        case .free:   return makeFree(atom)
        }
    }

    /// 出题老师给这条知识点写的这种题，全部摆成 `Item`（还没落库）。
    static func authored(_ kind: ItemKind, for atom: Atom) -> [Item] {
        atom.quizzes.filter { $0.kind == kind }.map {
            Item(atomID: atom.id, kind: kind, origin: .ai, payload: $0.payload, note: $0.note)
        }
    }

    static func make(_ kind: ItemKind, for atom: Atom, pool: [Atom]) -> Item? {
        var rng = SystemRandomNumberGenerator()
        return make(kind, for: atom, pool: pool, using: &rng)
    }

    // MARK: - 判断题

    private static func makeJudge<G: RandomNumberGenerator>(
        _ atom: Atom, pool: [Atom], using rng: inout G
    ) -> Item? {
        guard let point = usablePoints(atom).randomElement(using: &rng) else { return nil }

        // 一半出真陈述，一半把关键词换成一个常见错法。
        // 全出假的话，刷两轮就会发现「读着别扭的就是错的」，考的就不是知识点了。
        let wantTrue = Bool.random(using: &rng)
        if wantTrue {
            return Item(atomID: atom.id, kind: .judge,
                        payload: .judge(statement: point.text, isTrue: true, correction: point.text),
                        note: atom.statement)
        }
        let candidates = distractors(for: point, atom: atom, pool: pool, limit: 3, using: &rng)
        guard let wrong = candidates.first, let twisted = point.twisted(with: wrong) else {
            // 借不到像样的错法，就出真陈述，别硬编一个假的。
            return Item(atomID: atom.id, kind: .judge,
                        payload: .judge(statement: point.text, isTrue: true, correction: point.text),
                        note: atom.statement)
        }
        return Item(atomID: atom.id, kind: .judge,
                    payload: .judge(statement: twisted, isTrue: false, correction: point.text),
                    note: atom.statement)
    }

    // MARK: - 选择题

    private static func makeChoice<G: RandomNumberGenerator>(
        _ atom: Atom, pool: [Atom], using rng: inout G
    ) -> Item? {
        // 公式的符号题也是选择题，一半概率出它 —— 符号记不住，公式等于没记住。
        if atom.kind == .formula, Bool.random(using: &rng),
           let symbolItem = makeSymbolChoice(atom, pool: pool, using: &rng) {
            return symbolItem
        }
        guard let point = usablePoints(atom).randomElement(using: &rng),
              let prompt = point.blanked() else { return nil }

        let wrong = distractors(for: point, atom: atom, pool: pool, limit: 3, using: &rng)
        guard wrong.count == 3 else { return nil }

        var options = ([point.keyword] + wrong).shuffled(using: &rng)
        guard let index = options.firstIndex(of: point.keyword) else { return nil }
        options = options.map { $0 }
        return Item(atomID: atom.id, kind: .choice,
                    payload: .choice(prompt: prompt, options: options, answerIndex: index),
                    note: point.text)
    }

    /// 「公式里的 σ 表示什么」。选项从同一张符号表和别的公式里借。
    private static func makeSymbolChoice<G: RandomNumberGenerator>(
        _ atom: Atom, pool: [Atom], using rng: inout G
    ) -> Item? {
        guard let formula = atom.formula,
              let symbol = formula.symbols.randomElement(using: &rng) else { return nil }

        var others = formula.symbols.filter { $0.id != symbol.id }.map(\.meaning)
        others += pool.compactMap(\.formula).flatMap(\.symbols).map(\.meaning)
        let wrong = Array(NSOrderedSet(array: others.filter { $0 != symbol.meaning }).array as! [String])
            .shuffled(using: &rng).prefix(3)
        guard wrong.count == 3 else { return nil }

        let options = ([symbol.meaning] + wrong).shuffled(using: &rng)
        guard let index = options.firstIndex(of: symbol.meaning) else { return nil }
        let prompt = "\(atom.title)里的 \(symbol.symbol) 表示什么？"
        return Item(atomID: atom.id, kind: .choice,
                    payload: .choice(prompt: prompt, options: options, answerIndex: index),
                    note: formula.reading)
    }

    // MARK: - 计算题

    private static func makeNumeric<G: RandomNumberGenerator>(_ atom: Atom, using rng: inout G) -> Item? {
        guard let spec = atom.numeric.randomElement(using: &rng) else { return nil }
        return Item(atomID: atom.id, kind: .numeric,
                    payload: .numeric(prompt: spec.prompt, answer: spec.answer, solution: spec.solution),
                    note: atom.statement)
    }

    // MARK: - 遮挡回忆

    /// 遮挡回忆的提示最多多少个字。超过就当成「把公式念了一遍」，整句不给。
    static let hintLimit = 30

    private static func makeRecall(_ atom: Atom) -> Item? {
        if let formula = atom.formula, !formula.latex.isEmpty {
            // **提示只能是一句话。长了就不是提示，是把公式念了一遍。**
            //
            // `reading` 本来是「这个公式在说什么」的一句话，遮挡时给个方向。
            // 可模型很容易把它写成逐字转述 —— 实测抽出来的是
            // 「e 的 x 次方，等于 1 加 x，加 2 的阶乘分之 x 的平方，一直加到……」，
            // 摆在题面上等于**把答案念给他听**，这道题就白出了。
            //
            // 试过「比公式本身还长就算转述」，挡不住：$(1+x)^\alpha$ 那条公式的
            // LaTeX 本来就有一百多个字符，逐字转述照样比它短。**字符数不等于信息量。**
            // 所以判据直接照着这句话该长什么样来：一句话说得完，就是一句话的长度。
            //
            // 挡过头的代价是**这道题少个提示**（更难一点），漏过去的代价是
            // **这道题白出**。两边不对称，所以宁可挡狠一点。
            // 提示词里也明说了这件事，但那是管不住的 —— 库里已经抽进来的那些改不了了。
            let reading = formula.reading
            let hint = reading.isEmpty || reading.count > hintLimit ? "" : "（\(reading)）"
            return Item(atomID: atom.id, kind: .recall,
                        payload: .recall(prompt: "写出「\(atom.title)」的公式\(hint)",
                                         answer: formula.latex),
                        note: atom.statement)
        }
        guard !atom.statement.isEmpty else { return nil }
        // 单词：只摆这个词，想它的意思（只考认得）。答案是整条词条 —— 常考的那几个意思标着 ★。
        if atom.kind == .word {
            return Item(atomID: atom.id, kind: .recall,
                        payload: .recall(prompt: "\(atom.title) 是什么意思？", answer: atom.statement),
                        note: "")
        }
        return Item(atomID: atom.id, kind: .recall,
                    payload: .recall(prompt: "合上书，说出「\(atom.title)」", answer: atom.statement),
                    note: "")
    }

    // MARK: - 自述题

    private static func makeFree(_ atom: Atom) -> Item? {
        guard !atom.points.isEmpty else { return nil }
        let ask: String
        switch atom.kind {
        case .procedure: ask = "用自己的话说清「\(atom.title)」的步骤，以及每一步在干什么"
        case .formula:   ask = "用自己的话说明「\(atom.title)」是怎么来的、每个量什么意思"
        default:         ask = "用自己的话说明「\(atom.title)」"
        }
        return Item(atomID: atom.id, kind: .free,
                    payload: .free(prompt: ask, pointIDs: atom.points.map(\.id)),
                    note: atom.statement)
    }

    // MARK: - 干扰项

    /// 能拿来出题的要点：有关键词、关键词确实出现在要点里（不然挖不了空），
    /// 而且**这条要点单独拎出来成立**（解题步骤不算，见 `KeyPoint.standsAlone`）。
    static func usablePoints(_ atom: Atom) -> [KeyPoint] {
        atom.points.filter(\.quizzable)
    }

    /// 找 n 个像样的干扰项。
    ///
    /// 优先用出题人写的常见错法，不够就去同章节别的知识点里借关键词 ——
    /// 隔壁那个容易混的概念，才是真正会让人选错的选项。
    /// 最后按「和正确答案长度接近」排序：选项一长一短，不用想也能猜中。
    static func distractors<G: RandomNumberGenerator>(
        for point: KeyPoint, atom: Atom, pool: [Atom], limit: Int, using rng: inout G
    ) -> [String] {
        var seen = Set([point.keyword])
        var picked: [String] = []

        for candidate in point.distractors where !seen.contains(candidate) {
            seen.insert(candidate)
            picked.append(candidate)
        }

        var borrowed: [String] = []
        let neighbours = pool.filter { $0.id != atom.id }
        for other in neighbours.shuffled(using: &rng) {
            for keyword in usablePoints(other).map(\.keyword) where !seen.contains(keyword) {
                // 长度差太多的不要：四个选项长度接近，才逼人真的去想。
                let ratio = Double(keyword.count) / Double(max(1, point.keyword.count))
                guard ratio > 0.4, ratio < 2.5 else { continue }
                guard !keyword.contains(point.keyword), !point.keyword.contains(keyword) else { continue }
                seen.insert(keyword)
                borrowed.append(keyword)
            }
        }
        borrowed.sort { abs($0.count - point.keyword.count) < abs($1.count - point.keyword.count) }
        picked += borrowed
        return Array(picked.prefix(limit))
    }

    /// 判重用的题面指纹。库里已经有等价的题就别再造一道。
    static func signature(_ payload: ItemPayload) -> String {
        switch payload {
        case .judge(let s, _, _):        return "judge:\(PromptText.normalize(s))"
        case .choice(let p, let o, _):   return "choice:\(PromptText.normalize(p))|\(o.map(PromptText.normalize).sorted().joined(separator: ","))"
        case .numeric(let p, _, _):      return "numeric:\(PromptText.normalize(p))"
        case .recall(let p, _):          return "recall:\(PromptText.normalize(p))"
        case .free(let p, _):            return "free:\(PromptText.normalize(p))"
        }
    }
}

/// 可复现的随机源。测试里要「同样的种子出同样的题」，不然没法断言。
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
