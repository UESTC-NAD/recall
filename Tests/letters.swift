import Foundation

/// 书上解析里的字母（「故选(D)」）和选项洗牌（用户 2026-10-17 拍的板：直接写选项原话）。
@MainActor
func runLetters() {
    let options = ["序列密码", "分组密码", "散列码", "随机码"]

    check(PromptText.spellOutOptionLetters("由定义知是分组密码，故选(B)。", options: options)
            == "由定义知是分组密码，故选「分组密码」。",
          "字母换原话：「故选(B)」换成「故选「分组密码」」")
    check(PromptText.spellOutOptionLetters("选项 C 是散列函数的输出。", options: options)
            == "「散列码」是散列函数的输出。",
          "字母换原话：「选项 C」换成那个选项")
    check(PromptText.spellOutOptionLetters("（A）错在它是流密码。", options: options)
            == "「序列密码」错在它是流密码。",
          "字母换原话：括号里的字母也换")
    check(PromptText.spellOutOptionLetters("C 语言区分大小写；A 类地址首字节 0 开头。", options: options)
            == "C 语言区分大小写；A 类地址首字节 0 开头。",
          "字母换原话：光秃秃的「C 语言」「A 类地址」不许动")
    check(PromptText.spellOutOptionLetters("设 $(A)$ 为集合，故选(A)", options: options)
            == "设 $(A)$ 为集合，故选「序列密码」",
          "字母换原话：公式里的字母不碰，公式外面的照换")
    check(PromptText.spellOutOptionLetters("故选(F)", options: options) == "故选(F)",
          "字母换原话：没有那个选项的字母原样留着")

    // 做过一次之后，库里存的还是书上的顺序和书上的原文 —— 不然下次就不知道书上的 D 是哪一个了。
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("recall-letters-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let library = Library(directory: dir)
    var atom = Atom(title: "DES 的密码类型")
    atom.chapter = "第 1 章"
    library.replaceAll([atom])
    let book = Item(atomID: atom.id, kind: .choice, origin: .manual,
                    payload: .choice(prompt: "DES 采用的密码类型是（　）", options: options, answerIndex: 1),
                    note: "DES 是分组密码，故选(B)。")
    library.store(book)

    let session = StudySession(title: "练", atoms: [atom], source: library)
    guard let asked = session.current else { check(false, "字母换原话：练里出得了那道书上的题"); return }
    check(asked.item.note == "DES 是分组密码，故选「分组密码」。",
          "字母换原话：练里摆出来的解析已经换成选项原话（洗牌之前换的，指得对）")
    if let verdict = session.submit(.wrong) { library.apply(verdict) }
    let stored = library.items(of: atom.id).first { $0.id == book.id }
    check(stored?.payload == book.payload, "字母换原话：做过一次，库里的选项还是书上的顺序（洗过的不存回去）")
    check(stored?.note == book.note, "字母换原话：库里存的解析还是书上的原文，一个字没改")
    check(stored?.stats.shown == 1, "字母换原话：换回原样时，这次作答的统计照样记上")
}

/// 「掌握」：有书上的题看练，没有的看刷（用户 2026-10-17 拍的板）。
func runMastery() {
    var atom = Atom(title: "偶函数的定义")
    atom.recognition.step = atom.recognition.topStep
    atom.recognition.stage = Mode.drill.stages.upperBound
    check(atom.isMastered(hasBookQuestions: false), "掌握：没有书上的题的，刷到顶就算掌握")
    check(!atom.isMastered(hasBookQuestions: true), "掌握：挂着书上的题的，刷到顶不够，还得练到顶")
    atom.production.step = atom.production.topStep
    atom.production.stage = Mode.study.stages.upperBound
    check(atom.isMastered(hasBookQuestions: true), "掌握：书上的题都练到顶，才算掌握")
}

/// 「待攻克」只打给底下有书上的题的（用户 2026-10-17）：没有的进不了练，标上就永远摘不掉。
@MainActor
func runStudyFlag() {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("recall-flag-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let library = Library(directory: dir)
    func seenAtom(_ title: String) -> Atom {
        var atom = Atom(title: title)
        atom.chapter = "第 1 章"
        atom.statement = "DES 采用的是分组密码"
        atom.points = [KeyPoint(text: "DES 采用的密码类型是分组密码", keyword: "分组密码",
                                distractors: ["序列密码", "散列码", "随机码"])]
        atom.recognition.seen = 2
        return atom
    }
    let bare = seenAtom("没有书上的题")
    let booked = seenAtom("有书上的题")
    library.replaceAll([bare, booked])
    library.store(Item(atomID: booked.id, kind: .free, origin: .manual,
                       payload: .free(prompt: "说说 DES", pointIDs: []), note: ""))

    for atom in [bare, booked] {
        let session = DrillSession(title: "刷", atoms: [atom], source: library)
        if let verdict = session.submit(.unknown) { library.apply(verdict) }
    }
    check(library.atom(bare.id)?.flaggedForStudy == nil,
          "待攻克：底下没有书上的题的，刷里认不出来也不标（标了进不了练、永远摘不掉）")
    check(library.atom(booked.id)?.flaggedForStudy != nil,
          "待攻克：底下有书上的题的，见过还认不出来照旧标上")
}

/// 中途退出：成绩单只算真答过的（手机上刷到一半放下是常事）。
@MainActor
func runEarlyQuit() {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("recall-quit-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let library = Library(directory: dir)
    let atoms = (1...5).map { n -> Atom in
        var atom = Atom(title: "知识点 \(n)")
        atom.chapter = "第 1 章"
        atom.statement = "DES 采用的是分组密码"
        atom.points = [KeyPoint(text: "DES 采用的密码类型是分组密码", keyword: "分组密码",
                                distractors: ["序列密码", "散列码", "随机码"])]
        atom.recognition.seen = 2
        return atom
    }
    library.replaceAll(atoms)
    let drill = DrillSession(title: "刷", atoms: atoms, source: library)
    if let verdict = drill.submit(.known) { library.apply(verdict) }
    let quick = drill.report()
    check(quick.planned == 1 && quick.firstTry == 1,
          "中途退出：刷了 1 道就退，成绩单写 1/1 一遍过，不是把没碰过的 4 道也算成一遍过")

    for atom in atoms {
        library.store(Item(atomID: atom.id, kind: .free, origin: .manual,
                           payload: .free(prompt: "说说\(atom.title)", pointIDs: []), note: ""))
    }
    let study = StudySession(title: "练", atoms: library.atoms, source: library)
    if let verdict = study.submit(.right) { library.apply(verdict) }
    let half = study.report()
    check(half.planned == 1 && half.solved == 1,
          "中途退出：练了 1 道就退，成绩单写 1/1 做出来，不是 1/5")
}

/// 「简单题」（用户 2026-10-17）：标了先不出，等他手动放回来；答错了自动摘掉。
@MainActor
func runEasy() {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("recall-easy-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let library = Library(directory: dir)
    library.dailyNewLimit = 10
    library.dailyReviewLimit = 0
    func drillable(_ title: String) -> Atom {
        var atom = Atom(title: title)
        atom.chapter = "第 1 章"
        atom.statement = "DES 采用的是分组密码"
        atom.points = [KeyPoint(text: "DES 采用的密码类型是分组密码", keyword: "分组密码",
                                distractors: ["序列密码", "散列码", "随机码"])]
        return atom
    }
    let easy = drillable("简单的那条")
    let other = drillable("另一条")
    library.replaceAll([easy, other])

    library.setEasy(easy.id, true)
    check(!library.queue(.drill).contains { $0.id == easy.id }, "简单题：刷里标了简单的，排队里没有它")
    check(library.todayPlan().newLeft == 1, "简单题：首页刷那张卡不数它")
    check(!Scheduler.cram(mode: .drill, atoms: library.atoms, limit: 10).contains { $0.id == easy.id },
          "简单题：突击也不出它（他说的是「先不出」）")
    check(library.atom(easy.id)?.isMastered(hasBookQuestions: false) == true,
          "简单题：没有书上题的知识点，标了简单就算掌握")
    check(library.easyAtoms().map(\.id) == [easy.id], "简单题：「简单题」那一页列得出它")
    library.setEasy(easy.id, false)
    check(library.queue(.drill).contains { $0.id == easy.id }, "简单题：放回来之后照旧出")

    // 刷到一半标简单：这一张答完就走，这一轮后面不再见（新学的本来要连着两次「认识」）。
    let session = DrillSession(title: "刷", atoms: [library.atom(easy.id)!, library.atom(other.id)!], source: library)
    if let first = session.current {
        library.setEasy(first.atom.id, true)
        session.setEasy(first.atom.id, true)
        if let verdict = session.submit(.known) { library.apply(verdict) }
        check(!session.queue.contains { $0.atom.id == first.atom.id },
              "简单题：刷到一半标了简单，这一轮后面不再出它")
        check(library.atom(first.atom.id)?.easyAt != nil, "简单题：按完档写回去，简单的标记还在")
    }

    // 标了简单却答不上来：自动摘掉。
    var shaky = library.atom(other.id)!
    shaky.recognition.seen = 2
    library.update(shaky)
    let again = DrillSession(title: "刷", atoms: [shaky], source: library)
    if again.current != nil {
        library.setEasy(shaky.id, true)
        again.setEasy(shaky.id, true)
        if let verdict = again.submit(.unknown) { library.apply(verdict) }
        check(library.atom(shaky.id)?.easyAt == nil, "简单题：标了简单却答不上来，自动摘掉")
    }

    // 练：标的是那一道书上的题。
    var booked = drillable("有书上的题")
    booked.subject = "高数"
    library.add([booked])
    let one = Item(atomID: booked.id, kind: .free, origin: .manual, payload: .free(prompt: "第一道", pointIDs: []))
    let two = Item(atomID: booked.id, kind: .free, origin: .manual, payload: .free(prompt: "第二道", pointIDs: []))
    library.store(one)
    library.store(two)
    library.setEasy(one, true)
    let asked = library.studyQuestions(for: library.atom(booked.id)!).map(\.item.id)
    check(asked == [two.id], "简单题：练里标了简单的那道不出，同一条知识点下别的书上的题照出")
    library.setEasy(two, true)
    check(library.atom(booked.id)?.isMastered(hasBookQuestions: true) == true,
          "简单题：书上的题都标了简单，这条知识点算掌握")
    check(library.dueCount(.study) == 0, "简单题：书上的题都标了简单，练那张卡不数它们")
    library.setEasy(one, false)
    check(library.studyQuestions(for: library.atom(booked.id)!).map(\.item.id) == [one.id],
          "简单题：练里放回来的那道照旧出")
}

/// 「问一下」接着问第二句、第三句时，题目还在不在（用户 2026-10-17 撞到：第二句它说「看不到原题的选项」）。
@MainActor
func runTutorContext() {
    let context = "题（选择）：下列映射中是一一映射的是（ ）。\n  1. f:R→R，f(x)=2x+1（正确）"
    let turns = [
        AIClient.Turn(role: .user, text: "这个知识点到底在说什么"),
        AIClient.Turn(role: .assistant, text: "一对一配对……"),
        AIClient.Turn(role: .user, text: "三个错误选项都讲一下"),
    ]
    let sent = AITutor.outgoing(turns, context: context)
    check(sent.count == 3, "问一下：发出去的对话一句不多一句不少")
    check(sent[0].text.hasPrefix(context) && sent[0].text.hasSuffix("这个知识点到底在说什么"),
          "问一下：接着问第二句时，第一句前面仍挂着整道题（不然它看不到选项）")
    check(sent[2].text == "三个错误选项都讲一下", "问一下：题只挂一份，后面的句子原样发")
    check(sent.filter { $0.text.contains(context) }.count == 1, "问一下：题目不在每句里重复")
    check(AITutor.outgoing([AIClient.Turn(role: .user, text: "讲讲这道题")], context: context)[0].text.contains("下列映射"),
          "问一下：第一句就带着题")
}

/// 「问一下」里的图：哪种代码块算图、拼成什么样的 HTML 交给网页去画（用户 2026-10-17 要的）。
@MainActor
func runFigureBlocks() {
    let reply = """
    看图：

    ```plot
    {"curves": [{"y": "x<1 ? 0 : x^2"}]}
    ```

    ```python
    print(1)
    ```
    """
    check(RichText.hasFigure(reply), "配图：```plot 的代码块算一张图")
    check(!RichText.hasFigure("```python\nprint(1)\n```"), "配图：普通代码块不算图")
    check(!RichText.hasFigure("纯文字的回答"), "配图：没有代码块就没有图")
    let html = RichText.html(reply)
    check(html.contains("<div class=\"fig tex2jax_ignore\" data-kind=\"plot\">"), "配图：拼成交给网页画的那一格，带上是哪种图")
    check(html.contains("x&lt;1"), "配图：描述原样放进去，但 < 要转义（不然网页把它当标签吃掉）")
    check(html.contains("<pre><code>print(1)</code></pre>"), "配图：普通代码块照旧是代码")
    check(RichText.figureKind("流程图") == "mermaid" && RichText.figureKind("Mermaid") == "mermaid"
          && RichText.figureKind("数轴") == "numberline" && RichText.figureKind("韦恩图") == "venn"
          && RichText.figureKind("函数图像") == "plot", "配图：模型写中文标签、大小写不一也认")
    check(PromptSlot.tutorFigures.fallback.contains("```plot") && PromptSlot.tutorFigures.fragile,
          "配图：画图的写法单独一格，改坏了会提醒")
}

/// 「再学一组」：今天的配额刷完了还想学（用户 2026-10-17 要的）。先新的，不够再提前复习。
@MainActor
func runExtraGroup() {
    let now = Date()
    func drillable(_ title: String, step: Int? = nil, dueIn days: Double = 0) -> Atom {
        var atom = Atom(title: title)
        atom.chapter = "第 1 章"
        atom.statement = "DES 采用的是分组密码"
        atom.points = [KeyPoint(text: "DES 采用的密码类型是分组密码", keyword: "分组密码",
                                distractors: ["序列密码", "散列码", "随机码"])]
        if let step {
            atom.recognition.seen = 3
            atom.recognition.step = step
            atom.recognition.dueAt = now.addingTimeInterval(days * 86_400)
        }
        return atom
    }
    let new1 = drillable("新的一"), new2 = drillable("新的二")
    let soon = drillable("明天到期", step: 4, dueIn: 1)
    let later = drillable("十天后到期", step: 7, dueIn: 10)
    let today = drillable("今天刚刷过", step: 3, dueIn: 0.5)
    var easy = drillable("标了简单", step: 2, dueIn: 0.2)
    easy.easyAt = now
    let all = [later, new1, soon, today, easy, new2]

    var group = Scheduler.extraGroup(atoms: all, size: 2, now: now, touchedToday: [today.id])
    check(Set(group.fresh.map(\.id)) == [new1.id, new2.id] && group.ahead.isEmpty,
          "再学一组：有新的先出新的，一组够了就不提前复习")
    group = Scheduler.extraGroup(atoms: all, size: 4, now: now, touchedToday: [today.id])
    check(group.fresh.count == 2 && group.ahead.map(\.id) == [soon.id, later.id],
          "再学一组：新的不够一组，拿最快要到期的提前复习补满")
    check(!group.ahead.contains { $0.id == today.id }, "再学一组：今天已经刷过的不提前（考的是几小时前的短期记忆）")
    check(!group.ahead.contains { $0.id == easy.id }, "再学一组：标了简单的照旧不出")
    group = Scheduler.extraGroup(atoms: [today, easy], size: 10, now: now, touchedToday: [today.id])
    check(group.fresh.isEmpty && group.ahead.isEmpty, "再学一组：没东西可学时是空的（按钮就不摆）")
}
