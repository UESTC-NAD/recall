import Foundation

/// 一道摆在面前的题：知识点 + 它这次的问法。
struct Question: Identifiable, Hashable {
    var atom: Atom
    var item: Item

    var id: UUID { item.id }
    var kind: ItemKind { item.kind }
    /// 这道题是给哪条模式出的。**看来源，不看题型** ——
    /// 代码拼的归刷，教辅原题归练。
    var mode: Mode { item.origin == .manual ? .study : .drill }
}

/// 出题源。会话不关心题是从库里捞出来的还是现造的。
@MainActor
protocol QuestionSource: AnyObject {
    /// 给这个知识点出一道题。
    /// - Parameter avoiding: 别再用这个题型 —— 同一轮里换个问法再考一遍，
    ///   连着问同一道题等于抄自己刚看过的答案。
    func question(for atom: Atom, mode: Mode, avoiding: ItemKind?) -> Question?

    /// 指定题型出题。收尾的「合上书复述」要的就是 `.recall`。
    func question(for atom: Atom, kind: ItemKind) -> Question?

    /// 练：这个知识点下**这一轮该出的所有书上的题**（到期的、没做过的）。
    /// 书上的每道题各记各的进度，一个知识点下可能同时有好几道到期 —— 都出（用户 2026-10-16：「我刷题的速度很快」）。
    func studyQuestions(for atom: Atom) -> [Question]

    /// 这个知识点底下有没有书上的题（练出得了题）。刷里认不出来时，有才打「待攻克」——
    /// 没有的话打了也进不了练，标记永远摘不掉（练对了才摘），还骗人说「排进练的队首了」。
    func hasBookQuestions(_ atom: Atom) -> Bool
}

extension QuestionSource {
    func hasBookQuestions(_ atom: Atom) -> Bool { true }

    func studyQuestions(for atom: Atom) -> [Question] {
        question(for: atom, mode: .study, avoiding: nil).map { [$0] } ?? []
    }
}

/// 排期。两条模式各有一条队列，各按各的规矩。
enum Scheduler {

    /// 今天该做的知识点。
    ///
    /// 这个知识点这条模式下有没有题可出。**两条模式的来源不一样，各问各的。**
    ///
    /// - 刷：自己按要点拼得出题吗（`availableKinds`）。要点全是解题步骤、
    ///   或者一个关键词都没标出来的知识点，刷里出不了题 —— 这是对的，
    ///   它在练里还好好地挂着教辅原题。
    /// - 练：库里存着教辅原题吗（`stocked`）。**没有就是没有，不现造。**
    ///   所以只导过讲义、没导过题的章节，练那边是空的。
    static func hasQuestions(_ atom: Atom, mode: Mode, stocked: Set<UUID>) -> Bool {
        switch mode {
        // 标了「简单」的先不出（突击也不出），等他手动放回来。
        case .drill: return atom.easyAt == nil && !atom.availableKinds(in: .drill).isEmpty
        case .study: return stocked.contains(atom.id)
        }
    }

    /// - Parameter excluding: 今天已经在另一条模式里练过的 —— 同一天里
    ///   一个知识点只在一条模式出现，否则选择题会把判断题的答案泄出去。
    static func queue(
        mode: Mode,
        atoms: [Atom],
        limit: Int,
        now: Date = .now,
        excluding: Set<UUID> = [],
        stocked: Set<UUID> = []
    ) -> [Atom] {
        let usable = atoms.filter { hasQuestions($0, mode: mode, stocked: stocked) }
        let candidates = usable.filter { !excluding.contains($0.id) }

        switch mode {
        case .drill:
            // 刷有自己的配额规则，走 `drillQueue`。这里只是兜底（突击之类）。
            let due = candidates.filter { $0.recognition.isDue(now: now) }
            let old = due.filter { !$0.recognition.isNew }.sorted { $0.recognition.dueAt < $1.recognition.dueAt }
            let fresh = due.filter(\.recognition.isNew).shuffled()
            return Array((old + fresh).prefix(limit))

        case .study:
            // 刷里答错的排最前面，而且不管到没到期 —— 认都认不出来的东西，
            // 等排期是浪费时间，就该现在坐下来过一遍。
            //
            // 注意这里用的是 `usable` 而不是 `candidates`：**它们不受当天互斥的限制。**
            // 互斥是为了防止同一天里两种问法互相泄题 —— 上午选择题选对了，
            // 下午再问同一个知识点，答的是几小时前的短期记忆。可你今天根本
            // 没答对过它，现在坐下来学它是补课，不是又考一遍。
            // 恰恰是这几个最该马上去练的知识点，会被互斥规则一刀切掉。
            let flagged = usable
                .filter { $0.flaggedForStudy != nil }
                .sorted { ($0.flaggedForStudy ?? .distantPast) > ($1.flaggedForStudy ?? .distantPast) }
            let flaggedIDs = Set(flagged.map(\.id))
            let due = candidates.filter { !flaggedIDs.contains($0.id) && $0.production.isDue(now: now) }
            let old = due.filter { !$0.production.isNew }.sorted { $0.production.dueAt < $1.production.dueAt }
            let fresh = due.filter(\.production.isNew)
            return Array((flagged + old + fresh).prefix(limit))
        }
    }

    /// 刷今天该做的：**到期复习 + 今天还能学的新知识点**。
    ///
    /// 两段分开算配额，是背单词软件的规矩：
    /// 复习是还债，欠多少还多少（只受一个上限保护，免得某天被埋）；
    /// 新学是借债，借多了后面几天全是复习量。
    ///
    /// - Parameters:
    ///   - newLimit: 今天**还能**学几个新的（已经扣掉今天学过的）
    ///   - reviewLimit: 今天**还能**复习几个（同上）
    static func drillQueue(
        atoms: [Atom],
        newLimit: Int,
        reviewLimit: Int,
        now: Date = .now,
        excluding: Set<UUID> = [],
        stocked: Set<UUID> = []
    ) -> [Atom] {
        let usable = atoms.filter {
            hasQuestions($0, mode: .drill, stocked: stocked) && !excluding.contains($0.id)
        }
        // 复习排前面 —— 注意力最好的时候先还旧账。
        let review = usable
            .filter { !$0.recognition.isNew && $0.recognition.dueAt <= now }
            .sorted { $0.recognition.dueAt < $1.recognition.dueAt }
            .prefix(max(0, reviewLimit))
        let fresh = usable
            .filter(\.recognition.isNew)
            .shuffled()
            .prefix(max(0, newLimit))
        return Array(review) + Array(fresh)
    }

    /// 「再学一组」：今天的配额刷完了还想学（用户 2026-10-17 要的）。
    ///
    /// **先出没学过的**，不够一组再拿**最快要到期的**提前复习补满。
    /// 提前复习的不要今天已经刷过的：它今天已经过了一遍，再来一遍考的是几小时前的短期记忆，
    /// 该提前的是明后天才轮到的那些。标了「简单」的照旧不出（`hasQuestions` 挡掉）。
    ///
    /// 代价当面说清过：多学的新知识点接下来几天都会回来复习，复习量跟着涨。
    static func extraGroup(
        atoms: [Atom],
        size: Int,
        now: Date = .now,
        excluding: Set<UUID> = [],
        touchedToday: Set<UUID> = [],
        stocked: Set<UUID> = []
    ) -> (fresh: [Atom], ahead: [Atom]) {
        let usable = atoms.filter {
            hasQuestions($0, mode: .drill, stocked: stocked) && !excluding.contains($0.id)
        }
        let fresh = Array(usable.filter(\.recognition.isNew).shuffled().prefix(max(0, size)))
        let ahead = usable
            .filter { !$0.recognition.isNew && !touchedToday.contains($0.id) }
            .sorted { $0.recognition.dueAt < $1.recognition.dueAt }
            .prefix(max(0, size - fresh.count))
        return (fresh, Array(ahead))
    }

    /// 未来几天每天有多少个到期。首页那张小柱图就是它。
    ///
    /// 「用了艾宾浩斯曲线」这件事得看得见，否则只是后台的一串数字。
    static func forecast(_ atoms: [Atom], days: Int = 7, now: Date = .now,
                        calendar: Calendar = .current) -> [(day: Date, count: Int)] {
        let today = calendar.startOfDay(for: now)
        var buckets: [Date: Int] = [:]
        for atom in atoms where !atom.recognition.isNew {
            let due = calendar.startOfDay(for: atom.recognition.dueAt)
            // 已经过期的全算今天 —— 它们确实就是今天该做的。
            let day = due < today ? today : due
            buckets[day, default: 0] += 1
        }
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return (day, buckets[day] ?? 0)
        }
    }

    /// 突击模式：不管排期，按章节/标签挑，弱的排前面。
    ///
    /// 考前的真实场景就是这个，纯间隔重复对不上 —— 考试不会等你的复习曲线。
    static func cram(
        mode: Mode,
        atoms: [Atom],
        subject: String? = nil,
        chapter: String? = nil,
        section: String? = nil,
        tag: String? = nil,
        limit: Int,
        weakestFirst: Bool = true,
        stocked: Set<UUID> = []
    ) -> [Atom] {
        var candidates = atoms.filter { hasQuestions($0, mode: mode, stocked: stocked) }
        if let subject { candidates = candidates.filter { $0.subject == subject } }
        if let chapter { candidates = candidates.filter { $0.chapter == chapter } }
        if let section { candidates = candidates.filter { $0.section == section } }
        if let tag { candidates = candidates.filter { $0.tags.contains(tag) } }
        guard weakestFirst else { return Array(candidates.shuffled().prefix(limit)) }
        return Array(candidates.sorted { weakness($0, mode) > weakness($1, mode) }.prefix(limit))
    }

    /// 越大越弱。没见过的排在「见过但总错」后面 —— 突击时先堵会做错的，
    /// 再看没学过的。
    static func weakness(_ atom: Atom, _ mode: Mode) -> Double {
        let track = atom.track(mode)
        if track.isNew { return 0.5 }
        let wrongRate = Double(track.wrong) / Double(max(1, track.seen))
        return 1 - track.progress + wrongRate
    }

    /// 一个知识点今天在哪条模式里出现过。用来做当天互斥。
    static func touchedToday(_ logs: [ReviewLog], now: Date = .now, calendar: Calendar = .current) -> [UUID: Mode] {
        var result: [UUID: Mode] = [:]
        for log in logs where calendar.isDate(log.at, inSameDayAs: now) {
            // 练优先：一个知识点今天既练过又刷过时，按更重的那条算。
            if result[log.atomID] != .study { result[log.atomID] = log.mode }
        }
        return result
    }
}

