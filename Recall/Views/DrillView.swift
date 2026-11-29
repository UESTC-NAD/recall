import SwiftUI

/// 「刷」。
///
/// 每道题两步：先答（判断/选择），再**自己给这次的记忆打个档**
/// —— 不认识 / 模糊 / 认识。
///
/// 为什么非要多这一步：艾宾浩斯的间隔全靠反馈质量。蒙对的和真会的，
/// 如果都记成「对」，下次会被排到同一天，那条曲线就白用了。
/// 你自己知道刚才是不是蒙的，程序不知道。
///
/// 答对只给一行正确答案就走，答错才摊开解析 —— 「对的快、错的停」这个不对称保留。
struct DrillView: View {
    @Environment(Library.self) private var library
    @Environment(AIStore.self) private var ai
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var widthClass
    #endif
    let target: SessionTarget
    @Binding var path: [Route]
    /// 成绩单上的「再学一组」：交给外面那层原地换成下一组（`SessionView.next`）。
    var next: (SessionTarget) -> Void = { _ in }

    @State private var session: DrillSession?
    @State private var shown: Question?
    @State private var picked: Int?
    @State private var answered = false
    @State private var correct = false
    @State private var burst: Burst?
    @State private var shake: CGFloat = 0
    @State private var report: DrillReport?
    @State private var asking = false
    /// 这道题的「问一下」对话。收起那一栏不丢，翻到下一道才清（见 `TutorKeeper`）。
    @State private var tutors = TutorKeeper()
    @State private var reviewing = false
    /// 这道题的对错**只有你自己知道**（遮挡回忆、自述）。
    ///
    /// 判断题和选择题按下去当场就知道对错，三档里的「认识」在答错时要置灰；
    /// 可这两种题没有客观对错 —— 你想没想起来，只有你清楚。置灰就等于不让你说实话。
    @State private var selfGraded = false
    /// 自述题打的那段字。它只是逼你先自己说一遍，不存 —— 存它要么转写、
    /// 要么塞进只追加的流水，两条路在「还没做的」里都权衡过。
    @State private var said = ""
    /// 刷里答错时记的错因。**不弹出来**（用户拍的板：刷是三秒一张的节奏），想记才点角上那个按钮。
    /// 这时候作答还没落库（要等你按档），所以先攒着，按档那一下再记到那条流水头上。
    @State private var draftMistake: Mistake?
    @State private var notingMistake = false
    /// 「这题出得不好」那个小框开着。开着的时候 1/2/3、空格、回车一个不接。
    @State private var flagging = false
    /// 单词闪卡：翻过来之前按的那一档（扇贝的刷法：先说认不认识，再看释义）。
    @State private var wordGrade: Grade?
    /// 单词闪卡：点过「提示一下」（看了例句）。看过提示再说「认识」只算模糊，跟扇贝一样。
    @State private var hinted = false
    /// 出词就读一遍（设置里的开关，默认开）。
    @AppStorage("wordAutoSpeak") private var autoSpeak = true

    /// 眼前这张是单词闪卡。
    private var isWordCard: Bool { shown?.atom.kind == .word && shown?.kind == .recall }

    /// 这一道要不要安静下来：自述题要打字要想，放粒子、续连击等于催你快 ——
    /// 而催快就是催猜，猜是长期记忆的反面。
    private var quietQuestion: Bool { shown?.kind == .free }

    /// 这一屏上有没有别的东西正开着。开着就别抢键盘。
    ///
    /// 回顾也算：那一层盖在上面的时候，1/2/3、空格、回车一个都不能接 ——
    /// 不然你在翻历史，底下已经替你打了分、翻了页。
    private var typing: Bool { asking || reviewing || notingMistake || flagging || (shown?.kind == .free && !answered) }

    /// 答完之后默认落在哪一档：答对是「认识」，答错是「不认识」。回车就按它。
    private var defaultGrade: Grade { wordGrade ?? (correct ? .known : .unknown) }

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

    /// 键盘提示（选项前的 1234、对错下面的 Y N、「回车 = 认识」）只在有键盘的地方摆。
    /// 手机上没键盘，那几个字只占地方，还让人以为是题目的一部分。
    private var showsKeys: Bool { !narrow }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            AuroraBackground(tint: Palette.combo(session?.combo ?? 0),
                             intensity: correct && answered ? 1 : 0)
                .ignoresSafeArea()
            BurstLayer(burst: burst).ignoresSafeArea().allowsHitTesting(false)

            if let report {
                DrillSummaryView(report: report, more: moreAfterReport) { path.removeLast(path.count) }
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
                ProgressView().tint(Palette.violet)
            }
        }
        .focusable()
        #if os(macOS)
        .focusEffectDisabled()
        #endif
        // 有输入框盖在上面的时候，这些键**一律不接** ——
        // 「问一下」的输入框是浮在这一屏之上的，你在里面敲空格，
        // 底下这层照样收得到，等于替你按了「默认档」还翻了页。
        // 键盘快捷键抢在文本框前面，是这类界面最容易踩的坑。
        .onKeyPress { press in typing ? .ignored : handleKey(press.characters) }
        .onKeyPress(.return) { guard !typing else { return .ignored }
                               gradeDefaultIfWaiting(); return .handled }
        .onKeyPress(.space) { guard !typing else { return .ignored }
                              gradeDefaultIfWaiting(); return .handled }
        .onKeyPress(.escape) { guard !typing else { return .ignored }
                               finish(); return .handled }
        .sheet(isPresented: $reviewing) {
            // 翻完回来把计时重新起头：翻两分钟历史，这张卡的用时就废了
            session?.restartClock()
        } content: {
            ReviewSheet(mode: .drill, past: session?.past ?? [])
        }
        .onAppear(perform: start)
        .task(id: shown?.id) {
            if autoSpeak, isWordCard, let word = shown?.atom.title { Speech.say(word) }
        }
    }

    // MARK: 一张卡

    /// 「问一下」那一栏。Mac 上贴在右边并排，窄屏上盖上来 —— 里面的东西是同一份。
    private func tutorPanel(_ question: Question) -> some View {
        TutorPanel(tutor: tutors.tutor(for: question.id) {
                       AITutor(provider: ai.provider, prompt: ai.tutorPrompt,
                               context: AITutor.context(for: question,
                                                        chose: chosenText(question),
                                                        wasCorrect: correct,
                                                        mistake: draftMistake))
                   },
                   title: question.atom.title,
                   close: { withAnimation(.snappy(duration: 0.2)) { asking = false } })
    }

    private func stage(_ session: DrillSession, _ question: Question) -> some View {
        VStack(spacing: 0) {
            topBar(session)
            Spacer(minLength: 12)

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    Text(question.atom.chapter)
                    // **知识点的名字要摆出来。** 判断题的题面是按要点拼的，
                    // 「将根式展开为 x+(a+b+c)/2+o(1)」单独拎出来没交代哪个根式 ——
                    // 人根本无从判断。名字只说「考的是什么」，不泄露对错。
                    //
                    // **出题老师写的题不摆**（用户说的：标题一行小字、题面一行大字，
                    // 分在两处、字号不一，读着吃力）。那种题自己把话说全了，不靠名字交代。
                    // 单词也不摆：每道题的题面里都有这个词（规矩里要求的），再摆一遍就是重复。
                    if question.item.origin != .ai, question.atom.kind != .word {
                        Text("·")
                        Text(RichText.line(question.atom.title)).foregroundStyle(Palette.textDim)
                    }
                    // 模型补的要说一声：刷到一条陌生的，他得知道这不是自己标漏了。
                    if question.atom.basis == .supplement {
                        Text("补充的").foregroundStyle(Palette.gold)
                    }
                    if question.atom.kind != .word {
                        Text("·")
                        Text(question.kind.label)
                    }
                    // 单词：音标和喇叭摆在这一行，不另起一行大字 —— 题面里本来就有这个词，
                    // 再摆一遍就是他嫌过的「标题一处、题面一处」。
                    if question.atom.kind == .word {
                        Text("·")
                        SpeakButton(word: question.atom.title, phonetic: question.atom.phonetic)
                    }
                    if session.passesLeft(question.atom.id) > 1 {
                        Text("新学").foregroundStyle(Palette.gold)
                    }
                }
                .font(.caption)
                .foregroundStyle(Palette.textFaint)

                if isWordCard {
                    wordFace(question)
                } else {
                FormulaText(text: question.item.payload.displayPrompt,
                            font: .system(size: 22, weight: .semibold, design: .rounded),
                            size: 22)

                switch question.item.payload {
                case .judge(_, let isTrue, _):
                    judgeButtons(truth: isTrue)
                case .choice(_, let options, let answerIndex):
                    choiceButtons(options: options, answerIndex: answerIndex)
                case .recall:
                    recallButton()
                case .free:
                    freeBox()
                case .numeric:
                    // 计算题不在刷的阶梯里（考的是算不是记），真撞上了也别白屏。
                    Text("这道题不该出现在刷里").foregroundStyle(Palette.bad)
                }
                }

                if answered {
                    answerPanel(question)
                }
            }
            .padding(22)
            .glassCard(radius: 24)
            .modifier(ShakeEffect(animatableData: shake))
            .padding(.horizontal, 20)
            .frame(maxWidth: 720)

            Spacer(minLength: 12)
            bottomBar()
        }
        .frame(maxWidth: .infinity)
    }

    private func topBar(_ session: DrillSession) -> some View {
        VStack(spacing: 8) {
            HStack {
                Button { finish() } label: {
                    Image(systemName: "xmark").foregroundStyle(Palette.textDim)
                }
                .buttonStyle(.plain)
                Text("还剩 \(session.remaining)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Palette.textDim)
                Spacer()
                if session.combo > 0 { ComboBadge(combo: session.combo) }
                if let item = shown?.item {
                    FlagButton(item: item, open: $flagging).id(item.id)
                }
                reviewButton(session.past.count)
            }
            DrillProgressBar(value: session.progress, tint: Palette.combo(session.combo))
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    /// 回顾。**一道都还没答的时候是灰的** —— 按了弹出一片空白比灰着更莫名其妙。
    private func reviewButton(_ count: Int) -> some View {
        Button {
            // 窄屏上「问一下」也是盖上来的，两层叠不了，开一个就收另一个
            asking = false
            reviewing = true
        } label: {
            Label("\(count)", systemImage: "clock.arrow.circlepath")
                .font(.caption)
                .foregroundStyle(count == 0 ? Palette.textFaint.opacity(0.5) : Palette.textDim)
        }
        .buttonStyle(.plain)
        .disabled(count == 0)
        .keyboardShortcut("y", modifiers: .command)
        .help("回顾这一轮答过的（⌘Y）")
    }

    private func bottomBar() -> some View {
        Group {
            if isWordCard {
                wordBar()
            } else if answered {
                VStack(spacing: 8) {
                    Text(selfGraded ? "刚才想起来了吗？" : "刚才这一下，算哪一档？")
                        .font(.caption)
                        .foregroundStyle(Palette.textFaint)
                    HStack(spacing: 10) {
                        gradeButton(.unknown, key: "1", tint: Palette.bad)
                        gradeButton(.fuzzy, key: "2", tint: Palette.gold)
                        gradeButton(.known, key: "3", tint: Palette.good)
                    }
                    HStack(spacing: 14) {
                        if showsKeys { Text("回车 = \(defaultGrade.label)") }
                        // 只有判断、选择答错才有：回忆、自述按「不认识」是没想起来，不是做错了一道题。
                        if !correct, !selfGraded, let question = shown {
                            Button {
                                notingMistake = true
                            } label: {
                                Text(draftMistake?.isEmpty == false ? "错因：\(draftMistake!.summary)" : "记错因")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Palette.violet)
                            .popover(isPresented: $notingMistake) {
                                MistakePicker(initial: draftMistake
                                                ?? Mistake(logID: UUID(), atomID: question.atom.id, itemID: question.item.id)) {
                                    draftMistake = $0
                                }
                                .padding(16)
                                .frame(width: narrow ? 330 : 380)
                                // iPhone 上 popover 默认会变成一整屏、还没有关的按钮（只能往下拽）。
                                // 选完点外面就收起，跟 Mac 上一样。
                                .presentationCompactAdaptation(.popover)
                            }
                        }
                        // 「简单」（用户 2026-10-17 要的）：觉得已经掌握了，以后先不出，等他手动放回来。
                        // 一下就够：标上、按「认识」、翻页 —— 碎片时间刷，多按一下都嫌慢。
                        // 答错了不给（刚答错说简单是自相矛盾）；首页「简单题」那一页能放回来。
                        if correct || selfGraded, let question = shown, let session {
                            Button {
                                library.setEasy(question.atom.id, true)
                                session.setEasy(question.atom.id, true)
                                grade(.known)
                            } label: {
                                Text("简单，以后先不出").font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Palette.violet)
                        }
                    }
                    .font(.caption2)
                    .foregroundStyle(Palette.textFaint.opacity(0.7))
                }
                .padding(.horizontal, 20)
            } else {
                Button {
                    giveUp()
                } label: {
                    Text("不会")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.textFaint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 18)
    }

    private func gradeButton(_ value: Grade, key: String, tint: Color) -> some View {
        // 答错了就不给按「认识」—— 客观上没答对还说自己认识，
        // 等于往调度器里灌假数据，下次它会把这个知识点排到很久以后。
        // 答错了就不给按「认识」—— 客观上没答对还说自己认识，
        // 等于往调度器里灌假数据。但**自己评的那两种题没有客观对错**
        // （遮挡回忆、自述），那儿置灰等于不让你说实话。
        let blocked = (value == .known && !correct && !selfGraded)
        let isDefault = (value == defaultGrade)
        return Button {
            grade(value)
        } label: {
            VStack(spacing: 3) {
                Text(value.label)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                if showsKeys {
                    Text(key)
                        .font(.caption2)
                        .opacity(0.5)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(tint.opacity(isDefault ? 0.34 : 0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isDefault ? tint : .clear, lineWidth: 1.5)
            )
            .foregroundStyle(Palette.text)
        }
        .buttonStyle(.plain)
        .disabled(blocked)
        .opacity(blocked ? 0.3 : 1)
    }

    // MARK: 判断题

    private func judgeButtons(truth: Bool) -> some View {
        HStack(spacing: 12) {
            judgeButton(label: "对", key: "Y", value: true, truth: truth)
            judgeButton(label: "错", key: "N", value: false, truth: truth)
        }
    }

    private func judgeButton(label: String, key: String, value: Bool, truth: Bool) -> some View {
        Button {
            answer(value == truth)
        } label: {
            VStack(spacing: 2) {
                Text(label).font(.system(size: 20, weight: .heavy, design: .rounded))
                if showsKeys { Text(key).font(.caption2).opacity(0.55) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 16).fill(judgeFill(value: value, truth: truth)))
            .foregroundStyle(Palette.text)
        }
        .buttonStyle(.plain)
        .disabled(answered)
    }

    private func judgeFill(value: Bool, truth: Bool) -> Color {
        guard answered else { return Palette.surfaceStrong }
        if value == truth { return Palette.good.opacity(0.35) }
        return Palette.bad.opacity(0.28)
    }

    // MARK: 选择题

    private func choiceButtons(options: [String], answerIndex: Int) -> some View {
        VStack(spacing: 9) {
            ForEach(options.indices, id: \.self) { index in
                Button {
                    picked = index
                    answer(index == answerIndex)
                } label: {
                    HStack(spacing: 10) {
                        if showsKeys {
                            Text("\(index + 1)")
                                .font(.system(size: 12, weight: .heavy, design: .rounded))
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Color.white.opacity(0.14)))
                        }
                        FormulaText(text: options[index], font: .system(size: 16),
                                    size: 16, interactive: false)
                            .font(.system(size: 15, weight: .medium))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14).fill(optionFill(index, answerIndex)))
                    .foregroundStyle(Palette.text)
                }
                .buttonStyle(.plain)
                .disabled(answered)
            }
        }
    }

    private func optionFill(_ index: Int, _ answerIndex: Int) -> Color {
        guard answered else { return Palette.surface }
        if index == answerIndex { return Palette.good.opacity(0.32) }
        if index == picked { return Palette.bad.opacity(0.28) }
        return Palette.surface
    }

    // MARK: 答完摊在眼前的东西

    /// **答对答错给的是同一份解析。**
    ///
    /// 因为你可能是蒙对的 —— 而蒙对的时候恰恰最需要看一眼为什么。
    /// 何况下一步就要你自己按「认识 / 模糊 / 不认识」，
    /// 不把解析摆出来，你没法判断刚才那一下到底算哪一档。
    private func answerPanel(_ question: Question) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if question.atom.kind == .word {
                // 单词翻过来是常用释义 + 搭配 + 例句（释义照牛津抄）。不写「答案：」—— 这不是一道题。
                // 能拖着选中一个词去查（手机上普通文字选不了，见 `SelectableText`）。
                SelectableText(text: question.atom.statement)
            } else if case .judge(_, _, let correction) = question.item.payload {
                FormulaText(text: "正确的说法：" + correction,
                            font: .system(size: 14, weight: .semibold),
                            size: 14, color: Palette.good, webColor: "#2bdf8c")
            } else if !question.item.payload.answerText.isEmpty {
                FormulaText(text: "答案：" + question.item.payload.answerText,
                            font: .system(size: 14, weight: .semibold),
                            size: 14, color: Palette.good, webColor: "#2bdf8c")
            }
            // 自述题的「答案」就是那几条要点，摊开来自己对一遍。
            if case .free(_, let pointIDs) = question.item.payload {
                let points = question.atom.points.filter { pointIDs.isEmpty || pointIDs.contains($0.id) }
                VStack(alignment: .leading, spacing: 6) {
                    Text("对着这几条，看自己说漏了什么")
                        .font(.caption).foregroundStyle(Palette.textFaint)
                    ForEach(points) { point in
                        HStack(alignment: .top, spacing: 8) {
                            Text("·").foregroundStyle(Palette.textFaint)
                            FormulaText(text: point.text, font: .system(size: 14), size: 14,
                                        color: Palette.text, webColor: Palette.textHex)
                        }
                    }
                }
            }
            if !question.item.note.isEmpty {
                FormulaText(text: question.item.note, font: .system(size: 13), size: 13,
                            color: Palette.textDim, webColor: Palette.textDimHex)
            }
            HStack(spacing: 10) {
                // 单词：背面只有常用释义，全的去系统词典里看（他要的）。
                if question.atom.kind == .word {
                    DictionaryLink(word: question.atom.title)
                }
                if question.atom.recognition.seen > 0, library.hasBookQuestions(question.atom) {
                    Text("按「不认识」会把它排进「练」的队首")
                        .font(.caption2)
                        .foregroundStyle(Palette.gold)
                }
                Spacer()
                // 只在答完之后才给这个按钮 —— 答题之前问等于抄答案，
                // 那一下的记忆效果就没了，而这个 App 全部的价值就在那一下。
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
        .padding(.top, 4)
    }

    /// **遮挡回忆**：先想，再翻答案，自己评。
    ///
    /// 它跟刷的节奏天然合拍 —— 还是一张卡片，还是那三个按钮，
    /// 只是这回答案藏在背面，得你自己先把它想出来。
    private func recallButton() -> some View {
        Group {
            if !answered {
                Button { reveal() } label: {
                    Text("想好了，看答案")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Palette.violet.opacity(0.85)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// **自述**：阶梯最高一档，用自己的话把这条说一遍。
    ///
    /// 这是刷里唯一要打字的题型。一个知识点要复习七八次、跨一个多月才走得到这一档，
    /// 一轮里最多撞上一两道 —— 所以它不破坏节奏。但撞上的那一道**不放粒子、不续连击**
    /// （见 `grade(_:)`）：慢下来的那一道，界面也得跟着安静。
    private func freeBox() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !answered {
                TextEditor(text: $said)
                    .font(.system(size: 15))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .frame(minHeight: 110)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Palette.surface))
                    .foregroundStyle(Palette.text)
                Text("打字只是逼你先自己说一遍，**这段字不存**。说完按下面看要点，自己对一遍。")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
                Button { reveal() } label: {
                    Text("说完了，看要点")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Palette.violet.opacity(0.85)))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            } else if !said.isEmpty {
                Text(said)
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.textDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Palette.surface))
            }
        }
    }

    // MARK: 单词闪卡（扇贝那样刷）

    /// 正面：只有这个词，大字。点过「提示一下」才多一句英文例句。
    private func wordFace(_ question: Question) -> some View {
        // 词和提示的例句居中摆（他要的，跟扇贝一样）；翻过来的释义照旧靠左，几行字居中反而难读。
        VStack(alignment: .center, spacing: 12) {
            Text(question.atom.title)
                .font(.system(size: 36, weight: .bold, design: .rounded))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            if hinted, !question.atom.example.isEmpty {
                SelectableText(text: question.atom.example, dim: true, centered: true)
            }
        }
        // 撑满一栏：不撑的话卡片缩成词那么宽，翻过来词条一摊开整张卡忽大忽小地跳。
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.vertical, 8)
    }

    /// 先说认不认识，再翻过来。看过提示的「认识」只算模糊 —— 扶着想起来的，不算自己想起来的。
    private func pickWord(_ value: Grade) {
        guard !answered else { return }
        wordGrade = (value == .known && hinted) ? .fuzzy : value
        selfGraded = true
        correct = true
        answered = true
    }

    /// 底下那一排：翻之前是「不认识 / 模糊 / 认识」+「提示一下」；
    /// 翻过来是「下一个」，按的是「认识」还多一个「记错了」（释义跟想的不一样，改成不认识）。
    private func wordBar() -> some View {
        VStack(spacing: 8) {
            if !answered {
                HStack(spacing: 10) {
                    wordButton("不认识", key: "1", tint: Palette.bad) { pickWord(.unknown) }
                    wordButton("模糊", key: "2", tint: Palette.gold) { pickWord(.fuzzy) }
                    wordButton("认识", key: "3", tint: Palette.good) { pickWord(.known) }
                }
                if let example = shown?.atom.example, !example.isEmpty {
                    Button { withAnimation(.snappy(duration: 0.2)) { hinted = true } } label: {
                        Text(hinted ? "看过提示，按「认识」记作模糊" : "提示一下").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.violet)
                    .disabled(hinted)
                }
            } else {
                HStack(spacing: 10) {
                    if wordGrade == .known {
                        wordButton("记错了", key: "1", tint: Palette.bad) { grade(.unknown) }
                    }
                    wordButton("下一个", key: showsKeys ? "回车" : "", tint: Palette.violet) { grade(wordGrade ?? .unknown) }
                }
                if wordGrade == .known, let question = shown, let session {
                    Button {
                        library.setEasy(question.atom.id, true)
                        session.setEasy(question.atom.id, true)
                        grade(.known)
                    } label: {
                        Text("简单，以后先不出").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.violet)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 18)
    }

    private func wordButton(_ title: String, key: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(title).font(.system(size: 15, weight: .bold, design: .rounded))
                if showsKeys, !key.isEmpty { Text(key).font(.caption2).opacity(0.5) }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(tint.opacity(0.22)))
            .foregroundStyle(Palette.text)
        }
        .buttonStyle(.plain)
    }

    /// 自己评的那两种题：翻开答案，三档全都能按。
    private func reveal() {
        selfGraded = true
        correct = true
        answered = true
    }

    /// 我刚才选的是哪个。带给模型，这样可以直接问「我选的那个为什么不对」。
    /// 你刚才按的是哪个。「问一下」拿它当上下文，回顾里也要标出来。
    private func chosenText(_ question: Question) -> String? {
        switch question.item.payload {
        case .choice(_, let options, _):
            guard let picked, options.indices.contains(picked) else { return nil }
            return options[picked]
        case .judge(_, let isTrue, _):
            // 判断题没有 picked ——「对 / 错」按下去就直接判了。
            // 但按的是哪个推得出来：答对了就是真相那一边，答错了就是反的。
            guard answered else { return nil }
            return (correct == isTrue) ? "对" : "错"
        default:
            return nil
        }
    }

    // MARK: 流程

    /// 成绩单上的「再学一组」：**只有今天的配额清完了才给**（突击那种另算，不给）。
    /// 原地换成下一组，不碰导航：原来是退一页再进一页，模拟器里好好的，
    /// 他手机上（iOS 26.6）点了没反应 —— 同一下里退了又进，系统可能当成什么都没变。
    private var moreAfterReport: (label: String, start: () -> Void)? {
        guard !target.isCram else { return nil }
        let plan = library.todayPlan()
        guard plan.newLeft + plan.reviewLeft == 0, let extra = SessionTarget.extraGroup(library) else { return nil }
        return (extra.label, { next(extra.target) })
    }

    private func start() {
        guard session == nil else { return }
        let atoms = SessionView.atoms(target, from: library)
        let made = DrillSession(title: target.title, atoms: atoms, source: library, isCram: target.isCram)
        session = made
        shown = made.current
        if made.isFinished { report = made.report() }
    }

    /// 第一步：答题。只判客观对错，不落库 —— 等你给完档次再一起写。
    private func answer(_ isCorrect: Bool) {
        guard !answered else { return }
        answered = true
        correct = isCorrect
        if !isCorrect {
            withAnimation(.easeOut(duration: 0.45)) { shake += 1 }
        }
    }

    private func giveUp() {
        answer(false)
    }

    /// 第二步：给这次的记忆打档。到这里才真正记账。
    private func grade(_ value: Grade) {
        guard answered, let session else { return }
        if value == .known, !correct, !selfGraded { return }
        if let verdict = session.submit(value, chose: shown.flatMap(chosenText)) {
            library.apply(verdict)
            if var mistake = draftMistake {
                mistake.logID = verdict.log.id
                library.record(mistake)
            }
        }
        draftMistake = nil
        notingMistake = false
        // 自述那一道**不放粒子**。它要打字要想，撒一把星星等于在催你快 ——
        // 而催快就是催猜，猜是长期记忆的反面（这条是「练」那边的老规矩，
        // 自述归了刷之后，它跟着题型走，不跟着模式走）。
        if value == .known, !quietQuestion {
            burst = Burst(tint: Palette.combo(session.combo), power: session.combo)
        }
        advance()
    }

    private func gradeDefaultIfWaiting() {
        guard answered else { return }
        grade(defaultGrade)
    }

    private func advance() {
        guard let session else { return }
        // 翻页就收起问答栏。**下一道题还没答**，那一栏带着的上下文里有正确答案，
        // 开着等于把答案摆在你眼前 —— 「答完才能问」这条规矩得在翻页时也守住。
        asking = false
        tutors.reset()
        answered = false
        picked = nil
        correct = false
        selfGraded = false
        wordGrade = nil
        hinted = false
        said = ""
        burst = nil
        if session.isFinished {
            finish()
        } else {
            shown = session.current
        }
    }

    private func finish() {
        guard let session else { path.removeLast(path.count); return }
        library.saveNow()
        if session.attempts == 0 {
            path.removeLast(path.count)
        } else {
            report = session.report()
        }
    }

    private func handleKey(_ characters: String) -> KeyPress.Result {
        // 答完之后 1 / 2 / 3 是评档。跟答题阶段的 1–4 不冲突：那是上一个阶段，
        // 这时候选项已经不能点了。
        // 单词翻过来之后只剩「记错了」（1）和「下一个」（回车、空格）—— 档已经在翻之前按过了。
        if answered, isWordCard {
            guard characters == "1", wordGrade == .known else { return .ignored }
            grade(.unknown)
            return .handled
        }
        if answered {
            switch characters {
            case "1": grade(.unknown); return .handled
            case "2": grade(.fuzzy); return .handled
            case "3": grade(.known); return .handled
            default: return .ignored
            }
        }
        guard let question = shown else { return .ignored }
        if isWordCard {
            switch characters {
            case "1": pickWord(.unknown); return .handled
            case "2": pickWord(.fuzzy); return .handled
            case "3": pickWord(.known); return .handled
            default: return .ignored
            }
        }
        switch question.item.payload {
        case .choice(_, let options, let answerIndex):
            guard let digit = Int(characters), digit >= 1, digit <= options.count else { return .ignored }
            picked = digit - 1
            answer(digit - 1 == answerIndex)
            return .handled
        case .judge(_, let isTrue, _):
            switch characters.lowercased() {
            case "y": answer(isTrue); return .handled
            case "n": answer(!isTrue); return .handled
            default: return .ignored
            }
        default:
            return .ignored
        }
    }
}
