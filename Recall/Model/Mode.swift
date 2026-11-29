import Foundation

// MARK: - 两条模式

/// 整个 App 的骨架：同一批知识点，两种节奏。
///
/// 「刷」要多巴胺 —— 不快就刷不下去；「练」要安静 —— 一旦有奖励快的信号，
/// 人就会为了快而猜，而猜是长期记忆的反面。所以两条模式的题型、间隔、
/// 界面、连击特效全都分叉，共享的只有知识点本身。
enum Mode: String, Codable, Hashable, CaseIterable, Identifiable {
    /// 刷：拿定义和公式反复问你，题全是代码按要点拼的。一轮三五分钟。
    case drill
    /// 练：只出教辅原题，一道都不现造。答完强制摊开解析。
    case study

    var id: String { rawValue }

    var label: String {
        switch self {
        case .drill: return "刷"
        case .study: return "练"
        }
    }

    var tagline: String {
        switch self {
        case .drill: return "定义公式，反复到记住"
        case .study: return "做书上的题，答完摊开解析"
        }
    }

    /// 刷的题型阶梯走哪一段：0 判断 → 1 选择 → 2 遮挡回忆 → 3 自述。
    ///
    /// **练没有阶梯**（返回 `0...0`）：它出的是教辅原题，书上印的是什么题就是什么题，
    /// 谈不上「用更难的问法再考一遍」。
    var stages: ClosedRange<Int> {
        switch self {
        case .drill: return 0...3
        case .study: return 0...0
        }
    }

    /// 一轮出多少题。刷是「一口气刷完」的量，练是「还坐得住」的量。
    var sessionSize: Int {
        switch self {
        case .drill: return 20
        case .study: return 6
        }
    }

    /// 艾宾浩斯的复习节点。认识一次往前走一个节点。
    ///
    /// 刷这一条就是背单词软件宣传的那套曲线：前面密、后面疏，
    /// 因为遗忘就是这个形状 —— 刚学完那半小时掉得最狠，一周之后反而平了。
    ///
    /// 头两个节点（5 分钟、30 分钟）在真实时钟上几乎没用：一轮刷完你就关 App 了。
    /// 它们是靠**当堂反复**兑现的，见 `DrillSession` —— 一轮里隔几张卡再撞见你一次，
    /// 就是对这两个节点的近似。真实时钟只管出了这一轮之后的事。
    ///
    /// 练没有分钟级的节点：刚算完的题十分钟后再算一遍，算的是自己的答案。
    var intervals: [TimeInterval] {
        switch self {
        case .drill:
            return [
                5 * 60,             // 5 分钟
                30 * 60,            // 30 分钟
                12 * 3600,          // 12 小时
                24 * 3600,          // 1 天
                2 * 24 * 3600,      // 2 天
                4 * 24 * 3600,      // 4 天
                7 * 24 * 3600,      // 7 天
                15 * 24 * 3600,     // 15 天
                30 * 24 * 3600,     // 30 天
                60 * 24 * 3600,     // 60 天
            ]
        case .study:
            return [24 * 3600, 3 * 24 * 3600, 7 * 24 * 3600, 21 * 24 * 3600, 60 * 24 * 3600, 120 * 24 * 3600]
        }
    }
}

// MARK: - 一次作答的档次

/// 三档反馈。
///
/// 这是艾宾浩斯调度的精度来源：秒答和想了半天才答对，记忆强度差远了，
/// 下次再见的间隔不该一样。只有对错两档的话，蒙对的和真会的会被排到同一天。
///
/// 判断题原先有个「答对只给半格」的补丁（50% 能蒙中），现在删掉了 ——
/// 蒙对了你自己按「不认识」，比程序猜准。
enum Grade: String, Codable, Hashable, CaseIterable {
    /// 认识：想都不用想。
    case known
    /// 模糊：蒙的、想了很久、答对了心里也没底。
    case fuzzy
    /// 不认识。
    case unknown

    var label: String {
        switch self {
        case .known: return "认识"
        case .fuzzy: return "模糊"
        case .unknown: return "不认识"
        }
    }

    var isKnown: Bool { self == .known }
}

// MARK: - 一条记忆进度

/// 刷和练各有一条，**互不干扰**。
///
/// 这是整个数据模型里最容易被省掉、也最不能省的一条。只有一条进度时，
/// 你在刷里认出了某个公式，它被排到「10 天后再见」，于是练的队列里
/// 也看不见它了 —— 可「认得出」根本不等于「推得出来」。
struct Track: Codable, Hashable {
    let mode: Mode
    /// 走到艾宾浩斯的第几个节点。0 = 没学过，或者刚忘干净。
    var step: Int = 0
    /// 题型档位，取值在 `mode.stages` 里。
    var stage: Int
    /// 到这个时间之后才重新进入队列。
    var dueAt: Date = .distantPast
    var seen: Int = 0
    var wrong: Int = 0
    /// 当前档位上连着几次「认识」。攒够两次就升到更难的问法。
    var streak: Int = 0
    /// 上次用的题型，下次尽量换一种问法。
    var lastKind: ItemKind?

    init(mode: Mode) {
        self.mode = mode
        self.stage = mode.stages.lowerBound
    }

    /// 这条模式一共几个节点。刷 10 个，练 6 个。
    var topStep: Int { mode.intervals.count }

    var isNew: Bool { seen == 0 }
    var isTop: Bool { step >= topStep && stage >= mode.stages.upperBound }

    /// 连着几次「认识」才升题型档。
    static let stepUpStreak = 2

    /// 0...1，界面上那个环。
    var progress: Double {
        let stageSpan = mode.stages.upperBound - mode.stages.lowerBound + 1
        let stageIndex = stage - mode.stages.lowerBound
        let within = Double(step) / Double(topStep)
        return (Double(stageIndex) + within) / Double(stageSpan)
    }

    // MARK: 记一次作答

    mutating func record(_ grade: Grade, now: Date = .now) {
        seen += 1
        switch grade {
        case .known:
            step = min(step + 1, topStep)
            streak += 1
            if streak >= Track.stepUpStreak, stage < mode.stages.upperBound {
                // 只升问法的难度，不动节点。
                // 节点说的是「记得多牢」，档位说的是「用多难的方式问」，是两件事；
                // 而且答对之后进度条往回退，没有人受得了这个。
                stage += 1
                streak = 0
            }
            reschedule(now: now)

        case .fuzzy:
            streak = 0
            switch mode {
            case .drill:
                // 退回上一个节点重新走 —— 记得不牢，间隔就不该往前跳。
                // 但不会一路掉到底，掉到底是「不认识」的事。
                if step > 1 { step -= 1 }
                reschedule(now: now)
            case .study:
                // 练的「半对」（自述题要点只命中一半）不升不降，明天再来。
                dueAt = now.addingTimeInterval(mode.intervals[0])
            }

        case .unknown:
            wrong += 1
            step = 0
            streak = 0
            stage = max(mode.stages.lowerBound, stage - 1)
            // 刷：本轮内还会再撞见，不认识不算完。
            // 练：明天再说 —— 刚看完答案再做一遍，做的是三秒前的短期记忆。
            dueAt = mode == .drill ? now : now.addingTimeInterval(mode.intervals[0])
        }
    }

    /// 练答对时把刷那条轨顺带提上来 —— 能写出来必然认得。
    ///
    /// 只往上提，不往下压：练答错说明写不出来，但不代表连认都认不出来，
    /// 不该为同一次失误惩罚两次。
    ///
    /// 两条轨的节点数不一样（刷 10 个、练 6 个），所以按走完的比例换算，
    /// 不是直接把数字抄过来。
    mutating func lift(matching other: Track, now: Date = .now) {
        let ratio = Double(other.step) / Double(max(1, other.topStep))
        let target = min(Int((ratio * Double(topStep)).rounded()), topStep)
        guard target > step else { return }
        step = target
        stage = mode.stages.upperBound
        reschedule(now: now)
    }

    /// 一次性搬家用：只把「记得多牢」按比例搬过来，**不碰题型档位**。
    ///
    /// 跟 `lift(matching:)` 的区别就在档位上：`lift` 会顺手把档位推到最高档，
    /// 那在「练里答对了一道」这种单点事件上是合理的；可拿它给整个题库一次性补算时太猛 ——
    /// 一开 App 满屏都是要打字的自述题。档位让它照常一档一档升上去。
    mutating func carryStep(from other: Track, now: Date = .now) {
        let ratio = Double(other.step) / Double(max(1, other.topStep))
        let target = min(Int((ratio * Double(topStep)).rounded()), topStep)
        guard target > step else { return }
        step = target
        reschedule(now: now)
    }

    private mutating func reschedule(now: Date) {
        let index = max(0, min(step - 1, mode.intervals.count - 1))
        dueAt = now.addingTimeInterval(mode.intervals[index])
    }

    // MARK: 读老文件

    /// 手写的解码器，为的是**宁可少读一个字段，也不能丢一条进度**。
    ///
    /// 题型是会变的（填空题就被删过），间隔表也是（原来 6 格 Leitner，
    /// 现在 10 个艾宾浩斯节点）。默认解码器遇到一个不认识的 `lastKind` 会直接抛错 ——
    /// 而它只是「上次用了哪种问法」这么个提示，为它把整条记忆进度扔掉，荒唐。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decode(Mode.self, forKey: .mode)
        dueAt = try c.decodeIfPresent(Date.self, forKey: .dueAt) ?? .distantPast
        seen = try c.decodeIfPresent(Int.self, forKey: .seen) ?? 0
        wrong = try c.decodeIfPresent(Int.self, forKey: .wrong) ?? 0
        streak = try c.decodeIfPresent(Int.self, forKey: .streak) ?? 0
        // 认不出来的题型当没有。
        lastKind = (try? c.decodeIfPresent(ItemKind.self, forKey: .lastKind)) ?? nil

        if let stored = try c.decodeIfPresent(Int.self, forKey: .step) {
            step = max(0, min(stored, mode.intervals.count))
        } else {
            // 老文件里是 Leitner 的盒号，换算成节点号。
            let box = try c.decodeIfPresent(Int.self, forKey: .box) ?? 0
            step = Track.step(fromLegacyBox: box, mode: mode)
        }
        // `dueAt` 原样保留：老的排期继续有效，换算只动「走到第几个节点」。

        let storedStage = try c.decodeIfPresent(Int.self, forKey: .stage) ?? mode.stages.lowerBound
        stage = min(max(storedStage, mode.stages.lowerBound), mode.stages.upperBound)
    }

    /// 老的 6 格 Leitner → 新的节点号。
    ///
    /// 老间隔是 10 分钟 / 1 小时 / 1 天 / 3 天 / 10 天，按时长就近往**短**的方向靠，
    /// 宁可让你多复习一次，也不能把一个其实快忘了的知识点排到一个月后。
    static func step(fromLegacyBox box: Int, mode: Mode) -> Int {
        switch mode {
        case .study:
            // 练的间隔表没动过，盒号就是节点号。
            return max(0, min(box, mode.intervals.count))
        case .drill:
            let table = [0, 1, 2, 4, 5, 7]
            return table[max(0, min(box, table.count - 1))]
        }
    }

    /// 写出去的字段是手写的：`box` 只读不写，存盘永远是新的 `step`，
    /// 所以文件只会被迁移一次，之后就干净了。
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(step, forKey: .step)
        try c.encode(stage, forKey: .stage)
        try c.encode(dueAt, forKey: .dueAt)
        try c.encode(seen, forKey: .seen)
        try c.encode(wrong, forKey: .wrong)
        try c.encode(streak, forKey: .streak)
        try c.encodeIfPresent(lastKind, forKey: .lastKind)
    }

    enum CodingKeys: String, CodingKey {
        case mode, step, stage, dueAt, seen, wrong, streak, lastKind
        /// 只用来读老文件。
        case box
    }
}

extension Track {
    func isDue(now: Date) -> Bool { isNew || dueAt <= now }

    /// 一个知识点下几道书上的题，各自的练进度汇总成一条，挂回知识点的 `production` 上。
    ///
    /// 这样排队、首页的圆环、「掌握」、突击挑弱项这些地方一个字不用改，读的还是 `production`：
    /// - 节点取**平均往下取整** —— 圆环看得出走了多少；而且只有每道都到顶，平均才到顶，
    ///   「掌握」因此 = 每道书上的题都会做了。
    /// - 还有没做过的题 → 立刻到期（下一轮接着出它）；都做过 → 最早到期的那道说了算。
    /// 空的（一道书上的题都没有）返回 nil，调用方原样留着。
    /// 标了「简单」的那道书上的题，汇总时当它是这样：到顶、永不到期。
    static func mastered(_ mode: Mode) -> Track {
        var track = Track(mode: mode)
        track.step = track.topStep
        track.stage = mode.stages.upperBound
        track.seen = max(track.seen, 1)
        track.dueAt = .distantFuture
        return track
    }

    static func summary(_ tracks: [Track]) -> Track? {
        guard !tracks.isEmpty else { return nil }
        var total = Track(mode: .study)
        total.seen = tracks.reduce(0) { $0 + $1.seen }
        total.wrong = tracks.reduce(0) { $0 + $1.wrong }
        total.step = tracks.reduce(0) { $0 + $1.step } / tracks.count
        let done = tracks.filter { !$0.isNew }
        total.dueAt = done.count < tracks.count ? .distantPast : (done.map(\.dueAt).min() ?? .distantPast)
        total.lastKind = nil
        return total
    }
}
