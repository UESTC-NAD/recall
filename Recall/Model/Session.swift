import Foundation

/// 一次作答的全部后果。会话只负责算，落盘由 `Library` 统一做。
struct Verdict {
    /// 更新过进度的知识点，写回库。
    var atom: Atom
    /// 更新过曝光统计的题。
    var item: Item
    var log: ReviewLog
    var outcome: Outcome
    /// 这一轮里第一次答就答对。这个比正确率有意义得多。
    var firstTry: Bool
}

/// 这一轮里答过的一道题。**回顾**翻的就是它。
///
/// 存的是**当时摆在你眼前的那一版**，不是事后回库里重新捞：
/// 选择题的选项每次出题都重洗，回库里捞出来的顺序跟你看到的不是一个，
/// 「我选的是第 2 个」会指错人。
///
/// 除了题面，别的一个字都不用另存 —— 按了哪一档、对错、写了什么、
/// 草稿、要点勾了哪几条，作答流水（`ReviewLog`）里本来就全带着。
struct Answered: Identifiable {
    var id: UUID { log.id }
    var question: Question
    var log: ReviewLog

    var atom: Atom { question.atom }
    var kind: ItemKind { question.kind }
}

/// 两条模式共用的计时器。一道题花了多久，是挑题和看自己状态的依据。
struct QuestionClock {
    private var startedAt = Date()

    mutating func restart() { startedAt = Date() }
    func elapsed(now: Date = .now) -> Double { max(0, now.timeIntervalSince(startedAt)) }
}
