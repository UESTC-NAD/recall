import Foundation
import Observation
#if os(iOS)
import UIKit
#endif

/// 做题时随手问一句。
///
/// **只在答完之后能问。** 答题之前问等于抄答案 —— 那一下的记忆效果就没了，
/// 而这个 App 全部的价值就在那一下。答完再问，问的是「为什么」，不是「选哪个」。
///
/// 每次问都把这道题的全部上下文带上：题面、选项、正确答案、你刚才选的、
/// 已有的解析、这个知识点的标准陈述。所以你可以直接说「第三个选项为什么不对」，
/// 不用自己再把题复述一遍。
@MainActor
@Observable
final class AITutor {
    private(set) var turns: [AIClient.Turn] = []
    private(set) var asking = false
    var errorMessage: String?

    private let provider: AIProvider
    private let systemPrompt: String
    private let context: String

    /// 切出去的时候连接被系统掐了，这一句还等着回来重问。
    private(set) var interrupted = false

    init(provider: AIProvider, prompt: String, context: String) {
        self.provider = provider
        self.systemPrompt = prompt.trimmed.isEmpty ? PromptSlot.tutor.fallback : prompt
        self.context = context
        #if os(iOS)
        // 回到前台就把断掉的那一句重问一遍 —— 不管这一栏这会儿开没开着。
        wakeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
        }
        #endif
    }

    #if os(iOS)
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    deinit {
        if let wakeObserver { NotificationCenter.default.removeObserver(wakeObserver) }
    }
    #endif

    var isEmpty: Bool { turns.isEmpty }

    /// 第一句：不用你打字，按一下就问。
    static let openers = ["讲讲这道题", "我为什么会错", "这个知识点到底在说什么", "举个例子"]

    func ask(_ question: String) {
        let text = question.trimmed
        guard !text.isEmpty, !asking else { return }
        // 断掉那句还没重问、他又问了新的：那句就不要了，免得两句连着发、对话对不上。
        if interrupted, turns.last?.role == .user { turns.removeLast() }
        turns.append(AIClient.Turn(role: .user, text: text))
        send()
    }

    /// 切出去时断掉的那一句，回来重问一遍。
    func resume() {
        guard interrupted, !asking, turns.last?.role == .user else { return }
        send()
    }

    private func send() {
        errorMessage = nil
        interrupted = false
        asking = true
        let sent = Self.outgoing(turns, context: context)
        #if os(iOS)
        // 问完之前切出去（回去看题、看一眼消息），跟系统多要一点时间把这一趟收完。
        // 不要的话一切走，系统几秒内就掐掉连接，红字「网络连接已中断」（用户 2026-10-19 在手机上撞到的）。
        let background = UIApplication.shared.beginBackgroundTask(withName: "问一下")
        #endif

        Task {
            do {
                let reply = try await AIClient.complete(
                    // 不再写死上限：跟着设置里那个「回答上限」走。
                    // 写死 1500 的话，思考一开就不够用了 —— 话说一半被截，还不报错。
                    provider, system: systemPrompt, turns: sent)
                turns.append(AIClient.Turn(role: .assistant, text: reply))
            } catch where Self.resumesOnWake && Self.cutOff(error) {
                // 多要的时间也用完了（模型想得久）：那句话留着，回到前台自动重问，不让人再打一遍。
                interrupted = true
                errorMessage = "切出去的时候连接断了，回到这里会自动重问一次。"
            } catch {
                errorMessage = error.localizedDescription
                // 问失败了就把刚才那句收回去，免得再问一次变成「重复提问」。
                if turns.last?.role == .user { turns.removeLast() }
            }
            asking = false
            #if os(iOS)
            UIApplication.shared.endBackgroundTask(background)
            #endif
        }
    }

    /// 只有手机上有「切出去再回来」这回事；Mac 上断了就是断了，照老样子报错。
    #if os(iOS)
    static let resumesOnWake = true
    #else
    static let resumesOnWake = false
    #endif

    /// 是不是「人走开了、连接被系统掐了」那种断法 —— 不是钥匙、余额、地址的毛病，重问一遍就好。
    static func cutOff(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.networkConnectionLost, .cancelled, .timedOut, .notConnectedToInternet,
                .backgroundSessionWasDisconnected].contains(error.code)
    }

    /// 真正发出去的那串对话：题目的来龙去脉**一直挂在第一句**前面。
    ///
    /// 上下文只占一份（不是每句重发一遍），但每一趟都得带着 —— 接口是无状态的，
    /// 每趟发的就是它看到的全部。原来只在问第一句的那一趟把题拼进去，`turns` 里存的
    /// 却是光秃秃的那句话，从第二句起题就丢了：问「三个错误选项都讲一下」，
    /// 它回「我这边看不到原题的选项」（用户 2026-10-17 在手机上撞到的）。
    static func outgoing(_ turns: [AIClient.Turn], context: String) -> [AIClient.Turn] {
        guard let first = turns.first, first.role == .user else { return turns }
        var sent = turns
        sent[0] = AIClient.Turn(role: .user, text: "\(context)\n\n我的问题：\(first.text)")
        return sent
    }

    // 默认口气在 `AIPrompts.swift` 的 `PromptSlot.tutor` 里，跟别的提示词放一块。

    /// 把一道题的来龙去脉写成一段话给模型。
    /// - Parameter uses: 这道书上的题用到的那几条知识点（`Library.usedAtoms`）。带上它，答疑能直接说「这题卡在奇偶函数乘积那条」。
    static func context(for question: Question, chose: String?, wasCorrect: Bool?, mistake: Mistake? = nil,
                        uses: [Atom] = []) -> String {
        var lines: [String] = []
        let place = [question.atom.subject, question.atom.chapter].filter { !$0.isEmpty }
        if !place.isEmpty { lines.append("课程：\(place.joined(separator: " · "))") }
        lines.append("知识点：\(question.atom.title)")
        if !question.atom.statement.isEmpty { lines.append("这个知识点说的是：\(question.atom.statement)") }

        lines.append("")
        lines.append("题（\(question.kind.label)）：\(question.item.payload.displayPrompt)")
        if case .choice(_, let options, let answerIndex) = question.item.payload {
            for (index, option) in options.enumerated() {
                let mark = index == answerIndex ? "（正确）" : ""
                lines.append("  \(index + 1). \(option)\(mark)")
            }
        }
        if case .judge(_, let isTrue, let correction) = question.item.payload {
            lines.append("  正确答案：\(isTrue ? "对" : "错")")
            if !isTrue { lines.append("  正确的说法是：\(correction)") }
        } else if !question.item.payload.answerText.isEmpty {
            lines.append("  正确答案：\(question.item.payload.answerText)")
        }
        if let chose { lines.append("  我选的是：\(chose)") }
        if let wasCorrect { lines.append("  我这次\(wasCorrect ? "答对了（但可能是蒙的）" : "答错了")") }
        // 他自己记的错因：有了它，答疑才能冲着他真正卡住的地方去（记混了就讲区别，审题错就指出看漏的字）。
        if let mistake, !mistake.isEmpty { lines.append("  我觉得自己错在：\(mistake.summary)") }
        if !question.item.note.isEmpty { lines.append("  书上的解析：\(question.item.note)") }

        if !uses.isEmpty {
            lines.append("")
            lines.append("这道题用到的知识点：")
            for atom in uses {
                lines.append("  · \(atom.title)" + (atom.statement.isEmpty ? "" : "：\(atom.statement)"))
            }
        }
        if !question.atom.points.isEmpty {
            lines.append("")
            lines.append("这个知识点的要点：")
            lines.append(contentsOf: question.atom.points.map { "  · \($0.text)" })
        }
        return lines.joined(separator: "\n")
    }
}
