import SwiftUI

/// 「练」。
///
/// 界面上**刻意没有**的东西：连击、粒子、计时、自动翻页、进度百分比。
/// 一旦有奖励快的信号，人就会为了快而猜，而猜是长期记忆的反面。
///
/// 界面上**必须有**的东西：答完之后摊开的那一屏 —— 标准答案、要点、
/// 解题步骤、出处。那一屏才是「练」真正起作用的地方，答题只是逼你先自己想一遍。
struct StudyView: View {
    @Environment(Library.self) private var library
    @Environment(AIStore.self) private var ai
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    let target: SessionTarget
    @Binding var path: [Route]

    @State private var session: StudySession?
    @State private var shown: Question?
    @State private var input = ""
    @State private var scratch = ""
    @State private var revealed = false
    @State private var outcome: Outcome?
    /// 刚才这一道写下的那条流水。错因记在它头上（`Mistake.logID`）。
    @State private var lastLog: ReviewLog?
    @State private var flagging = false
    /// 教辅原题选了第几个。答完之后要标出「你选的那个」。
    @State private var picked: Int?
    @State private var report: StudyReport?
    @State private var asking = false
    /// 这道题的「问一下」对话。收起那一栏不丢，翻到下一道才清（见 `TutorKeeper`）。
    @State private var tutors = TutorKeeper()
    @State private var reviewing = false
    @FocusState private var typing: Bool

    /// 屏幕窄到并排放不下「问一下」。
    ///
    /// Mac 上永远并排（**并排才看得见题**）；iPhone 上并排等于两边都只剩一条缝，
    /// 那种情况下盖上来反而对 —— 看不清题和看不见题，前者更糟。
    private var narrow: Bool {
        #if os(macOS)
        return false
        #else
        return widthClass == .compact
        #endif
    }

    var body: some View {
        ZStack {
            Palette.calmInk.ignoresSafeArea()
            if let report {
                StudySummaryView(report: report) { path.removeLast(path.count) }
            } else if let session, let question = shown {
                // 侧栏**贴在右边缘**，题目那半边整体往左让出同样宽度。
                //
                // 不用左右并排的排版：那种排法要两边协商宽度，而题目这半边
                // （底下三个大按钮、卡片的内边距）寸步不让，侧栏就被顶到窗口外面去了。
                // 贴边 + 让位是死的，谁也没得商量。
                stage(session, question)
                    .padding(.trailing, asking && !narrow ? TutorPanel.width : 0)
                    .overlay(alignment: .trailing) {
                        if asking, !narrow {
                            HStack(spacing: 0) {
                                Divider().overlay(Palette.hairline)
                                // 并排，不是盖在上面 —— 问它的每一句都是冲着这道题去的，
                                // 题被挡住就没法问下一句。
                                tutorPanel(question)
                            }
                            .frame(width: TutorPanel.width)
                            // 换一道题就重开一栏：上一道题的上下文对下一道毫无意义。
                            .id(question.id)
                            .transition(.move(edge: .trailing))
                        }
                }
                    // 窄屏（iPhone）并排放不下，只能盖上来。
                    // 看不清题比**看不见题**好一点点 —— 这是权衡，不是改主意。
                    .sheet(isPresented: Binding(get: { asking && narrow },
                                                set: { if !$0 { asking = false } })) {
                        tutorPanel(question)
                    }
            } else {
                ProgressView().tint(Palette.calmAccent)
            }
        }
        .sheet(isPresented: $reviewing) {
            session?.restartClock()      // 翻完回来重新计时，理由同刷那边
        } content: {
            ReviewSheet(mode: .study, past: session?.past ?? [])
        }
        .onAppear(perform: start)
    }

    /// 「问一下」那一栏。Mac 上贴在右边并排，窄屏上盖上来 —— 里面的东西是同一份。
    private func tutorPanel(_ question: Question) -> some View {
        TutorPanel(tutor: tutors.tutor(for: question.id) {
                       AITutor(provider: ai.provider, prompt: ai.tutorPrompt,
                               context: AITutor.context(for: question,
                                                        chose: input.trimmed.isEmpty ? nil : input,
                                                        wasCorrect: outcome.map { $0 == .right },
                                                        mistake: lastLog.flatMap { library.mistakes[$0.id] },
                                                        uses: library.usedAtoms(of: question.item)))
                   },
                   title: question.atom.title,
                   close: { withAnimation(.snappy(duration: 0.2)) { asking = false } })
    }

    private func stage(_ session: StudySession, _ question: Question) -> some View {
        VStack(spacing: 0) {
            topBar(session)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    context(question)
                    if let figure = question.item.figure { FigureView(name: figure, maxHeight: 360) }
                    FormulaText(text: question.item.payload.displayPrompt,
                                font: .system(size: 20, weight: .semibold), size: 20,
                                color: Palette.calmText, webColor: Palette.calmTextHex)
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(Palette.calmText)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)

                    if session.phase == .recap {
                        recapControls()
                    } else {
                        switch question.item.payload {
                        case .numeric(_, let answer, _):        numericControls(answer)
                        case .recall:                           recallControls()
                        case .free:                             freeControls()
                        // 选择和判断本来是刷的题型，出现在练里只有一个来源：**教辅原题**。
                        case .choice(_, let options, let index): choiceControls(options, index)
                        case .judge(_, let isTrue, _):          judgeControls(isTrue)
                        }
                    }

                    if revealed { answerPanel(question) }
                }
                .padding(24)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
            }
            if revealed { nextBar(session) }
        }
    }

    private func topBar(_ session: StudySession) -> some View {
        HStack {
            Button { finish() } label: {
                Image(systemName: "xmark").foregroundStyle(Palette.calmDim)
            }
            .buttonStyle(.plain)
            // 答完那一下 `answered` 已经加了一，这时候还停在这道题的解析上，号不能先跳。
            Text(session.phase == .recap ? "合上书复述"
                 : "第 \(outcome == nil ? session.answered + 1 : session.answered) / \(session.plannedCount) 题")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.calmDim)
            Spacer()
            if session.phase == .main {
                Button {
                    session.markForReview()
                } label: {
                    Label("想再看一次", systemImage: "bookmark")
                        .font(.caption)
                        .foregroundStyle(Palette.calmDim)
                }
                .buttonStyle(.plain)
            }
            if let item = shown?.item {
                FlagButton(item: item, open: $flagging).id(item.id)
            }
            // 回顾。练这边比刷值钱 —— 翻出来的是你自己写的那几段。
            Button {
                asking = false        // 窄屏上两层盖不住，开一个收一个
                reviewing = true
            } label: {
                Label("\(session.past.count)", systemImage: "clock.arrow.circlepath")
                    .font(.caption)
                    .foregroundStyle(session.past.isEmpty
                                     ? Palette.calmDim.opacity(0.5) : Palette.calmDim)
            }
            .buttonStyle(.plain)
            .disabled(session.past.isEmpty)
            .keyboardShortcut("y", modifiers: .command)
            .help("回顾这一轮答过的（⌘Y）")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(Palette.calmSurface.opacity(0.5))
    }

    private func context(_ question: Question) -> some View {
        HStack(spacing: 8) {
            Text(question.atom.chapter).foregroundStyle(Palette.calmDim)
            Text("·").foregroundStyle(Palette.calmDim.opacity(0.5))
            // 知识点的名字得摆出来：题面是按要点拼的，缺了它常常无从判断考的是什么
            Text(question.atom.title).foregroundStyle(Palette.calmDim)
            Text("·").foregroundStyle(Palette.calmDim.opacity(0.5))
            // 书上的「自由作答」是解答题（草稿纸上算），叫「自述」会让人以为要打一段话。
            Text(question.kind == .free && question.item.origin == .manual ? "解答" : question.kind.label)
                .foregroundStyle(Palette.calmAccent)
            if question.item.origin == .manual {
                Text("课本原题").foregroundStyle(Palette.gold)
            }
        }
        .font(.caption)
    }

    // MARK: 教辅原题（选择、判断）

    /// 课本 / 教辅原题就在这儿考，**不在刷里**。
    ///
    /// 原题是一次性的：作者写的干扰项和解析，值钱的正是第一次见到它那一下。
    /// 所以那一下安排在练里 —— 这边慢、能想、答完强制摊开解析，
    /// 而刷是「三秒一张、一轮见你三回」，用它烧掉一道好题太亏了。
    ///
    /// 界面上跟刷那边**故意不一样**：没有连击、没有粒子、点完不自动翻页。
    private func choiceControls(_ options: [String], _ answerIndex: Int) -> some View {
        VStack(spacing: 10) {
            ForEach(Array(options.enumerated()), id: \.offset) { pair in
                let isAnswer = revealed && pair.offset == answerIndex
                let isMiss = revealed && picked == pair.offset && pair.offset != answerIndex
                Button {
                    guard !revealed else { return }
                    picked = pair.offset
                    // 存进流水，也让「问一下」知道你选的是哪个 —— 好直接问「我选的为什么不对」
                    input = pair.element
                    submitTyped(correct: pair.offset == answerIndex)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text(String(UnicodeScalar(UInt8(65 + min(pair.offset, 25)))))
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isAnswer ? Palette.good : Palette.calmDim)
                        // 选项里有公式（教辅原题里常有），走跟题面同一条路
                        FormulaText(text: pair.element, font: .system(size: 15), size: 15,
                                    color: Palette.calmText, webColor: Palette.calmTextHex,
                                    interactive: false)
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(
                        isAnswer ? Palette.good.opacity(0.2)
                            : (isMiss ? Palette.bad.opacity(0.2) : Palette.calmSurface)))
                }
                .buttonStyle(.plain)
                .disabled(revealed)
            }
        }
    }

    private func judgeControls(_ isTrue: Bool) -> some View {
        HStack(spacing: 10) {
            ForEach([true, false], id: \.self) { side in
                let isAnswer = revealed && side == isTrue
                Button {
                    guard !revealed else { return }
                    input = side ? "对" : "错"
                    submitTyped(correct: side == isTrue)
                } label: {
                    Text(side ? "对" : "错")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(RoundedRectangle(cornerRadius: 12)
                            .fill(isAnswer ? Palette.good.opacity(0.2) : Palette.calmSurface))
                        .foregroundStyle(Palette.calmText)
                }
                .buttonStyle(.plain)
                .disabled(revealed)
            }
        }
    }

    // MARK: 计算

    private func numericControls(_ answer: NumericAnswer) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("草稿（不判分，只是逼你把步骤写出来）")
                    .font(.caption).foregroundStyle(Palette.calmDim)
                // iPad 上是块能用笔写的画布，Mac 上是打字框 —— 差别在 `ScratchPad` 里。
                ScratchPad(text: $scratch, placeholder: "先把步骤写出来，再填答案")
                    .disabled(revealed)
            }
            HStack(spacing: 10) {
                TextField("最终答案", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 18, design: .monospaced))
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmSurface))
                    .foregroundStyle(Palette.calmText)
                    .focused($typing)
                    .disabled(revealed)
                    .onSubmit { submitTyped(correct: answer.accepts(input)) }
                if !answer.unit.isEmpty {
                    Text(answer.unit).font(.system(size: 15)).foregroundStyle(Palette.calmDim)
                }
            }
            if !revealed {
                submitButton { submitTyped(correct: answer.accepts(input)) }
            }
            if revealed, outcome != .right, let hint = answer.hint(for: input) {
                Text(hint).font(.footnote).foregroundStyle(Palette.gold)
            }
        }
    }

    // MARK: 遮挡回忆（自评）

    private func recallControls() -> some View {
        Group {
            if !revealed {
                Button {
                    revealed = true
                } label: {
                    Text("想好了，看答案")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmAccent.opacity(0.9)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            } else if outcome == nil {
                selfGrade()
            }
        }
    }

    private func recapControls() -> some View {
        Group {
            if !revealed {
                Text("这道刚才没做出来。合上书，把它说一遍。")
                    .font(.footnote).foregroundStyle(Palette.calmDim)
                Button {
                    revealed = true
                } label: {
                    Text("说完了，对答案")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmSurface))
                        .foregroundStyle(Palette.calmText)
                }
                .buttonStyle(.plain)
            } else if outcome == nil {
                selfGrade()
            }
        }
    }

    /// 自评。写清楚「说不出来」也没有惩罚 —— 老实按才有意义。
    private func selfGrade() -> some View {
        HStack(spacing: 10) {
            Button { submitGraded(.wrong) } label: {
                gradeLabel("还说不出来", tint: Palette.bad)
            }
            .buttonStyle(.plain)
            Button { submitGraded(.right) } label: {
                gradeLabel("说出来了", tint: Palette.good)
            }
            .buttonStyle(.plain)
        }
    }

    private func gradeLabel(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 12).fill(tint.opacity(0.22)))
            .foregroundStyle(Palette.calmText)
    }

    // MARK: 书上的解答题（草稿纸上做，自己对答案）

    /// 书上的解答题：草稿纸上做，做好了点开看书上的答案，自己说做对了没有（用户 2026-10-17 拍的板）。
    ///
    /// 原来是「打字 → 对着要点逐条勾 → 按命中比例算」，在手机上两头不对：
    /// - 他在草稿纸上算、碎片时间刷，书不在手边 —— 打一遍推导没有意义；
    /// - 勾的「要点」是知识点的定义，不是这道题的答案（「求 sh x 的反函数」让你勾「有反函数要求……」），
    ///   而一大半书上的题挂的知识点**一条要点都没有**，没得勾，「按这个算」永远判没对，那些题永远升不了级。
    /// 对答案的依据是书上的答案和解析（看答案之后就摊在下面），三档由他自己按，按钮放在底栏（`paperGrade`）。
    private func freeControls() -> some View {
        Group {
            if !revealed {
                Text("在草稿纸上做，做好了点开对答案。")
                    .font(.footnote).foregroundStyle(Palette.calmDim)
                Button {
                    revealed = true
                } label: {
                    Text("做好了，看答案")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmAccent.opacity(0.9)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 对完答案按的那三档。摆在底栏而不是题下面：答案和解析摊在下面，看完不用再往回翻。
    private func paperGrade() -> some View {
        VStack(spacing: 8) {
            Text("对着书上的答案，算哪一档？")
                .font(.caption).foregroundStyle(Palette.calmDim)
            HStack(spacing: 10) {
                Button { submitGraded(.wrong) } label: { gradeLabel("没做出来", tint: Palette.bad) }
                    .buttonStyle(.plain)
                Button { submitGraded(.half) } label: { gradeLabel("半对", tint: Palette.gold) }
                    .buttonStyle(.plain)
                Button { submitGraded(.right) } label: { gradeLabel("做对了", tint: Palette.good) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func submitButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(narrow ? "提交" : "提交（⌘↩）")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmAccent.opacity(0.9)))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: .command)
    }

    // MARK: 答完之后摊开的那一屏

    private func answerPanel(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider().overlay(Palette.calmDim.opacity(0.3))

            if let outcome {
                Text(verdictText(outcome))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(outcome == .right ? Palette.good : (outcome == .half ? Palette.gold : Palette.bad))
            }

            if !question.item.payload.answerText.isEmpty {
                labeled("标准答案", question.item.payload.answerText, size: 17, weight: .semibold)
            }
            if case .numeric(_, _, let solution) = question.item.payload, !solution.isEmpty {
                labeled("怎么算的", solution)
            }
            // 教辅自己写的解析。原题归练之后，这一段才是这一屏最值钱的东西。
            // 开头那个「B。」在这儿是废话（答案就在上面一行），剥掉再比 ——
            // 导进来的原题里，解析和知识点陈述常常就差这两个字符，一样的话摆两遍。
            let note = PromptText.stripAnswerLetter(question.item.note)
            if !note.isEmpty, note != question.atom.statement {
                labeled("解析", note)
            }
            if !question.atom.statement.isEmpty {
                labeled("这个知识点", question.atom.statement)
            }
            if !question.atom.points.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("要点").font(.caption).foregroundStyle(Palette.calmDim)
                    ForEach(question.atom.points) { point in
                        FormulaText(text: "· " + point.text, font: .system(size: 13), size: 13,
                                    color: Palette.calmDim, webColor: Palette.calmDimHex)
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.calmText.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let formula = question.atom.formula, !formula.symbols.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("符号").font(.caption).foregroundStyle(Palette.calmDim)
                    ForEach(formula.symbols) { symbol in
                        Text("\(symbol.symbol) — \(symbol.meaning)\(symbol.unit.isEmpty ? "" : "（\(symbol.unit)）")")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Palette.calmText.opacity(0.85))
                    }
                }
            }
            // 「简单」（用户 2026-10-17 要的）：做对了、觉得这道已经会了，以后先不出，等他手动放回来。
            // 标的是这一道书上的题（练的进度本来就是一道一道记的）。点错了能当场撤销。
            if outcome == .right, question.item.origin == .manual {
                let on = library.item(question.item.id, of: question.item.atomID)?.easyAt != nil
                Button {
                    library.setEasy(question.item, !on)
                } label: {
                    Label(on ? "已标成简单，以后先不出（点一下撤销）" : "这道简单，以后先不出",
                          systemImage: on ? "checkmark.circle.fill" : "checkmark.circle")
                        .font(.footnote)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.calmAccent)
            }
            // 这题用到了哪几条知识点（书上的题标过的话）。做错了，点一下就能翻回去看那条定义。
            UsesRow(atoms: library.usedAtoms(of: question.item))
            // 答错、半对才问错因。摆在解析**下面**：看完解析才知道自己到底错在哪 ——
            // 没看解析之前，「完全不会」和「记混了」常常分不清。
            if let outcome, outcome != .right, let log = lastLog {
                MistakePicker(initial: library.mistakes[log.id]
                                ?? Mistake(logID: log.id, atomID: log.atomID, itemID: log.itemID),
                              tint: Palette.calmAccent) { library.record($0) }
                    .id(log.id)
            }
            HStack(spacing: 10) {
                if !question.atom.source.label.isEmpty {
                    Text("出处：\(question.atom.source.label)")
                        .font(.caption2)
                        .foregroundStyle(Palette.calmDim)
                }
                Spacer()
                // 跟「刷」那边同一条规矩：答完才给问。
                // 练这边尤其重要 —— 算不出来的时候最想直接问，而那正是最该自己先扛一下的时候。
                if ai.provider.isUsable {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { asking.toggle() }
                    } label: {
                        Label(asking ? "收起" : "问一下",
                              systemImage: "bubble.left.and.text.bubble.right")
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    private func labeled(_ title: String, _ body: String, size: CGFloat = 14, weight: Font.Weight = .regular) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Palette.calmDim)
            // 标准答案、怎么算的、这个知识点全走这儿，一处接上公式就全接上了
            FormulaText(text: body, font: .system(size: size, weight: weight), size: size,
                        color: Palette.calmText, webColor: Palette.calmTextHex)
        }
    }

    private func verdictText(_ outcome: Outcome) -> String {
        switch outcome {
        case .right: return "对了"
        case .half: return "半对 —— 不升档，明天再来一次"
        case .wrong: return "没对。本轮结束时会让你合上书再说一遍"
        case .skipped: return "跳过了，算不会"
        }
    }

    private func nextBar(_ session: StudySession) -> some View {
        Group {
            if outcome == nil, session.phase == .main, case .free = shown?.item.payload {
                paperGrade()
            } else if outcome != nil {
                Button { advance() } label: {
                    Text(session.phase == .recap && session.recapQueue.count <= 1 ? "结束" : "下一题")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmAccent))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: .command)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
            }
        }
        .background(Palette.calmSurface.opacity(0.5))
    }

    // MARK: 流程

    private func start() {
        guard session == nil else { return }
        let made: StudySession
        if let picked = target.itemIDs {
            made = StudySession(title: target.title, questions: library.redoQuestions(picked),
                                source: library, isCram: target.isCram)
        } else {
            made = StudySession(title: target.title, atoms: SessionView.atoms(target, from: library),
                                source: library, isCram: target.isCram)
        }
        session = made
        shown = made.current
        if made.isFinished { report = made.report() }
    }

    private func submitTyped(correct: Bool) {
        guard !revealed else { return }
        send(correct ? .right : .wrong, answer: input, scratch: scratch.isEmpty ? nil : scratch)
        revealed = true
    }

    private func submitGraded(_ result: Outcome) {
        send(result, answer: nil, scratch: nil)
    }

    private func send(_ result: Outcome, answer: String?, scratch: String?, pointHits: [String: Bool]? = nil) {
        guard let session else { return }
        outcome = result
        if let verdict = session.submit(result, answer: answer, scratch: scratch, pointHits: pointHits) {
            library.apply(verdict)
            lastLog = verdict.log
        }
    }

    private func advance() {
        // 翻页收起问答栏：下一道还没做，那一栏的上下文里带着答案。
        asking = false
        tutors.reset()
        guard let session else { return }
        input = ""
        scratch = ""
        picked = nil
        revealed = false
        outcome = nil
        lastLog = nil
        if session.isFinished {
            finish()
        } else {
            shown = session.current
        }
    }

    private func finish() {
        guard let session else { path.removeLast(path.count); return }
        library.saveNow()
        if session.answered == 0 {
            path.removeLast(path.count)
        } else {
            report = session.report()
        }
    }
}
