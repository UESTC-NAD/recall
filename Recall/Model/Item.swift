import Foundation

// MARK: - 题型

/// 题型阶梯。四档从「认得」到「说得清」。
///
/// **题型不决定这道题归刷还是归练，来源才决定**（见 `Library.question(for:kind:in:)`）：
/// 刷出的题全是代码按要点拼的（`.derived`），练出的题全是教辅原题（`.manual`）。
/// 所以练里会出现选择题和判断题，刷里会出现自述题 —— 都不是串台。
///
/// 阶梯本身只对刷有意义：判断 50% 能蒙中，选择能排除，
/// 遮挡回忆得自己想起来，自述得组织语言。所以「记住了」只能由高档题型证明。
///
/// 曾经有过填空题（在计算和回忆那一档）。试用之后删掉了：
/// 由关键词自动挖出来的空，考的是「有没有一字不差地记住那个词」，
/// 而不是「懂不懂这件事」—— 想不起来「56 位」还是「56位」这种事，
/// 跟这个 App 要练的东西没关系。同一档的遮挡回忆和计算题都比它诚实。
enum ItemKind: String, Codable, Hashable, CaseIterable {
    /// 判断题。只在最低档出现 —— 50% 能蒙中，靠它证明不了什么。
    case judge
    /// 选择题，四选一。
    case choice
    /// 计算题，给出最终答案，本地判分。
    case numeric
    /// 遮挡回忆：先想，再翻答案，自己评。
    case recall
    /// 自述题：用自己的话说，按要点命中判。
    case free

    /// **刷的题型阶梯。** 认得出 → 分得清 → 说得出 → 讲得清。
    ///
    /// 计算题不在里面：它考的是算，不是记，而且它只可能来自教辅的例题 —— 那属于练。
    static let drillLadder: [ItemKind] = [.judge, .choice, .recall, .free]

    /// 在刷的阶梯上排第几档。练没有阶梯（书上是什么题就是什么题），用不上这个。
    var stage: Int {
        switch self {
        case .judge: return 0
        case .choice: return 1
        case .numeric, .recall: return 2
        case .free: return 3
        }
    }

    var label: String {
        switch self {
        case .judge: return "判断"
        case .choice: return "选择"
        case .numeric: return "计算"
        case .recall: return "回忆"
        case .free: return "自述"
        }
    }

    /// 判分是否由用户自己说了算。
    var isSelfGraded: Bool { self == .recall }
}

// MARK: - 题面

/// 一道题的内容。按题型分叉。
enum ItemPayload: Codable, Hashable {
    /// 陈述 + 它是真是假 + 正确的说法（答完摆出来）。
    case judge(statement: String, isTrue: Bool, correction: String)
    case choice(prompt: String, options: [String], answerIndex: Int)
    case numeric(prompt: String, answer: NumericAnswer, solution: String)
    /// 遮挡回忆：提示句 + 标准答案，自评。
    case recall(prompt: String, answer: String)
    /// 自述题：问题 + 要按哪几条要点判。
    case free(prompt: String, pointIDs: [UUID])

    /// 显示用的题面。
    ///
    /// 选择题里混进来的那串 `(A)…(B)…` 剥掉 —— 下面就是四个选项按钮，
    /// 摆两遍纯属占地方，还容易让人以为是两道题。
    /// **存的那份不动**：原题一个字都不许改，这只是显示的时候不摆出来。
    var displayPrompt: String {
        guard case .choice(let text, let options, _) = self else { return prompt }
        return PromptText.withoutOptionList(text, options: options)
    }

    var prompt: String {
        switch self {
        case .judge(let s, _, _): return s
        case .choice(let p, _, _): return p
        case .numeric(let p, _, _): return p
        case .recall(let p, _): return p
        case .free(let p, _): return p
        }
    }

    /// 展示用的标准答案。
    var answerText: String {
        switch self {
        case .judge(_, let isTrue, let correction):
            return isTrue ? "对" : "错 —— \(correction)"
        case .choice(_, let options, let index):
            return options.indices.contains(index) ? options[index] : ""
        case .numeric(_, let answer, _):
            return answer.display
        case .recall(_, let answer):
            return answer
        case .free:
            return ""
        }
    }

    /// 把选项重新洗一遍，正确答案跟着走。**每次出现都要洗。**
    ///
    /// 选项顺序是跟题一起存下来的。不洗的话同一道题永远是同一个排列，
    /// 刷几轮之后你记住的是「第二个」，不是那个知识点 ——
    /// 这正是「存知识点不存题目」要避免的事，在选项这一层原样发生了一遍。
    /// 从课本抽进来的原题更糟：它们从来就没洗过，永远是书上的顺序。
    ///
    /// 只有选择题有得洗；判断题的「对/错」、计算题的答案洗了没有意义。
    func shuffledOptions<G: RandomNumberGenerator>(using rng: inout G) -> ItemPayload {
        guard case .choice(let prompt, let options, let answerIndex) = self,
              options.indices.contains(answerIndex) else { return self }
        let right = options[answerIndex]
        let shuffled = options.shuffled(using: &rng)
        // 选项里出现两个一模一样的字符串时 `firstIndex` 可能指错人，
        // 但那种题本身就是坏的（两个选项相同），这里保守退回原样。
        guard let index = shuffled.firstIndex(of: right),
              options.count == Set(options).count else { return self }
        return .choice(prompt: prompt, options: shuffled, answerIndex: index)
    }
}

// MARK: - 题目实例

/// 一道具体的题，永远挂在某个知识点下。
///
/// 题目**持久化保留**而不是每次现编：留着才能知道哪道题反复坑人、
/// 哪道题出得烂，也才能拿历史对错喂回给模型出更对症的题。
/// 老师给的原题、往年真题就是 `origin == .manual` 的 Item。
struct Item: Identifiable, Codable, Hashable {
    var id = UUID()
    var atomID: UUID
    var kind: ItemKind
    var origin: Origin = .derived
    var payload: ItemPayload
    /// 一句话解析，答错时显示。
    var note: String = ""
    var stats = ItemStats()
    /// 被标烂或反复引起误判之后不再出。
    var retired = false
    /// 配的图：数据目录 `图/` 下的文件名（见 `Figures`）。只有练的原题会有。
    /// **只能是 Optional**：老题库里的题没有这个键，必填的话整份读不出来。
    var figure: String?
    /// 「这题出得不好」时写的原因（`stats.flagged` 是那个开关，这儿是为什么）。Claude 照着它改题。
    var complaint: Complaint?
    /// 练的进度，**只有书上的原题（`.manual`）用它**（用户 2026-10-16 拍的板）。
    ///
    /// 原来练的进度记在知识点头上：「建立函数关系式」下面挂着 7 道书上的题，做对第 1 道
    /// 整个知识点就排到 1 天后、3 天后、7 天后……第 7 道要大半年后才第一次见，
    /// 而且做对一道就算「这一类都会了」。书上的每道题是不同的题，各记各的。
    /// 知识点身上那条 `production` 现在是这些的汇总（`Track.summary`），由 `Library` 算。
    /// Optional：老题库里没这个键；`nil` = 还没做过。
    var track: Track?
    /// 这道书上的题**用到了哪几条知识点**（同一门课里的，存 id）。用户 2026-10-16 要的：
    /// 书上的题挂在「判断函数的奇偶性」这种题型标签下，跟刷里背的「偶函数的定义」「奇偶函数的乘积」
    /// 互不相识 —— 做错了软件不知道该提醒回看哪条，错题集也归拢不到知识点上。
    /// 只是个指路的标注：**不动任何进度**（练做错不去压刷，同一次失误不惩罚两遍）。Optional，老题照读。
    var uses: [UUID]?
    /// 还在待审里时，Claude 写的是**标题**（那时它不知道 id）。收下那一刻换成 `uses`、这一格清空
    /// （`Library.merge`），题库里不留它。
    var usesTitles: [String]?
    /// 他在练里标的「简单」（只有书上的原题用）：先不出，等他手动放回来；答错了自动摘掉。
    /// 汇总进知识点的练进度时当作已经到顶（`Library.refreshStudySummary`）—— 他说的就是「这道我会了」。
    /// Optional，老题照读。
    var easyAt: Date?
    var createdAt = Date()

    /// 这道题练的进度，没做过就是一条新的。
    var studyTrack: Track { track ?? Track(mode: .study) }

    /// 摆给人看的解析：书上的选择题把「故选(D)」换成选项原话（`PromptText.spellOutOptionLetters`）。
    /// **得在存着的这份上算**（选项还是书上的顺序），洗过的那份算出来会指错人。
    var readableNote: String {
        guard origin == .manual, case .choice(_, let options, _) = payload else { return note }
        return PromptText.spellOutOptionLetters(note, options: options)
    }

    enum Origin: String, Codable, Hashable {
        /// 手写：老师原题、往年真题。出题时优先用它。
        case manual
        /// 由知识点确定性生成。
        case derived
        /// 模型生成的。
        case ai

        var label: String {
            switch self {
            case .manual: return "手写"
            case .derived: return "生成"
            case .ai: return "AI"
            }
        }
    }
}

/// 「这题出得不好」的原因。用户 2026-10-16 要的：标的时候能写为什么，好让 Claude 照着改。
///
/// 手写的宽容解码器：它挂在 `Item` 身上，写坏一个字段要是让整道题读不出来，
/// `Lenient` 会把那道题连同它的统计一起丢掉 —— 为了一句抱怨丢一道题，不值。
struct Complaint: Codable, Hashable {
    /// `ComplaintReason` 的原名。存字符串：以后改了选项，认不出的那个丢掉就是。
    var reasons: [String] = []
    var note: String = ""
    var at = Date()
    /// Claude 改好、换上新题的那一刻。之后它就不在「出得不好的题」里了，但照旧不出。
    var fixedAt: Date?

    init(reasons: [String] = [], note: String = "", at: Date = Date(), fixedAt: Date? = nil) {
        self.reasons = reasons
        self.note = note
        self.at = at
        self.fixedAt = fixedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reasons = (try? c.decodeIfPresent([String].self, forKey: .reasons)) ?? []
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        at = (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? Date()
        fixedAt = try? c.decodeIfPresent(Date.self, forKey: .fixedAt)
    }

    var picked: [ComplaintReason] { reasons.compactMap(ComplaintReason.init(rawValue:)) }

    var summary: String {
        let said = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return (picked.map(\.label) + (said.isEmpty ? [] : ["「\(said)」"])).joined(separator: "、")
    }
}

enum ComplaintReason: String, CaseIterable, Hashable {
    case twoAnswers, wrongAnswer, unclear, missing, trivial, other

    var label: String {
        switch self {
        case .twoAnswers: return "有两个答案都说得通"
        case .wrongAnswer: return "答案不对"
        case .unclear: return "题目看不懂或有歧义"
        case .missing: return "缺条件或缺图"
        case .trivial: return "太简单、没意义"
        case .other: return "其他"
        }
    }
}

struct ItemStats: Codable, Hashable {
    var shown = 0
    /// 一遍就答对的次数。
    var firstTryHits = 0
    var totalSeconds: Double = 0
    var lastShownAt: Date?
    /// 用户标记「这题烂」。
    var flagged = false
    /// 最近一次没答对（刷里是没按「认识」：答错的、蒙的都算）。Optional：老文件没有这一项。
    var lastMissed: Bool?

    /// 这道题上次栽过：刷里题都见过一遍之后，只有它们原样再出（见 `Library.question(for:kind:in:)`）。
    /// 老题没记 `lastMissed`，就按「答过却没全都一遍过」估。
    var missed: Bool { lastMissed ?? (shown > firstTryHits) }

    var averageSeconds: Double? {
        shown > 0 ? totalSeconds / Double(shown) : nil
    }

    /// 一遍过率。用来挑题：太简单的（次次一遍过）先放放，坑人的多出。
    var firstTryRate: Double? {
        shown > 0 ? Double(firstTryHits) / Double(shown) : nil
    }

    mutating func record(correct: Bool, firstTry: Bool, seconds: Double, now: Date = .now) {
        shown += 1
        if correct && firstTry { firstTryHits += 1 }
        lastMissed = !correct
        totalSeconds += seconds
        lastShownAt = now
    }
}

// MARK: - 作答结果

enum Outcome: String, Codable, Hashable {
    case right
    /// 半对：自述题要点只命中一部分。不升不降。
    case half
    case wrong
    /// 跳过，记为不会。
    case skipped

    var isRight: Bool { self == .right }
}

/// 一次作答的流水。追加写进 `reviews.jsonl`，从不改写。
///
/// 三个用途：出题时避开刚出过的题；错题回看时能看到当时是怎么想的（草稿）；
/// 以后把某个知识点的错题历史喂回模型，让它出对症的题。
struct ReviewLog: Identifiable, Codable, Hashable {
    var id = UUID()
    var at = Date()
    var atomID: UUID
    var itemID: UUID?
    var mode: Mode
    var kind: ItemKind
    var outcome: Outcome
    var seconds: Double = 0
    /// 用户实际答的内容：计算 / 自述是写的那段，
    /// 刷这边是**按的那个选项原文**（判断题就是「对」「错」）——
    /// 回顾要靠它标出「你当时选的是这个」，「问一下」也拿它当上下文。
    var answer: String?
    /// 计算题的草稿。不判分，只为了回看时知道当时怎么算的。
    var scratch: String?
    /// 自述题的要点命中情况。
    var pointHits: [String: Bool]?
    /// 用户按了「我觉得我答对了」。覆盖是最终信号。
    var overridden = false
    /// 刷的三档反馈里的哪一档。
    ///
    /// 和下面那个都是 Optional：合成的解码器对 Optional 字段用 `decodeIfPresent`，
    /// 老流水里没有这两个键也读得出来。往只追加的流水里加字段，只能这么加。
    var grade: Grade?
    /// 这次作答的时候，它还是个没见过的新知识点。
    /// 「今天学了几个新的」就是数这个。
    var wasNew: Bool?
}
