import Foundation
import Observation

/// 「刷」的一轮 —— 按背单词软件那套来。
///
/// 规矩一条：**当堂过关。** 新学的知识点要连续两次判为「认识」才放你走，
/// 中间隔着别的卡；判成「模糊」或「不认识」的重新排回队列，不算完。
///
/// 为什么非得当堂反复：艾宾浩斯曲线最陡的是刚学完那半小时，可一轮刷才几分钟，
/// 靠 `dueAt` 排到「5 分钟后」是空的 —— 那时候 App 早关了。所以头两个节点
/// 只能在这一轮里用「隔几张卡再撞见你一次」来兑现。真实时钟只管出了这一轮之后的事。
@MainActor
@Observable
final class DrillSession {
    let title: String
    let isCram: Bool
    private(set) var queue: [Question] = []
    /// 本轮涉及的知识点，答题会就地改它们的进度。
    private(set) var atoms: [UUID: Atom] = [:]
    /// 已经过关的知识点。
    private(set) var cleared: Set<UUID> = []
    /// 本轮栽过跟头的（有过一次不是「认识」），用来算「一遍过」。
    private(set) var stumbled: Set<UUID> = []
    /// 这一轮真答过的知识点。成绩单的分母是它，不是开场排的那么多 ——
    /// 手机上刷到一半放下是常事，原来那样算，答了 3 道就退出，没碰过的 35 道全算「一遍过」（37/38、97%）。
    private(set) var answeredAtoms: Set<UUID> = []

    /// 本轮里连着被判「认识」几次。中间但凡不是「认识」就清零重来。
    private(set) var passes: [UUID: Int] = [:]
    /// 进这一轮时还没见过的那些 —— 它们要过两关，老朋友一关就够。
    private let newcomers: Set<UUID>

    private(set) var combo = 0
    private(set) var bestCombo = 0
    private(set) var attempts = 0
    private(set) var hits = 0
    /// 每个标签栽了几次，结算页按这个排弱项。
    private(set) var misses: [String: Int] = [:]
    /// 本轮新打上「得坐下来练」的知识点。
    private(set) var flagged: Set<UUID> = []
    /// 本轮新学的个数，用来记今天的账。
    let newCount: Int
    /// 这一轮答过的每一道，按时间顺序。**回顾**翻的就是它。
    ///
    /// 同一个知识点会出现好几次（答错的隔几张就回来），这里如实排着 ——
    /// 「置换密码：不认识 → 模糊 → 认识」正是这一轮发生的事，不该去重。
    private(set) var past: [Answered] = []

    let plannedCount: Int
    let startedAt = Date()
    private var clock = QuestionClock()
    private weak var source: QuestionSource?

    var current: Question? { queue.first }
    var isFinished: Bool { queue.isEmpty }
    var remaining: Int { plannedCount - cleared.count }
    var progress: Double {
        plannedCount > 0 ? Double(cleared.count) / Double(plannedCount) : 1
    }

    /// 新学的要连续两次「认识」才算过。
    ///
    /// 这就是背单词软件里「新词一轮出现三四次」的来源 ——
    /// 第一次多半不认识，认识一次还不算数，再撞见一次还认识，才放你走。
    static let passesForNewcomer = 2

    func requiredPasses(_ atomID: UUID) -> Int {
        newcomers.contains(atomID) ? DrillSession.passesForNewcomer : 1
    }

    /// 这个知识点在本轮还差几关。
    func passesLeft(_ atomID: UUID) -> Int {
        max(0, requiredPasses(atomID) - (passes[atomID] ?? 0))
    }

    init(title: String, atoms: [Atom], source: QuestionSource, isCram: Bool = false) {
        self.title = title
        self.isCram = isCram
        self.source = source

        var built: [Question] = []
        var table: [UUID: Atom] = [:]
        var fresh: Set<UUID> = []
        for atom in atoms {
            guard let question = source.question(for: atom, mode: .drill, avoiding: nil) else { continue }
            built.append(question)
            table[atom.id] = atom
            if atom.recognition.isNew { fresh.insert(atom.id) }
        }
        queue = built
        self.atoms = table
        newcomers = fresh
        newCount = fresh.count
        plannedCount = built.count
    }

    /// 提交一次作答。调用方负责把 `Verdict` 写回库。
    ///
    /// - Parameter chose: 你按的是哪个（选择题是选项原文，判断题是「对」「错」）。
    ///   记进流水，回顾时才说得出「你当时选的是这个」，「问一下」也才知道你错在哪。
    @discardableResult
    func submit(_ grade: Grade, chose: String? = nil, now: Date = .now) -> Verdict? {
        guard let question = queue.first, var atom = atoms[question.atom.id] else { return nil }
        var item = question.item
        let seconds = clock.elapsed(now: now)
        let firstTry = !stumbled.contains(atom.id)
        let wasNew = atom.recognition.isNew
        // 这个知识点以前见过没有 —— 打「待攻克」标记要用，必须在 record 之前问。
        let seenBefore = atom.recognition.seen > 0

        attempts += 1
        answeredAtoms.insert(atom.id)
        if grade.isKnown {
            hits += 1
            combo += 1
            bestCombo = max(bestCombo, combo)
        } else {
            // 连击只被「认识」续上。蒙对了按「模糊」，连击就该断。
            combo = 0
            stumbled.insert(atom.id)
            for tag in tags(of: atom) { misses[tag, default: 0] += 1 }
        }

        atom.withTrack(.drill) {
            $0.record(grade, now: now)
            $0.lastKind = question.kind
        }

        // 联动：认都认不出来，说明这个知识点得坐下来过一遍。
        //
        // 但**第一次见面不算**：没学过的东西第一次答不上来是必然的，不是信号。
        // 这个标记要留给「见过、认过，结果还是认不出来」的那些，
        // 否则每个新知识点一进来就被标一遍，标记本身就废了。
        // 底下没有书上的题的也不标：它进不了练，标上就永远摘不掉（用户那边 4 个一直挂着）。
        if grade == .unknown, seenBefore, source?.hasBookQuestions(atom) == true {
            atom.flaggedForStudy = now
            flagged.insert(atom.id)
        }

        // 标了「简单」却答不上来：没那么简单，摘掉，回到正常节奏。
        if grade == .unknown { atom.easyAt = nil }

        // 当堂过关：连着「认识」够数才出队。标了「简单」的这一张答完就走，这一轮不再见。
        let streak = grade.isKnown ? (passes[atom.id] ?? 0) + 1 : 0
        passes[atom.id] = streak
        queue.removeFirst()
        if streak >= requiredPasses(atom.id) || atom.easyAt != nil {
            cleared.insert(atom.id)
        } else {
            requeue(atom, avoiding: question.kind, after: gap(for: grade))
        }

        item.stats.record(correct: grade.isKnown, firstTry: firstTry, seconds: seconds, now: now)
        atoms[atom.id] = atom
        clock.restart()

        let log = ReviewLog(atomID: atom.id, itemID: item.id, mode: .drill, kind: question.kind,
                            outcome: grade.isKnown ? .right : (grade == .fuzzy ? .half : .wrong),
                            seconds: seconds, answer: chose, grade: grade, wasNew: wasNew)
        past.append(Answered(question: question, log: log))
        return Verdict(atom: atom, item: item, log: log,
                       outcome: log.outcome, firstTry: firstTry)
    }

    /// 答完这一张时点了「简单」（或者又撤销了）。**落库由 `Library.setEasy` 管**，
    /// 这里只改会话手里那份（不改的话按档那一下写回去会把标记盖掉），并把这一轮后面排着的同一条拿掉。
    func setEasy(_ atomID: UUID, _ on: Bool, now: Date = .now) {
        atoms[atomID]?.easyAt = on ? now : nil
        guard on, queue.count > 1 else { return }
        let current = queue.removeFirst()
        queue.removeAll { $0.atom.id == atomID }
        queue.insert(current, at: 0)
    }

    /// 翻完回顾回到题上时**把计时重新起头**。
    ///
    /// 不重置的话，你翻两分钟历史，这张卡的用时就变成两分钟 ——
    /// 而那条统计不会报错，只会悄悄变成废数。
    func restartClock() { clock.restart() }

    /// 隔几张再回来。
    ///
    /// 这几个数字是对艾宾浩斯头两个节点的近似 —— 一轮里不可能真的等 5 分钟，
    /// 背单词软件也都是按卡片间隔排的。太近了等于抄刚看过的答案，
    /// 太远了这一轮就结束了，等于没有强化。
    private func gap(for grade: Grade) -> ClosedRange<Int> {
        switch grade {
        case .unknown: return 2...4     // 刚才不认识，很快再问一次
        case .fuzzy:   return 5...9     // 有印象，让它先沉一会儿
        case .known:   return 8...12    // 认识了，隔远一点再确认一遍才算数
        }
    }

    /// 排回队列，而且**换一种问法** ——
    /// 原题连着问第二遍，考的是三秒前的短期记忆。
    private func requeue(_ atom: Atom, avoiding kind: ItemKind, after gap: ClosedRange<Int>) {
        guard let source else { return }
        let next = source.question(for: atom, mode: .drill, avoiding: kind)
            ?? source.question(for: atom, mode: .drill, avoiding: nil)
        guard let next else { return }
        let index = queue.isEmpty ? 0 : min(queue.count, Int.random(in: gap))
        queue.insert(next, at: index)
    }

    private func tags(of atom: Atom) -> [String] {
        atom.tags.isEmpty ? [atom.chapter.isEmpty ? "未分类" : atom.chapter] : atom.tags
    }

    func report(now: Date = .now) -> DrillReport {
        DrillReport(
            title: title,
            planned: answeredAtoms.count,
            newCount: newCount,
            attempts: attempts,
            hits: hits,
            bestCombo: bestCombo,
            firstTry: answeredAtoms.subtracting(stumbled).count,
            elapsed: now.timeIntervalSince(startedAt),
            weakTags: misses.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(3).map { ($0.key, $0.value) },
            flaggedForStudy: flagged.count
        )
    }
}

/// 刷的成绩单。主指标是「一遍过」，不是正确率 ——
/// 不认识的会一直重来直到认识，正确率最后必然接近满分，看不出任何东西。
struct DrillReport {
    let title: String
    let planned: Int
    /// 这一轮里有几个是新学的。
    let newCount: Int
    let attempts: Int
    let hits: Int
    let bestCombo: Int
    let firstTry: Int
    let elapsed: TimeInterval
    let weakTags: [(String, Int)]
    /// 有几个知识点被打上了「得坐下来练」。
    let flaggedForStudy: Int

    var firstTryRate: Double {
        planned > 0 ? Double(firstTry) / Double(planned) : 0
    }

    var elapsedText: String {
        let total = Int(elapsed.rounded())
        return total < 60 ? "\(total) 秒" : "\(total / 60) 分 \(total % 60) 秒"
    }

    var headline: String {
        switch firstTryRate {
        case 1.0: return "全认识，一次没卡"
        case 0.85...: return "稳"
        case 0.6..<0.85: return "不错"
        case 0.35..<0.6: return "有几个还没记牢"
        default: return "这组还得再来"
        }
    }
}
