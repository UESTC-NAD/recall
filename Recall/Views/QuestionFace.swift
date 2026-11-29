import SwiftUI

/// 一道题「摆在眼前」的那个样子：题面、选项／对错、正确答案。**按不动。**
///
/// **两处共用，所以只留一份**：回顾（`ReviewSheet` 里的 `ReviewCard`）
/// 和待审（`PendingCard`）。用户提的原话是
/// 「我希望我审核题目的页面和刷题页面一样，只不过没有答题选项」——
/// 抄一份过去迟早长歪，而摆位差一点，审的时候就看不出这道题出得烂。
/// 「这道题出得烂」这件事，只有摆成做题时那个样子才看得出来。
///
/// 这儿**一个能动进度的控件都没有**，跟回顾那条规矩一样。
struct QuestionFace: View {
    let payload: ItemPayload
    let mode: Mode
    /// 当时按的那个（选项原文 / 「对」/「错」/ 写下的那段）。
    /// **待审那边传 nil** —— 那道题还没人做过，不该冒出「你选的」。
    var chose: String? = nil
    /// 当时的草稿（计算题那一栏）。待审同样是 nil。
    var scratch: String? = nil
    /// 题面用多大字。待审那一屏一次摆好几道，比回顾小一号才排得开。
    var promptSize: CGFloat = 20
    /// 原题配的图（`Item.figure`），摆在题面上方 —— 跟练里做题时一个位置。
    var figure: String? = nil

    private var ink: FaceInk { FaceInk(mode: mode) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let figure { FigureView(name: figure) }
            FormulaText(text: payload.displayPrompt,
                        font: .system(size: promptSize, weight: .semibold), size: promptSize,
                        color: ink.text, webColor: ink.textHex, interactive: false)
            answers
        }
    }

    /// 当时面对的那几个按钮，原样摆着，只是按不动了。
    @ViewBuilder
    private var answers: some View {
        switch payload {
        case .choice(_, let options, let answerIndex):
            VStack(spacing: 8) {
                ForEach(Array(options.enumerated()), id: \.offset) { pair in
                    option(pair.element,
                           letter: String(UnicodeScalar(UInt8(65 + min(pair.offset, 25)))),
                           isAnswer: pair.offset == answerIndex,
                           isMine: chose == pair.element)
                }
            }
        case .judge(_, let isTrue, _):
            HStack(spacing: 10) {
                judge("对", value: true, truth: isTrue)
                judge("错", value: false, truth: isTrue)
            }
        default:
            // 计算、遮挡回忆、自述：写下的那段才是「你的答案」
            VStack(alignment: .leading, spacing: 10) {
                if let chose, !chose.isEmpty {
                    LabeledBlock("你当时写的", chose, color: ink.text, mode: mode)
                }
                if let scratch, !scratch.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("草稿").font(.caption).foregroundStyle(Palette.textFaint)
                        Text(scratch)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(ink.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !payload.answerText.isEmpty {
                    LabeledBlock("标准答案", payload.answerText, color: Palette.good, mode: mode)
                }
            }
        }
    }

    private func option(_ text: String, letter: String, isAnswer: Bool, isMine: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(letter)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(isAnswer ? Palette.good : Palette.textFaint)
            FormulaText(text: text, font: .system(size: 15), size: 15,
                        color: isAnswer ? Palette.good : ink.dim, webColor: ink.dimHex,
                        interactive: false)
            Spacer(minLength: 0)
            // 「正确答案」和「我选的」是两个记号，**不能合成一个** ——
            // 合了就分不出「我选对了」和「正确答案在这儿」。
            if isMine {
                Text(isAnswer ? "你选的 ✓" : "你选的")
                    .font(.caption2.bold())
                    .foregroundStyle(isAnswer ? Palette.good : Palette.bad)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(
            isAnswer ? Palette.good.opacity(0.18)
                : (isMine ? Palette.bad.opacity(0.18) : Palette.surface)))
    }

    private func judge(_ label: String, value: Bool, truth: Bool) -> some View {
        let isAnswer = value == truth
        let isMine = chose == label
        return VStack(spacing: 3) {
            Text(label).font(.system(size: 17, weight: .bold)).foregroundStyle(ink.text)
            if isMine {
                Text(isAnswer ? "你按的 ✓" : "你按的")
                    .font(.caption2.bold())
                    .foregroundStyle(isAnswer ? Palette.good : Palette.bad)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: 12).fill(
            isAnswer ? Palette.good.opacity(0.18)
                : (isMine ? Palette.bad.opacity(0.18) : Palette.surface)))
    }
}

/// 答完摊开的那一屏：解析、这个知识点、要点、出处。
///
/// 跟 `QuestionFace` 一样两处共用。
struct ExplanationBlock: View {
    let atom: Atom
    let note: String
    let mode: Mode
    /// 自述题当时算你说到了哪几条。待审那边没有，传 nil。
    var hits: [String: Bool]? = nil

    private var ink: FaceInk { FaceInk(mode: mode) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider().overlay(Palette.hairline)
            let clean = PromptText.stripAnswerLetter(note)
            if !clean.isEmpty, clean != atom.statement {
                LabeledBlock("解析", clean, color: ink.dim, mode: mode)
            }
            if !atom.statement.isEmpty {
                LabeledBlock("这个知识点", atom.statement, color: ink.dim, mode: mode)
            }
            if let hits, !hits.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("要点（勾上的是当时算你说到了的）")
                        .font(.caption).foregroundStyle(Palette.textFaint)
                    ForEach(atom.points.filter { hits[$0.id.uuidString] != nil }) { point in
                        let hit = hits[point.id.uuidString] == true
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: hit ? "checkmark.square.fill" : "square")
                                .font(.caption)
                                .foregroundStyle(hit ? Palette.good : Palette.textFaint)
                            FormulaText(text: point.text, font: .system(size: 13), size: 13,
                                        color: ink.dim, webColor: ink.dimHex, interactive: false)
                            Spacer(minLength: 0)
                        }
                    }
                }
            } else if !atom.points.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("要点").font(.caption).foregroundStyle(Palette.textFaint)
                    ForEach(atom.points) { point in
                        FormulaText(text: "· " + point.text, font: .system(size: 13), size: 13,
                                    color: ink.dim, webColor: ink.dimHex, interactive: false)
                    }
                }
            }
            if !atom.source.label.isEmpty {
                Text("出处：\(atom.source.label)")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
            }
        }
    }
}

/// 一小段带标题的正文（解析、标准答案那种）。公式走 `FormulaText`，该排版的排版。
struct LabeledBlock: View {
    let title: String
    let body_: String
    let color: Color
    let mode: Mode

    init(_ title: String, _ body: String, color: Color, mode: Mode) {
        self.title = title
        self.body_ = body
        self.color = color
        self.mode = mode
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Palette.textFaint)
            FormulaText(text: body_, font: .system(size: 14), size: 14,
                        color: color, webColor: FaceInk(mode: mode).dimHex, interactive: false)
        }
    }
}

/// 两条模式的墨色。**回顾和待审都从这儿取**，别各写各的 ——
/// 网页里的公式认不了 SwiftUI 的 `Color`，两套颜色分开写是没办法的事
/// （见 CLAUDE.md「公式：两条路」），但至少只分开这一处。
struct FaceInk {
    let mode: Mode
    var text: Color { mode == .drill ? Palette.text : Palette.calmText }
    var dim: Color { mode == .drill ? Palette.textDim : Palette.calmDim }
    var textHex: String { mode == .drill ? Palette.textHex : Palette.calmTextHex }
    var dimHex: String { mode == .drill ? Palette.textDimHex : Palette.calmDimHex }
}
