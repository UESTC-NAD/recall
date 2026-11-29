import Foundation
import Observation

/// 「练」的一轮。
///
/// 和「刷」刻意不一样的三件事：
///
/// 1. **答错不在本轮内重问。** 刚把答案和步骤看完，立刻再算一遍，
///    算的是三秒前的短期记忆，不是这道题。错的留到明天。
/// 2. **每道题答完都要展开标准答案、要点和出处**，不能秒翻。
///    这一屏才是「练」真正起作用的地方，答题只是逼你先自己想一遍。
/// 3. **没有连击、没有计时、没有粒子。** 一旦有奖励快的信号，
///    人就会为了快而猜，而猜是长期记忆的反面。
///
/// 收尾有个「合上书复述」阶段：把本轮错的知识点再过一遍，自己评。
/// 它不加分也不减分 —— 是个收拢的仪式，不是一次测量。
@MainActor
@Observable
final class StudySession {
    enum Phase: String {
        /// 正式答题。
        case main
        /// 合上书复述本轮错的。
        case recap
        case finished
    }

    let title: String
    let isCram: Bool
    private(set) var phase: Phase = .main
    private(set) var queue: [Question] = []
    private(set) var recapQueue: [Question] = []
    private(set) var atoms: [UUID: Atom] = [:]

    /// 本轮独立做对的（第一次就对）。按**题**数 —— 一个知识点下可能出好几道。
    private(set) var solved: Set<UUID> = []
    /// 半对：自述题要点只命中一部分。也按题。
    private(set) var partial: Set<UUID> = []
    /// 没做对的题（含半对），明天还会回来的就是它们。
    private(set) var unsolved: Set<UUID> = []
    /// 没做对的知识点，按顺序 —— 「合上书复述」照它来，一个知识点复述一次。
    private(set) var missed: [UUID] = []
    /// 用户标了「这题我想再看一次」。
    private(set) var marked: Set<UUID> = []

    let plannedCount: Int
    let startedAt = Date()
    private var clock = QuestionClock()
    private weak var source: QuestionSource?
    /// 这一轮答过的每一道，按时间顺序。**回顾**翻的就是它。
    /// 练这边比刷值钱得多 —— 里面带着你自己写的那段答案和草稿。
    private(set) var past: [Answered] = []

    var current: Question? {
        phase == .recap ? recapQueue.first : queue.first
    }
    var isFinished: Bool { phase == .finished }
    var answered: Int { plannedCount - queue.count }
    var progress: Double {
        plannedCount > 0 ? Double(answered) / Double(plannedCount) : 1
    }

    /// - Parameter limit: 一轮最多几道题。缺省是 `Mode.study.sessionSize`，点名的知识点比它多（突击）就按知识点数。
    convenience init(title: String, atoms: [Atom], source: QuestionSource, isCram: Bool = false, limit: Int? = nil) {
        // 一个知识点下到期的书上的题**全都出**，挨着出（用户 2026-10-16 拍的板，原来是一轮一个知识点一道）。
        let built = atoms.flatMap { source.studyQuestions(for: $0) }
        self.init(title: title, questions: Array(built.prefix(limit ?? max(Mode.study.sessionSize, atoms.count))),
                  source: source, isCram: isCram)
    }

    /// 题已经挑好了（错题集「重练」点名的那几道）：原样照出，不再按到期挑、不截数。
    init(title: String, questions: [Question], source: QuestionSource, isCram: Bool = false) {
        self.title = title
        self.isCram = isCram
        self.source = source
        queue = questions
        atoms = Dictionary(questions.map { ($0.atom.id, $0.atom) }, uniquingKeysWith: { first, _ in first })
        plannedCount = questions.count
        if questions.isEmpty { phase = .finished }
    }

    /// 提交一次作答。
    ///
    /// - Parameters:
    ///   - answer: 用户实际写的内容，存进流水。
    ///   - scratch: 计算题的草稿。不判分，只为了回看错题时知道当时怎么算的。
    ///   - pointHits: 自述题的要点命中情况。
    @discardableResult
    func submit(
        _ outcome: Outcome,
        answer: String? = nil,
        scratch: String? = nil,
        pointHits: [String: Bool]? = nil,
        overridden: Bool = false,
        now: Date = .now
    ) -> Verdict? {
        if phase == .recap { return submitRecap(outcome, now: now) }
        guard let question = queue.first, var atom = atoms[question.atom.id] else { return nil }
        var item = question.item
        let seconds = clock.elapsed(now: now)

        // 进度记在**这道题**身上，不记在知识点头上（见 `Item.track`）：同一个知识点下
        // 别的书上的题各排各的，做对这一道不等于那几道也会了。
        var track = item.studyTrack
        switch outcome {
        case .right:
            track.record(.known, now: now)
            // 单向耦合：能写出来必然认得，把「刷」那条轨顺带提上去。
            // 反过来不成立，所以练答错时绝不去压「刷」——
            // 写不出来不代表连认都认不出来，同一次失误不惩罚两遍。
            atom.recognition.lift(matching: track, now: now)
            atom.flaggedForStudy = nil
            solved.insert(item.id)
        case .half:
            track.record(.fuzzy, now: now)     // 练的「半对」：不升不降，明天再来
            partial.insert(item.id)
            unsolved.insert(item.id)
            missed.append(atom.id)
        case .wrong, .skipped:
            track.record(.unknown, now: now)
            item.easyAt = nil      // 标了「简单」却没做出来：没那么简单，摘掉
            unsolved.insert(item.id)
            missed.append(atom.id)
        }
        track.lastKind = question.kind
        item.track = track

        item.stats.record(correct: outcome.isRight, firstTry: outcome.isRight, seconds: seconds, now: now)
        atoms[atom.id] = atom
        queue.removeFirst()
        clock.restart()
        if queue.isEmpty { enterRecap() }

        let log = ReviewLog(atomID: atom.id, itemID: item.id, mode: .study, kind: question.kind,
                            outcome: outcome, seconds: seconds, answer: answer, scratch: scratch,
                            pointHits: pointHits, overridden: overridden)
        past.append(Answered(question: question, log: log))
        return Verdict(atom: atom, item: item, log: log, outcome: outcome, firstTry: outcome.isRight)
    }

    /// 翻完回顾回到题上时把计时重新起头 —— 理由同 `DrillSession.restartClock`。
    func restartClock() { clock.restart() }

    /// 标记「这题我想再看一次」。
    func markForReview() {
        guard let atomID = current?.atom.id else { return }
        marked.insert(atomID)
    }

    // MARK: - 合上书复述

    private func enterRecap() {
        guard let source else { phase = .finished; return }
        var built: [Question] = []
        var seen = Set<UUID>()
        for atomID in missed where !seen.contains(atomID) {
            seen.insert(atomID)
            guard let atom = atoms[atomID] else { continue }
            if let question = source.question(for: atom, kind: .recall) {
                built.append(question)
            }
        }
        recapQueue = built
        phase = built.isEmpty ? .finished : .recap
        clock.restart()
    }

    /// 复述阶段的自评。**不动进度** —— 刚看过答案，此刻答得上来
    /// 说明不了任何事；这一步是为了让本轮有个收拢，不是为了测量。
    private func submitRecap(_ outcome: Outcome, now: Date = .now) -> Verdict? {
        guard let question = recapQueue.first, let atom = atoms[question.atom.id] else { return nil }
        var item = question.item
        let seconds = clock.elapsed(now: now)
        item.stats.record(correct: outcome.isRight, firstTry: false, seconds: seconds, now: now)
        recapQueue.removeFirst()
        clock.restart()
        if recapQueue.isEmpty { phase = .finished }

        let log = ReviewLog(atomID: atom.id, itemID: item.id, mode: .study, kind: .recall,
                            outcome: outcome, seconds: seconds)
        past.append(Answered(question: question, log: log))
        return Verdict(atom: atom, item: item, log: log, outcome: outcome, firstTry: false)
    }

    func report(now: Date = .now) -> StudyReport {
        StudyReport(
            title: title,
            // 真做了几道，不是开场排了几道：做了 2 道就退出，原来写「0/6 独立做出来」，没做的全算没做出来。
            planned: answered,
            solved: solved.count,
            partial: partial.count,
            missed: unsolved.subtracting(partial).count,
            marked: marked.count,
            elapsed: now.timeIntervalSince(startedAt),
            comingBackTomorrow: unsolved.count
        )
    }
}

/// 练的成绩单。这里不看正确率 —— 一轮就六道题，正确率的分母太小，
/// 波动全是噪声。看的是「有几个是自己独立做出来的」。
struct StudyReport {
    let title: String
    let planned: Int
    let solved: Int
    let partial: Int
    let missed: Int
    let marked: Int
    let elapsed: TimeInterval
    let comingBackTomorrow: Int

    var elapsedText: String {
        let total = Int(elapsed.rounded())
        return total < 60 ? "\(total) 秒" : "\(total / 60) 分 \(total % 60) 秒"
    }

    var headline: String {
        guard planned > 0 else { return "这轮没题" }
        switch Double(solved) / Double(planned) {
        case 1.0: return "全是自己做出来的"
        case 0.7...: return "大部分能独立做出来"
        case 0.4..<0.7: return "有几个卡住了，明天还会回来"
        default: return "这一章还得再过一遍"
        }
    }
}
