import Foundation
import CoreGraphics

// 端到端：用真题库、真存储、真会话跑一遍完整流程。
//
// 这一段要回答的是单元测试回答不了的问题：导进来的示例知识点出得了题吗？
// 刷里答错的那几个，真的会浮到练的队首吗？退出重开，进度和草稿还在吗？

@MainActor
func runEndToEnd(check: (Bool, String) -> Void) {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-e2e-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }

    let library = Library(directory: root)
    // 每日配额存在 UserDefaults 里，会跨测试留下来。显式设一遍，
    // 免得这一段的结果取决于上一次跑测试时改了什么。
    library.dailyNewLimit = 10
    library.dailyReviewLimit = 60
    // 屏蔽名单也存在 UserDefaults 里，同理。
    library.unmuteAll()
    let seeded = library.atoms.count
    check(seeded == SampleAtoms.all.count, "端到端：第一次打开有内置题库（\(seeded) 个）")

    // MARK: 导入真题库

    let bundleURL = URL(fileURLWithPath: "题库/示例-网络安全.json")
    guard FileManager.default.fileExists(atPath: bundleURL.path) else {
        check(false, "端到端：找不到 题库/示例-网络安全.json")
        return
    }
    let imported = library.importBundle(from: bundleURL)
    check(imported.atoms.count >= 15, "端到端：导进来 \(imported.atoms.count) 个知识点")
    check(imported.items.count >= 15, "端到端：\(imported.items.count) 道课本原题跟着进来了")
    check(imported.problems.isEmpty, "端到端：这份题库没有坏条目")

    // 再导一次：内容更新，进度保留，不能翻倍。
    let before = library.atoms.count
    _ = library.importBundle(from: bundleURL)
    check(library.atoms.count == before, "端到端：同一份再导一次不会翻倍（按章节+标题认人）")

    // MARK: 刷一轮 —— 当堂过关

    let drillAtoms = library.queue(.drill)
    check(!drillAtoms.isEmpty, "端到端：刷的队列排得出来（\(drillAtoms.count) 个）")
    check(drillAtoms.count <= library.dailyNewLimit, "端到端：新学不超过今天的配额")
    let drill = DrillSession(title: "端到端", atoms: drillAtoms, source: library)
    check(drill.newCount == drillAtoms.count, "端到端：这一轮全是新学的")

    var appearances: [UUID: Int] = [:]
    var stumbledFirst: [UUID] = []
    var drillSawOriginal = false
    // 回顾记的必须是**当时摆在眼前的那一版**。真库里选项每次出题都重洗，
    // 事后回库里捞出来的顺序跟你看到的不是一个 —— 桩数据测不出这条，得在这儿测。
    var reviewMismatch = 0
    var guard1 = 0
    while !drill.isFinished, guard1 < 400 {
        guard1 += 1
        let asked = drill.current!
        let atomID = asked.atom.id
        if asked.item.origin == .manual { drillSawOriginal = true }
        appearances[atomID, default: 0] += 1
        // 前三个第一次见面按「不认识」，其余一路「认识」。
        let pretendUnknown = appearances[atomID] == 1 && stumbledFirst.count < 3
        if pretendUnknown { stumbledFirst.append(atomID) }
        if let verdict = drill.submit(pretendUnknown ? .unknown : .known) {
            library.apply(verdict)
        }
        if drill.past.last?.question.item.payload != asked.item.payload { reviewMismatch += 1 }
    }
    check(drill.isFinished, "端到端：刷完了（共 \(drill.attempts) 次作答）")
    check(appearances.values.allSatisfy { $0 >= 2 },
          "端到端：新学的每个至少撞见两次 —— 连着两次「认识」才放走")
    check(stumbledFirst.allSatisfy { (appearances[$0] ?? 0) >= 3 },
          "端到端：一开始不认识的那几个，至少撞见三次")
    // 这份题库里每个知识点身上挂着课本原题，刷了整整一轮（几十次作答）
    // 一道都不该冒出来 —— 它们留给练，那边才是第一次见它的地方。
    check(!drillSawOriginal, "端到端：刷了一整轮，一道课本原题都没出现")
    check(drill.past.count == drill.attempts, "端到端：回顾里一条不落地记着这一轮")
    check(reviewMismatch == 0, "端到端：回顾记的是当时那一版题面（选项顺序一模一样）")

    let report = drill.report()
    check(report.flaggedForStudy == 0,
          "端到端：第一次见面答不上来是必然的，不打「待攻克」")

    // 当堂过关之后停在第 2 个节点：30 分钟后再见。
    if let first = library.atom(drillAtoms[0].id) {
        check(first.recognition.step == 2, "端到端：当堂过关停在第 2 个节点")
        let gap = first.recognition.dueAt.timeIntervalSinceNow
        check(gap > 25 * 60 && gap < 35 * 60, "端到端：下次见面排在 30 分钟那档")
    } else {
        check(false, "端到端：刷过的知识点不见了")
    }

    let done = library.todayDone()
    check(done.learned == drillAtoms.count, "端到端：今天学了几个新的，数得出来")

    // MARK: 见过之后再答不上来，这才是信号

    // 挑一个挂着书上原题的：没有原题的知识点本来就进不了练，拿它断言「浮到练的队首」会随机失败
    // （刷一轮先撞上谁是随机的，原来时不时就红一次）。
    let seenID = stumbledFirst.first { id in library.items(of: id).contains { $0.origin == .manual } } ?? stumbledFirst[0]
    guard let seenAtom = library.atom(seenID) else {
        check(false, "端到端：找不到刚才那个知识点")
        return
    }
    check(seenAtom.recognition.seen > 0, "端到端：它已经见过了")
    let second = DrillSession(title: "再来", atoms: [seenAtom], source: library)
    check(second.requiredPasses(seenID) == 1, "端到端：见过的老朋友一关就够")
    if let verdict = second.submit(.unknown) { library.apply(verdict) }
    check(library.atom(seenID)?.flaggedForStudy != nil,
          "端到端：见过、认过，结果还是认不出来 —— 这才打「待攻克」")

    // MARK: 刷里答错的，浮到练的队首

    let studyAtoms = library.queue(.study, limit: 6)
    check(studyAtoms.first?.id == seenID, "端到端：刚才没认出来的那个，排在练的最前面")

    // MARK: 练一轮

    let study = StudySession(title: "端到端", atoms: studyAtoms, source: library)
    check(study.plannedCount == studyAtoms.count, "端到端：每个知识点都出得了练的题")
    // 反过来：课本原题该在练里露面，而且是**第一道**。
    //
    // 不从上面那一队里挑：那一队里有没有带原题的知识点，要看当天排到了谁 ——
    // 「碰上了才断言」的写法会自己悄悄消失（实测它真的时有时无）。
    // 直接从库里点名一个带着没出过的原题的知识点，一个都找不到就算失败。
    let withOriginal = library.atoms.filter { atom in
        library.items(of: atom.id).contains { $0.origin == .manual && $0.stats.lastShownAt == nil }
    }
    check(withOriginal.count >= 10, "端到端：库里 \(withOriginal.count) 个知识点挂着还没出过的课本原题")
    let served = StudySession(title: "查原题", atoms: Array(withOriginal.prefix(1)), source: library)
    check(served.current?.item.origin == .manual, "端到端：练里第一道就是课本原题")
    let firstAtomID = study.current!.atom.id
    var guard2 = 0
    var answeredFirst = false
    var firstItemID: UUID?
    while !study.isFinished, guard2 < 100 {
        guard2 += 1
        let isFirst = study.current?.atom.id == firstAtomID && !answeredFirst
        if isFirst { answeredFirst = true; firstItemID = study.current?.item.id }
        // 第一个答对（看它会不会把「认得」那条轨提上去），其余答错（看会不会进复述）。
        let verdict = study.submit(isFirst ? .right : .wrong,
                                  answer: isFirst ? "4950" : nil,
                                  scratch: isFirst ? "100×99/2" : nil)
        if let verdict { library.apply(verdict) }
    }
    check(study.isFinished, "端到端：练完了（含合上书复述那一段）")

    if let solved = library.atom(firstAtomID) {
        let item = firstItemID.flatMap { library.item($0, of: firstAtomID) }
        check(item?.track?.step == 1, "端到端：练答对的那道书上的题，它自己的进度升了")
        let tracks = library.items(of: firstAtomID).filter { $0.origin == .manual && !$0.retired }.map(\.studyTrack)
        check(solved.production == Track.summary(tracks), "端到端：知识点身上那条练的进度是它下面各道题的汇总")
        check(solved.flaggedForStudy == nil, "端到端：练对了就把「待攻克」的标记摘掉")
    } else {
        check(false, "端到端：练过的知识点不见了")
    }

    // MARK: 退出重开

    library.saveNow()
    let reopened = Library(directory: root)
    check(reopened.atoms.count == library.atoms.count, "端到端：重开之后题库还在")
    if let before = library.atom(firstAtomID), let after = reopened.atom(firstAtomID) {
        check(after.production.step == before.production.step, "端到端：重开之后进度还在")
        check(after.recognition.step == before.recognition.step, "端到端：两条轨都存住了")
    } else {
        check(false, "端到端：重开之后找不到那个知识点")
    }
    let itemCount = reopened.atoms.reduce(0) { $0 + reopened.items(of: $1.id).count }
    check(itemCount > 0, "端到端：出过的题留在库里了（\(itemCount) 道）")

    let logText = (try? String(contentsOf: root.appendingPathComponent("reviews.jsonl"), encoding: .utf8)) ?? ""
    let lines = logText.split(separator: "\n")
    check(lines.count >= drill.attempts, "端到端：每次作答都写进了流水（\(lines.count) 条）")
    check(logText.contains("100×99/2"), "端到端：计算题的草稿存下来了")

    // MARK: 当天互斥

    let excluded = reopened.excludedToday(for: .drill)
    check(excluded.contains(firstAtomID), "端到端：今天练过的，今天不会再在刷里出现")

    // MARK: 范围 —— 科目和章节两层屏蔽

    // 另起一份干净的库：上面那份今天的配额已经用掉了，队列里本来就没几个，
    // 拿它验「屏蔽之后队列里没有这一章」会分不清是屏蔽起了作用还是配额用完了。
    let scopeRoot = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-scope-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: scopeRoot) }

    let scoped = Library(directory: scopeRoot)
    scoped.unmuteAll()
    scoped.dailyNewLimit = 100          // 配额开到比题库还大，队列里少了谁就只可能是被屏蔽了
    scoped.dailyReviewLimit = 0
    _ = scoped.importBundle(from: bundleURL)

    check(scoped.subjects.contains("网络安全"), "范围：导进来的知识点归到了「网络安全」这门课")
    let sub = "网络安全"
    let chapterList = scoped.chapters(in: sub)
    guard let mutedChapter = chapterList.first, chapterList.count >= 2 else {
        check(false, "范围：这门课至少要有两章才验得了屏蔽")
        return
    }
    let mutedAtoms = scoped.atoms(in: sub, chapter: mutedChapter)

    // 先让这一章里的一个知识点走一步，待会儿要确认屏蔽没动它的进度。
    guard var marked = mutedAtoms.first else {
        check(false, "范围：屏蔽的这一章是空的")
        return
    }
    marked.withTrack(.drill) { $0.record(.known) }
    scoped.update(marked)
    let stepBeforeMute = scoped.atom(marked.id)?.recognition.step ?? -1
    let dueBeforeMute = scoped.atom(marked.id)?.recognition.dueAt
    let forecastBeforeMute = scoped.forecast().reduce(0) { $0 + $1.count }

    // —— 章节这一层 ——
    scoped.setChapterMuted(subject: sub, chapter: mutedChapter, true)
    check(scoped.atomsInScope.count == scoped.atoms.count - mutedAtoms.count,
          "范围：屏蔽一章之后，范围内的知识点少了这一章那么多")
    check(!scoped.queue(.drill).contains { $0.chapter == mutedChapter },
          "范围：屏蔽掉的章节不进刷的队列")
    check(!scoped.queue(.study).contains { $0.chapter == mutedChapter },
          "范围：屏蔽掉的章节不进练的队列")
    check(scoped.forecast().reduce(0) { $0 + $1.count } == forecastBeforeMute - 1,
          "范围：七天预报也只数范围内的")
    check(scoped.chapters(in: sub).contains(mutedChapter),
          "范围：屏蔽掉的章节还留在列表里（不然没地方把它勾回来）")
    check(scoped.atom(marked.id)?.recognition.step == stepBeforeMute, "范围：屏蔽不动进度")
    check(scoped.atom(marked.id)?.recognition.dueAt == dueBeforeMute, "范围：屏蔽不动排期")

    scoped.saveNow()
    let scopeReopened = Library(directory: scopeRoot)
    check(scopeReopened.isChapterMuted(subject: sub, chapter: mutedChapter),
          "范围：屏蔽名单存得住，重开还在")

    scoped.setChapterMuted(subject: sub, chapter: mutedChapter, false)
    check(scoped.queue(.drill).contains { $0.chapter == mutedChapter },
          "范围：放回来之后这一章又回到队列里了")
    check(scoped.atom(marked.id)?.recognition.step == stepBeforeMute,
          "范围：放回来的时候进度还是原来那个，该到期的照样到期")

    // —— 科目这一层 ——
    scoped.setSubjectMuted(sub, true)
    check(scoped.atomsInScope.isEmpty, "范围：整门课关掉，底下所有章节一起不出题")
    check(scoped.queue(.drill).isEmpty, "范围：整门课关掉，刷的队列就空了")
    check(!scoped.isChapterMuted(subject: sub, chapter: mutedChapter),
          "范围：科目关着的时候，章节自己那个勾没被偷偷改掉")
    scoped.setSubjectMuted(sub, false)
    check(!scoped.queue(.drill).isEmpty, "范围：科目放回来，题也回来了")

    // —— 两门课的「第 2 章」不许互相误伤 ——
    var other = Atom(title: "另一门课的知识点", kind: .fact)
    other.subject = "高等数学"
    other.chapter = mutedChapter        // 故意跟上面那一章重名
    other.points = [KeyPoint(text: "一加一等于二", keyword: "二", distractors: ["三", "四", "五"])]
    scoped.add([other])
    scoped.setChapterMuted(subject: sub, chapter: mutedChapter, true)
    check(scoped.atomsInScope.contains { $0.id == other.id },
          "范围：屏蔽「网络安全 · 第 X 章」，不该连「高等数学 · 第 X 章」一起关掉")
    scoped.unmuteAll()

    // —— 老格式的屏蔽名单（只有光秃秃的章节名）还得认 ——
    UserDefaults.standard.set([mutedChapter], forKey: "mutedChapters")
    let legacy = Library(directory: scopeRoot)
    check(legacy.isChapterMuted(subject: sub, chapter: mutedChapter),
          "范围：老格式的屏蔽名单（没有科目）照样生效")
    legacy.unmuteAll()
    check(!legacy.isChapterMuted(subject: sub, chapter: mutedChapter),
          "范围：老格式的也摘得掉")

    scoped.unmuteAll()      // 别把屏蔽名单留给下一次跑测试

    // MARK: 待审队列

    let inboxRoot = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-inbox-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: inboxRoot) }

    let shelf = Library(directory: inboxRoot)
    shelf.unmuteAll()
    let inbox = Inbox(directory: inboxRoot)
    check(inbox.isEmpty, "待审：一开始是空的")

    var draft = Atom(title: "模型抽出来的东西", kind: .fact)
    draft.subject = "网络安全"
    draft.chapter = "第 9 章 · 防火墙"
    draft.statement = "包过滤防火墙工作在网络层"
    draft.points = [KeyPoint(text: "包过滤防火墙工作在网络层", keyword: "网络层",
                             distractors: ["应用层", "传输层", "链路层"])]
    let batch = UUID()
    inbox.add([Pending(atom: draft, batch: batch, origin: "第 9 章.pdf",
                       problems: ["有一条要点的关键词对不上正文"])])
    check(inbox.count == 1, "待审：收得进来")
    check(!shelf.atoms.contains { $0.title == draft.title },
          "待审：**没点头之前绝不进题库**")

    // 关掉重开还在 —— 审到一半退出 App，不能让它人间蒸发。
    let reopenedInbox = Inbox(directory: inboxRoot)
    check(reopenedInbox.count == 1, "待审：存得住，重开还在")
    check(reopenedInbox.pending.first?.problems.count == 1, "待审：解析时发现的毛病也存下来了")

    if let item = inbox.pending.first {
        inbox.approve(item, into: shelf)
    }
    check(inbox.isEmpty, "待审：收下之后就从队列里走了")
    check(shelf.atoms.contains { $0.title == draft.title }, "待审：收下之后进了题库")
    check(shelf.atoms.first { $0.title == draft.title }?.subject == "网络安全", "待审：科目跟着一起进来")

    // 软件开着的时候，Claude 通过连接器往同一个文件里放东西（这里拿另一个 Inbox 扮它）。
    let outsider = Inbox(directory: inboxRoot)
    outsider.add([Pending(atom: Atom(title: "Claude 放进来的", kind: .fact), origin: "Claude · 测试.pdf")])
    inbox.add([Pending(atom: Atom(title: "软件自己抽的", kind: .fact), origin: "第 9 章.pdf")])
    let onDisk = Inbox(directory: inboxRoot).pending.map(\.atom.title)
    check(onDisk.contains("Claude 放进来的") && onDisk.contains("软件自己抽的"),
          "待审：软件写之前先重读，**Claude 刚放进来的不会被软件那一份盖掉**")
    check(inbox.count == 2, "待审：别人放进来的，软件这边也看得见")
    if let claudeBatch = inbox.pending.first(where: { $0.atom.title == "Claude 放进来的" })?.batch {
        inbox.move(batch: claudeBatch, subject: "高数", chapter: "第一章 函数 极限 连续")
    }
    let moved = Inbox(directory: inboxRoot).pending
    check(moved.first { $0.atom.title == "Claude 放进来的" }?.atom.chapter == "第一章 函数 极限 连续"
          && moved.first { $0.atom.title == "Claude 放进来的" }?.atom.subject == "高数",
          "待审：整批换章节，换完存得住")
    check(moved.first { $0.atom.title == "软件自己抽的" }?.atom.chapter != "第一章 函数 极限 连续",
          "待审：整批换章节只动这一批，别的批次不跟着走")
    for item in inbox.pending { inbox.reject(item) }

    // 同一条再抽一次：认得出是老朋友，进度不许清零。
    if var landed = shelf.atoms.first(where: { $0.title == draft.title }) {
        landed.withTrack(.drill) { $0.record(.known) }
        shelf.update(landed)
        let stepBefore = shelf.atom(landed.id)?.recognition.step ?? -1
        var again = draft
        again.id = UUID()
        again.statement = "包过滤防火墙工作在网络层（模型这次说得更细）"
        inbox.add([Pending(atom: again, batch: UUID(), origin: "重抽一次")])
        if let item = inbox.pending.first { inbox.approve(item, into: shelf) }
        let after = shelf.atoms.filter { $0.title == draft.title }
        check(after.count == 1, "待审：同一条再抽一次不会变成两条")
        check(after.first?.recognition.step == stepBefore, "待审：内容更新了，进度一个字没动")
        check(after.first?.statement.contains("更细") == true, "待审：内容确实更新了")
    } else {
        check(false, "待审：刚收下的那条找不到了")
    }

    // 丢掉的就是丢掉，不留档。
    inbox.add([Pending(atom: draft, batch: batch, origin: "不要的")])
    if let item = inbox.pending.first { inbox.reject(item) }
    check(inbox.isEmpty, "待审：丢掉就没了")

    // MARK: 排顺序、改名字

    let deskRoot = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-desk-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: deskRoot) }
    UserDefaults.standard.removeObject(forKey: "subjectOrder")
    UserDefaults.standard.removeObject(forKey: "chapterOrder")

    let desk = Library(directory: deskRoot)
    desk.unmuteAll()
    desk.replaceAll([])
    func make(_ subject: String, _ chapter: String, _ title: String) -> Atom {
        var atom = Atom(title: title, kind: .fact)
        atom.subject = subject
        atom.chapter = chapter
        atom.points = [KeyPoint(text: "\(title)是对的", keyword: "对的", distractors: ["错的"])]
        return atom
    }
    desk.add([make("网络安全", "第 2 章", "甲"), make("网络安全", "第 3 章", "乙"),
              make("网络安全", "第 9 章", "丙"), make("高等数学", "第 1 章", "丁")])

    check(desk.subjects == ["网络安全", "高等数学"], "看板：没排过的时候按出现顺序")
    desk.moveSubject("高等数学", before: "网络安全")
    check(desk.subjects == ["高等数学", "网络安全"], "看板：把一门课拖到另一门前面")

    check(desk.chapters(in: "网络安全") == ["第 2 章", "第 3 章", "第 9 章"], "看板：章节也按出现顺序")
    desk.moveChapter("第 9 章", before: "第 2 章", in: "网络安全")
    check(desk.chapters(in: "网络安全") == ["第 9 章", "第 2 章", "第 3 章"], "看板：章节拖得动")

    // 新导进来的排在最后，不能把你排好的顺序冲乱。
    desk.add([make("网络安全", "第 11 章", "戊"), make("大学物理", "第 1 章", "己")])
    check(desk.subjects == ["高等数学", "网络安全", "大学物理"], "看板：新来的科目排最后，不打乱你排好的")
    check(desk.chapters(in: "网络安全").last == "第 11 章", "看板：新来的章节也排最后")

    // 关掉重开顺序还在。
    desk.saveNow()
    let deskAgain = Library(directory: deskRoot)
    check(deskAgain.subjects == ["高等数学", "网络安全", "大学物理"], "看板：顺序存得住，重开还在")

    // 改名：底下的知识点、屏蔽名单、顺序，全都要跟着走。
    desk.setSubjectMuted("网络安全", true)
    desk.setChapterMuted(subject: "网络安全", chapter: "第 2 章", true)
    desk.renameSubject("网络安全", to: "计算机网络安全")
    check(desk.atoms.filter { $0.subject == "计算机网络安全" }.count == 4, "改名：底下的知识点跟着改")
    check(desk.atoms.allSatisfy { $0.subject != "网络安全" }, "改名：老名字一个不剩")
    check(desk.isSubjectMuted("计算机网络安全"), "改名：这门课的屏蔽状态跟着走")
    check(desk.isChapterMuted(subject: "计算机网络安全", chapter: "第 2 章"),
          "改名：章节的屏蔽状态也跟着走（钥匙里带着科目名）")
    check(desk.subjects.contains("计算机网络安全"), "改名：顺序表里的名字也换了")
    check(desk.chapters(in: "计算机网络安全").first == "第 9 章", "改名：章节顺序没丢")

    desk.renameChapter("第 9 章", to: "第 9 章 · Web 安全", in: "计算机网络安全")
    check(desk.atoms.contains { $0.chapter == "第 9 章 · Web 安全" }, "改名：章节名改得动")
    check(desk.chapters(in: "计算机网络安全").first == "第 9 章 · Web 安全", "改名：章节顺序跟着走")

    // 进度一个字不许动。
    if var one = desk.atoms.first(where: { $0.title == "甲" }) {
        one.withTrack(.drill) { $0.record(.known) }
        desk.update(one)
        let step = desk.atom(one.id)?.recognition.step
        desk.renameSubject("计算机网络安全", to: "网安")
        check(desk.atom(one.id)?.recognition.step == step, "改名：进度一个字不动")
    } else {
        check(false, "改名：找不到那个知识点")
    }

    desk.unmuteAll()
    UserDefaults.standard.removeObject(forKey: "subjectOrder")
    UserDefaults.standard.removeObject(forKey: "chapterOrder")

    // MARK: 一门课并进另一门课

    let nestRoot = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("recall-nest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: nestRoot) }
    UserDefaults.standard.removeObject(forKey: "subjectOrder")
    UserDefaults.standard.removeObject(forKey: "chapterOrder")

    let nest = Library(directory: nestRoot)
    nest.unmuteAll()
    nest.replaceAll([])
    nest.add([make("网络安全", "第 2 章", "甲"), make("网络安全", "第 3 章", "乙"),
              make("密码学", "第 1 章", "丙"), make("密码学", "第 2 章", "丁"),
              make("零散笔记", "", "戊")])

    // 只有一章的：整门课变成一章，章名就是原来的课名。
    nest.nestSubject("零散笔记", into: "网络安全")
    check(!nest.subjects.contains("零散笔记"), "并课：原来那门课没了")
    check(nest.atoms.first { $0.title == "戊" }?.subject == "网络安全", "并课：知识点归到新课底下")
    check(nest.atoms.first { $0.title == "戊" }?.chapter == "零散笔记",
          "并课：只有一章的，章名就是原来的课名")
    check(nest.chapters(in: "网络安全").last == "零散笔记", "并课：新来的章排在最后")

    // 有好几章的：各章原样搬过去，撞名的才加前缀。
    nest.nestSubject("密码学", into: "网络安全")
    let names = nest.chapters(in: "网络安全")
    check(!nest.subjects.contains("密码学"), "并课：多章的那门也没了")
    check(names.contains("第 1 章"), "并课：不撞名的章原样搬过去")
    check(names.contains("密码学 · 第 2 章"), "并课：撞名的才加前缀（网络安全本来就有第 2 章）")
    check(nest.atoms.first { $0.title == "甲" }?.chapter == "第 2 章",
          "并课：目标课自己那一章一个字没动")
    check(nest.atoms.filter { $0.subject == "网络安全" }.count == 5, "并课：知识点一个不少")

    // 屏蔽状态跟着走。
    nest.add([make("大学物理", "第 1 章", "己")])
    nest.setSubjectMuted("大学物理", true)
    nest.nestSubject("大学物理", into: "网络安全")
    check(nest.isChapterMuted(subject: "网络安全", chapter: "大学物理"),
          "并课：原来整门课关着的，并过去那一章还是关着的")
    check(!nest.isSubjectMuted("大学物理"), "并课：老科目的屏蔽记录清掉，别留孤儿")

    // 进度一个字不动。
    if var one = nest.atoms.first(where: { $0.title == "丙" }) {
        one.withTrack(.study) { $0.record(.known) }
        nest.update(one)
        let step = nest.atom(one.id)?.production.step
        nest.add([make("临时", "第 1 章", "庚")])
        nest.nestSubject("临时", into: "网络安全")
        check(nest.atom(one.id)?.production.step == step, "并课：别人的进度不受影响")
    } else {
        check(false, "并课：找不到那个知识点")
    }

    // MARK: 章挪到别的课、单独成课；知识点挪到别的章

    nest.replaceAll([])
    nest.unmuteAll()
    nest.add([make("高数", "第一章", "反函数"), make("高数", "第一章", "复合函数"),
              make("高数", "第二章", "极限"), make("线代", "第一章", "行列式"),
              make("线代", "第二章", "极限")])
    if var tracked = nest.atoms.first(where: { $0.title == "反函数" }) {
        tracked.withTrack(.drill) { $0.record(.known) }
        nest.update(tracked)
    }
    let trackedStep = nest.atoms.first { $0.title == "反函数" }?.recognition.step

    nest.setChapterMuted(subject: "高数", chapter: "第一章", true)
    check(nest.relocateChapter("第一章", from: "高数", to: "函数专题") == nil, "挪章：单独成一门课挪得成")
    check(nest.subjects.contains("函数专题") && nest.chapters(in: "函数专题") == ["第一章"],
          "挪章：单独成课之后，新课底下就是这一章")
    check(!nest.chapters(in: "高数").contains("第一章"), "挪章：原来那门课里这一章没了")
    check(nest.atoms.first { $0.title == "反函数" }?.recognition.step == trackedStep,
          "挪章：进度一点不动")
    check(nest.isChapterMuted(subject: "函数专题", chapter: "第一章")
          && !nest.isChapterMuted(subject: "高数", chapter: "第一章"),
          "挪章：关着的章挪过去还是关着的，老地方的屏蔽记录清掉")

    check(nest.relocateChapter("第二章", from: "高数", to: "线代") != nil,
          "挪章：目标那一章里有同名知识点就不挪（「极限」两边都有）")
    check(nest.atoms.first { $0.title == "极限" && $0.subject == "高数" } != nil, "挪章：没挪成的一个字不动")

    if let one = nest.atoms.first(where: { $0.title == "复合函数" }) {
        check(nest.move(one, toSubject: "高数", chapter: "第二章") == nil, "挪知识点：挪进已有的一章")
        check(nest.atom(one.id)?.subject == "高数" && nest.atom(one.id)?.chapter == "第二章",
              "挪知识点：科目章节都换了")
    }
    if let one = nest.atoms.first(where: { $0.title == "极限" && $0.subject == "高数" }) {
        check(nest.move(one, toSubject: "线代", chapter: "第二章") != nil,
              "挪知识点：目标章里已有同名的就不挪")
    }
    if let one = nest.atoms.first(where: { $0.title == "反函数" }) {
        check(nest.move(one, toSubject: "高数", chapter: "第三章 新的") == nil
              && nest.chapters(in: "高数").contains("第三章 新的"),
              "挪知识点：挪进一个新名字，那一章就出现了")
        check(nest.isChapterMuted(subject: "高数", chapter: "第三章 新的"),
              "挪知识点：从关着的章挪进新章，新章也关着")
        check(nest.atom(one.id)?.recognition.step == trackedStep, "挪知识点：进度一点不动")
    }

    // 复制：内容和书上的题跟着走，进度从头开始，原来那条一个字不动。
    if let original = nest.atoms.first(where: { $0.title == "反函数" }) {
        nest.store(Item(atomID: original.id, kind: .judge, origin: .manual,
                        payload: .judge(statement: "书上的一道", isTrue: true, correction: "书上的一道"),
                        figure: "abc.png"))
        nest.store(Item(atomID: original.id, kind: .judge, origin: .derived,
                        payload: .judge(statement: "拼出来的一道", isTrue: true, correction: "拼出来的一道")))
        check(nest.copy(original, toSubject: "线代", chapter: "第一章") == nil, "复制：复制得成")
        let twin = nest.atoms.first { $0.title == "反函数" && $0.subject == "线代" }
        check(twin != nil && twin?.id != original.id, "复制：多出一条新的知识点")
        check(twin?.recognition.isNew == true && twin?.production.isNew == true, "复制：新的那条进度从头开始")
        check(nest.atom(original.id)?.recognition.step == trackedStep
              && nest.atom(original.id)?.subject == "高数", "复制：原来那条原地不动、进度不动")
        check(nest.items(of: twin?.id ?? UUID()).map(\.origin) == [.manual],
              "复制：书上的原题跟过去，代码拼的题不抄")
        check(nest.items(of: twin?.id ?? UUID()).first?.figure == "abc.png", "复制：原题的配图跟着过去")
        check(nest.copy(original, toSubject: "线代", chapter: "第一章") != nil, "复制：目标章里已经有同名的就不复制")
    }

    runFigures(check: check)
    runMistakes(check: check)
    runFlagged(check: check)
    runStudyPerItem(check: check)
    runSections(check: check)
    runUses(check: check)
    runRedo(check: check)
    runFreshQuizzes(check: check)
    runWords(check: check)

    nest.unmuteAll()
    UserDefaults.standard.removeObject(forKey: "subjectOrder")
    UserDefaults.standard.removeObject(forKey: "chapterOrder")
}
// MARK: - 原题配图

/// 中间那一点是不是黑的。拿来确认剪下来的是图，不是旁边的白纸。
private func centerIsDark(_ image: CGImage) -> Bool {
    var pixel = [UInt8](repeating: 255, count: 4)
    guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
    // 只画中间那一小块到 1×1 上
    let middle = CGRect(x: image.width / 2 - 2, y: image.height / 2 - 2, width: 4, height: 4)
    guard let spot = image.cropping(to: middle) else { return false }
    context.draw(spot, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return pixel[0] < 80
}

func runFigures(check: (Bool, String) -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("配图-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }

    // 一页白纸，从上往下 30%～50%、从左往右 20%～50% 是一块黑（这就是「图」）。
    let width = 1000, height = 1400
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
    // CGContext 的原点在左下角：「从上往下 30%～50%」= 从下往上 50%～70%。
    context.fill(CGRect(x: 200, y: 700, width: 300, height: 280))
    let pageName = try! Figures.save(context.makeImage()!, in: folder)
    let page = Figures.url(pageName, in: folder)

    let cut = Figures.crop(page: page, box: [0.2, 0.3, 0.5, 0.5])
    check(cut.map { abs($0.width - 340) <= 1 && abs($0.height - 336) <= 1 } == true,
          "配图：按比例剪书页，四周各多留 2% 的边")
    check(cut.map(centerIsDark) == true, "配图：剪下来的是那块图，不是上下颠倒的另一块白纸")
    check(Figures.crop(page: page, box: [200, 420, 500, 700]) == nil, "配图：位置写成像素（大于 1）就不剪，不猜")
    check(Figures.crop(page: page, box: [0.5, 0.3, 0.2, 0.5]) == nil, "配图：左右写反了就不剪")

    #if canImport(AppKit)
    let svg = #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 200 100"><rect x="50" y="25" width="100" height="50" fill="black"/></svg>"#
    let drawn = Figures.render(svg: svg)
    check(drawn.map { $0.width == 1200 && $0.height == 600 } == true, "配图：Claude 画的 SVG 按长边 1200 变成图片")
    check(drawn.map(centerIsDark) == true, "配图：画出来的图里看得见它画的东西")
    check(Figures.render(svg: "<svg 坏的") == nil, "配图：画坏了的 SVG 不硬变")
    #endif

    // 从 Claude 交来的 bundle 走一遍：剪的、画的、写坏的、留原图的、编的文件名。
    var root: [String: Any] = ["atoms": [[
        "title": "看图求极限", "page": 1,
        "items": [
            ["number": "1", "kind": "free", "prompt": "如图所示，求……", "figure": ["box": [0.2, 0.3, 0.5, 0.5]]],
            ["number": "2", "kind": "free", "prompt": "如图所示（画的）", "figure": ["svg": svg]],
            ["number": "3", "kind": "free", "prompt": "如图所示（框写坏了）", "figure": ["page": 1, "box": [0.9, 0.9, 0.1, 0.1]]],
            ["number": "4", "kind": "free", "prompt": "如图所示（留原图）", "figure": pageName],
            ["number": "5", "kind": "free", "prompt": "没有图的题", "figure": "它编的名字.png"],
            ["number": "6", "kind": "free", "prompt": "没有图的题"],
        ],
    ]]]
    let notes = Figures.attach(to: &root, pages: [page], directory: folder)
    let parsed = try? Importer.parse(JSONSerialization.data(withJSONObject: root))
    let byNumber = Dictionary((parsed?.items ?? []).map { ($0.payload.prompt, $0) }, uniquingKeysWith: { a, _ in a })
    let made = byNumber["如图所示，求……"]?.figure
    check(made != nil && FileManager.default.fileExists(atPath: Figures.url(made ?? "-", in: folder).path),
          "配图：剪好的图落成文件，题身上记着文件名")
    #if canImport(AppKit)
    check(byNumber["如图所示（画的）"]?.figure != nil, "配图：画的图也落成文件挂上")
    #endif
    check(byNumber["如图所示（框写坏了）"] == nil && notes.contains { $0.contains("第 3 题") },
          "配图：图没弄成的题整道拿掉，并且说出是哪一道")
    check(byNumber["如图所示（留原图）"]?.figure == pageName, "配图：写回待审里已有的图名，就留着那张图")
    check(byNumber["没有图的题"]?.figure == nil && parsed?.items.count == 5,
          "配图：编出来的文件名当没写，题照收")

    // 老题库里的题没有 figure 这个键 —— 照样读得出来。
    let old = #"{"id":"6A1F0C5E-1111-4222-8333-944455556666","atomID":"6A1F0C5E-1111-4222-8333-944455556667","kind":"judge","origin":"manual","payload":{"judge":{"statement":"x","isTrue":true,"correction":"x"}},"note":"","stats":{"shown":0,"firstTryHits":0,"totalSeconds":0,"flagged":false},"retired":false,"createdAt":0}"#
    let decoded = try? JSONDecoder().decode(Item.self, from: Data(old.utf8))
    check(decoded != nil && decoded?.figure == nil, "配图：没有 figure 的老题照样读得出来")
}

// MARK: - 错因与错题集

@MainActor
func runMistakes(check: (Bool, String) -> Void) {
    var atom = Atom(title: "导数的定义", kind: .concept)
    atom.subject = "高数"; atom.chapter = "第二章"
    let book = Item(atomID: atom.id, kind: .choice, origin: .manual,
                    payload: .choice(prompt: "书上的一道", options: ["甲", "乙"], answerIndex: 0))
    let other = Item(atomID: atom.id, kind: .recall, origin: .derived, payload: .recall(prompt: "写出定义", answer: "…"))
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func log(_ item: Item, _ mode: Mode, _ outcome: Outcome, after minutes: Double, overridden: Bool = false) -> ReviewLog {
        var made = ReviewLog(atomID: atom.id, itemID: item.id, mode: mode, kind: item.kind, outcome: outcome)
        made.at = start.addingTimeInterval(minutes * 60)
        made.overridden = overridden
        made.answer = "乙"
        return made
    }
    let firstWrong = log(book, .study, .wrong, after: 0)
    let secondWrong = log(book, .study, .half, after: 10)
    let laterRight = log(book, .study, .right, after: 20)
    let forgot = log(other, .drill, .wrong, after: 30)
    let atoms = [atom.id: atom]
    let items = [book.id: book, other.id: other]

    var mistakes: [UUID: Mistake] = [:]
    mistakes[firstWrong.id] = Mistake(logID: firstWrong.id, atomID: atom.id, itemID: book.id,
                                      reasons: ["confused"], note: "把乙当成了甲")
    mistakes[secondWrong.id] = Mistake(logID: secondWrong.id, atomID: atom.id, itemID: book.id,
                                       reasons: ["misread", "confused", "没有这个选项"])
    let entries = MistakeBook.collect(logs: [laterRight, forgot, secondWrong, firstWrong],
                                      mistakes: mistakes, atoms: atoms, items: items)
    let entry = entries.first { $0.id == book.id }
    check(entry?.times == 2, "错题集：练里答错和半对都算，同一道题归成一行、数出错了几次")
    check(entry?.lastWrong.id == secondWrong.id, "错题集：「你当时答的」取最近一次答错的那条")
    check(entry?.fixedLater == true, "错题集：错了之后又答对过，标出来但照样留着")
    check(entry?.reasons == [.confused, .misread], "错题集：历次错因并在一起、去重，认不出的选项丢掉")
    check(entry?.notes == ["把乙当成了甲"], "错题集：自己写的那句也带着")
    check(!entries.contains { $0.id == other.id },
          "错题集：刷里回忆题按「不认识」是没想起来，不算错题")

    mistakes[forgot.id] = Mistake(logID: forgot.id, atomID: atom.id, itemID: other.id, reasons: ["forgot"])
    check(MistakeBook.collect(logs: [forgot], mistakes: mistakes, atoms: atoms, items: items).count == 1,
          "错题集：刷里没想起来的，自己记了错因就算进来")
    check(MistakeBook.collect(logs: [log(book, .study, .wrong, after: 40, overridden: true)],
                              mistakes: [:], atoms: atoms, items: items).isEmpty,
          "错题集：按了「我觉得我答对了」的不算")
    let choiceWrong = ReviewLog(atomID: atom.id, itemID: book.id, mode: .drill, kind: .choice, outcome: .wrong)
    check(MistakeBook.collect(logs: [choiceWrong], mistakes: [:], atoms: atoms, items: items).count == 1,
          "错题集：刷里选择题答错的算")
    check(MistakeBook.collect(logs: [firstWrong], mistakes: [:], atoms: [:], items: items).isEmpty,
          "错题集：知识点已经删掉的那几道不列")
    check(MistakeBook.describe(entries, mistakes: mistakes).contains("记混了"),
          "错题集：写给 Claude 的那份里带着错因")

    // 落盘：只追加、以最后一次为准、不动进度、老格式照读。
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("错因-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let shelf = Library(directory: folder)
    shelf.replaceAll([atom])
    let before = shelf.atoms.first?.recognition
    var noted = Mistake(logID: firstWrong.id, atomID: atom.id, itemID: book.id, reasons: ["confused"])
    shelf.record(noted)
    shelf.record(noted)
    noted.reasons = ["misread"]
    noted.note = "看漏了「不」"
    shelf.record(noted)
    shelf.record(Mistake(logID: UUID(), atomID: atom.id))     // 从没记过、又是空的
    let lines = (try? String(contentsOf: shelf.mistakesURL, encoding: .utf8))?.split(separator: "\n").count
    check(lines == 2, "错因：跟上回一样不重写，空的不写，改了就往后追加一行")
    let reopened = Library(directory: folder)
    check(reopened.mistakes[firstWrong.id]?.reasons == ["misread"] && reopened.mistakes[firstWrong.id]?.note == "看漏了「不」",
          "错因：重开之后读到的是最后一次改的")
    check(shelf.atoms.first?.recognition == before, "错因：记错因一点不动进度")
    let old = #"{"logID":"6A1F0C5E-1111-4222-8333-944455556666","atomID":"6A1F0C5E-1111-4222-8333-944455556667"}"#
    check((try? JSONDecoder().decode(Mistake.self, from: Data(old.utf8)))?.isEmpty == true,
          "错因：只有编号的老记录照样读得出来")
}

// MARK: - 出得不好的题

@MainActor
func runFlagged(check: (Bool, String) -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("出得不好-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let shelf = Library(directory: folder)
    var atom = Atom(title: "反函数", kind: .concept)
    atom.subject = "高数"; atom.chapter = "第一章"
    shelf.replaceAll([atom])
    let book = Item(atomID: atom.id, kind: .choice, origin: .manual,
                    payload: .choice(prompt: "有毛病的一道", options: ["甲", "乙"], answerIndex: 0))
    shelf.store(book)
    check(shelf.question(for: atom, mode: .study, avoiding: nil)?.item.id == book.id, "出得不好：标之前照常出")

    let progress = shelf.atoms.first?.production
    shelf.flagItem(book, complaint: Complaint(reasons: ["twoAnswers"], note: "甲乙都对"))
    check(shelf.question(for: atom, mode: .study, avoiding: nil) == nil, "出得不好：标了先不出")
    check(shelf.flaggedItems().first?.item.complaint?.summary == "有两个答案都说得通、「甲乙都对」",
          "出得不好：原因跟着题存下来")
    check(shelf.atoms.first?.production == progress, "出得不好：标一下不动进度")

    // 做题做到一半标的：会话手里那份是标之前的，答完写回去不能把标记抹了。
    let log = ReviewLog(atomID: atom.id, itemID: book.id, mode: .study, kind: .choice, outcome: .right)
    shelf.apply(Verdict(atom: shelf.atoms[0], item: book, log: log, outcome: .right, firstTry: true))
    check(shelf.item(book.id, of: atom.id)?.stats.flagged == true, "出得不好：标完再答完那一道，标记还在")

    shelf.unflagItem(book)
    check(shelf.question(for: atom, mode: .study, avoiding: nil) != nil && shelf.flaggedItems().isEmpty,
          "出得不好：取消标记就照旧出")

    // Claude 改好的题从待审收下：新题换上，旧题记成改好了，不再列、也不再出。
    shelf.flagItem(book)
    let better = Item(atomID: atom.id, kind: .choice, origin: .manual,
                      payload: .choice(prompt: "改好的一道", options: ["甲", "乙"], answerIndex: 1))
    let inbox = Inbox(directory: folder)
    inbox.add([Pending(atom: shelf.atoms[0], items: [better], origin: "Claude 改的题", replacing: book)])
    _ = inbox.approve(inbox.pending[0], into: shelf)
    check(shelf.item(book.id, of: atom.id)?.complaint?.fixedAt != nil && shelf.flaggedItems().isEmpty,
          "出得不好：改好的收下之后，旧题不再列在「出得不好」里")
    check(shelf.question(for: atom, mode: .study, avoiding: nil)?.item.id == better.id,
          "出得不好：收下之后出的是改好的那道，旧的不出")
    check(shelf.atoms.count == 1 && shelf.atoms.first?.production == progress,
          "出得不好：换题不多出一条知识点、不动进度")

    // 原因写坏了也不能让整道题读不出来。
    var json = String(data: try! Library.encoder.encode(book), encoding: .utf8)!
    json = json.replacingOccurrences(of: "\"retired\"", with: "\"complaint\":{\"reasons\":5,\"note\":[]},\"retired\"")
    check((try? Library.decoder.decode(Item.self, from: Data(json.utf8))) != nil,
          "出得不好：原因那一格写坏了，题照样读得出来")
}

// MARK: - 练：每道书上的题各记各的进度

@MainActor
func runStudyPerItem(check: (Bool, String) -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("每道题-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    UserDefaults.standard.set(false, forKey: "migrated.studyPerItem")
    let shelf = Library(directory: folder)
    var atom = Atom(title: "建立函数关系式", kind: .procedure)
    atom.subject = "高数"; atom.chapter = "第一章"
    shelf.replaceAll([atom])
    let books = (1...3).map { n in
        Item(atomID: atom.id, kind: .free, origin: .manual,
             payload: .free(prompt: "第 \(n) 道", pointIDs: []))
    }
    books.forEach(shelf.store)
    let t0 = Date()

    // 一轮：三道都没做过，三道全出，按书上的顺序挨着出。
    let session = StudySession(title: "练", atoms: shelf.queue(.study, now: t0), source: shelf)
    check(session.queue.map(\.item.id) == books.map(\.id),
          "练：同一个知识点下到期的书上的题一轮全出，按书上的顺序")
    check(shelf.dueCount(.study, now: t0) == 3, "练：首页数的是到期的题，不是知识点")
    for outcome in [Outcome.right, .wrong] {
        if let verdict = session.submit(outcome, now: t0) { shelf.apply(verdict) }
    }
    let stored = { (id: UUID) in shelf.item(id, of: atom.id)?.studyTrack }
    check(stored(books[0].id)?.step == 1 && stored(books[1].id)?.step == 0 && stored(books[2].id)?.isNew == true,
          "练：三道各记各的 —— 第 1 道对、第 2 道错、第 3 道还没做")
    check((stored(books[1].id)?.dueAt ?? t0) > t0 && (stored(books[0].id)?.dueAt ?? t0) > t0,
          "练：一道答错只把那一道排到以后，另一道照它自己的排期")
    // 第 3 道没做完就退出了：下一轮照样出它，做过的两道今天不再出。
    let next = StudySession(title: "练", atoms: shelf.queue(.study, now: t0), source: shelf)
    check(next.queue.map(\.item.id) == [books[2].id],
          "练：还没做的那道下一轮接着出，今天做过的两道不再出")
    check(shelf.atoms.first?.isMastered == false, "练：只做对一道，这个知识点不算掌握")

    // 三道都到顶才算掌握。
    for book in books {
        var done = shelf.item(book.id, of: atom.id)!
        var track = Track(mode: .study)
        for _ in 0..<track.topStep { track.record(.known, now: t0) }
        done.track = track
        shelf.store(done)
        if book.id != books[2].id { check(shelf.atoms.first?.isMastered == false, "练：还有题没到顶就不算掌握") }
    }
    check(shelf.atoms.first?.isMastered == true, "练：每道书上的题都到顶，才算掌握")

    // Claude 改好的题收下：接着旧题的进度。
    let inherited = shelf.item(books[0].id, of: atom.id)?.track
    let better = Item(atomID: atom.id, kind: .free, origin: .manual, payload: .free(prompt: "改好的第 1 道", pointIDs: []))
    shelf.flagItem(books[0])
    let inbox = Inbox(directory: folder)
    inbox.add([Pending(atom: shelf.atoms[0], items: [better], origin: "Claude 改的题", replacing: books[0])])
    _ = inbox.approve(inbox.pending[0], into: shelf)
    check(shelf.item(better.id, of: atom.id)?.track == inherited && inherited != nil,
          "练：改好的题收下，接着旧题的进度 —— 是同一道题改对了")

    // 老题库：进度记在知识点头上，题身上没有 → 按流水重放到那道题身上，别的从头开始。
    let old = FileManager.default.temporaryDirectory.appendingPathComponent("老进度-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: old) }
    let legacy = Library(directory: old)
    var veteran = Atom(title: "判断奇偶性", kind: .procedure)
    veteran.production.record(.known, now: t0)
    legacy.replaceAll([veteran])
    let answered = Item(atomID: veteran.id, kind: .free, origin: .manual, payload: .free(prompt: "做过的", pointIDs: []))
    let untouched = Item(atomID: veteran.id, kind: .free, origin: .manual, payload: .free(prompt: "没做过的", pointIDs: []))
    legacy.store(answered); legacy.store(untouched)
    let log = ReviewLog(at: t0, atomID: veteran.id, itemID: answered.id, mode: .study, kind: .free, outcome: .right)
    legacy.apply(Verdict(atom: veteran, item: answered, log: log, outcome: .right, firstTry: true))
    // 刚才 store 会按题重新汇总；把知识点的老进度原样写回去，模拟升级之前的文件。
    var restored = legacy.atoms[0]
    restored.production = veteran.production
    legacy.update(restored)
    legacy.saveNow()
    UserDefaults.standard.set(false, forKey: "migrated.studyPerItem")
    let upgraded = Library(directory: old)
    check(upgraded.item(answered.id, of: veteran.id)?.track?.step == 1,
          "搬家：流水里做对过的那道题，拿到了自己的进度")
    check(upgraded.item(untouched.id, of: veteran.id)?.track == nil, "搬家：没做过的那道从头开始")
    check(upgraded.atom(veteran.id)?.production.dueAt == .distantPast,
          "搬家：知识点下还有没做过的题，下一轮就能出它")
    upgraded.saveNow()
    let reopened = Library(directory: old)
    check(reopened.item(answered.id, of: veteran.id)?.track?.step == 1, "搬家：重开之后每道题的进度还在")
    UserDefaults.standard.set(true, forKey: "migrated.studyPerItem")
}

// MARK: - 节

@MainActor
func runSections(check: (Bool, String) -> Void) {
    check(Library.sectionNumber("1.3 函数") == [1, 3], "节：「1.3 函数」认得出编号 1.3")
    check(Library.sectionNumber("第三节 映射") == [3], "节：「第三节」认得出 3")
    check(Library.sectionNumber("第十二节") == [12] && Library.sectionNumber("二十三") == [23], "节：中文数字十二、二十三")
    check(Library.sectionNumber("附录") == nil, "节：没编号的认不出，不硬凑")
    check(Library.orderedSections(["1.10 极限", "附录", "1.2 映射", "1.1 集合"]) == ["1.1 集合", "1.2 映射", "1.10 极限", "附录"],
          "节：按书上的编号排（1.10 在 1.2 后面），没编号的排最后")

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("节-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let shelf = Library(directory: folder)
    var atom = Atom(title: "函数的定义", kind: .concept)
    atom.subject = "高数"; atom.chapter = "第一章"
    atom.recognition.record(.known)
    shelf.replaceAll([atom])
    let book = Item(atomID: atom.id, kind: .free, origin: .manual, payload: .free(prompt: "书上的", pointIDs: []))
    shelf.store(book)
    let progress = shelf.atoms[0].recognition

    // 待审里「只改标注」的那种收下：只换节，内容、题、进度不动，题不多出一份。
    let inbox = Inbox(directory: folder)
    inbox.add([Pending(atom: shelf.atoms[0], items: [book], origin: "Claude 分节",
                       edits: PendingEdits(section: "1.3 函数", fromSection: ""))])
    inbox.approveBatch(inbox.pending[0].batch, into: shelf)
    check(shelf.atoms[0].section == "1.3 函数", "节：只改标注的那批收下，节名换上了")
    check(shelf.items(of: atom.id).count == 1 && shelf.atoms[0].recognition == progress,
          "节：只改标注收下，题不多出一份、进度不动")
    check(shelf.sections(in: "高数", chapter: "第一章") == ["1.3 函数"], "节：这一章列得出这一节")

    // 再导一次同一条：没写节 → 原来的留着；写了新节 → 换掉，进度照旧。
    var again = Atom(title: "函数的定义", kind: .concept)
    again.subject = "高数"; again.chapter = "第一章"
    shelf.merge(atoms: [again], items: [])
    check(shelf.atoms.count == 1 && shelf.atoms[0].section == "1.3 函数", "节：再导一次没写节，原来分好的留着")
    again.section = "1.2 映射"
    shelf.merge(atoms: [again], items: [])
    check(shelf.atoms.count == 1 && shelf.atoms[0].section == "1.2 映射" && shelf.atoms[0].recognition == progress,
          "节：再导一次写了新节就换掉，还是同一条、进度不动")

    shelf.renameSection("1.2 映射", to: "1.2 映射与函数", subject: "高数", chapter: "第一章")
    check(shelf.atoms[0].section == "1.2 映射与函数", "节：改节名，底下的知识点跟着走")

    // 节能单独关掉（用户 2026-10-19 要的）：关了就不进刷和练，进度不动；改名、改章名都跟着走。
    shelf.toggleSectionMuted("高数", "第一章", "1.2 映射与函数")
    check(!shelf.inScope(shelf.atoms[0]) && shelf.atomsInScope.isEmpty && shelf.atoms[0].recognition == progress,
          "节：关掉的这一节不进今天的刷和练，进度不动")
    check(shelf.hasMuted, "节：关了一节，首页要说「这次只刷 N 个」")
    shelf.renameSection("1.2 映射与函数", to: "1.2 映射", subject: "高数", chapter: "第一章")
    check(!shelf.inScope(shelf.atoms[0]), "节：改了节名，关着的还关着（不会自己变回全刷）")
    shelf.renameChapter("第一章", to: "第一章 函数", in: "高数")
    check(!shelf.inScope(shelf.atoms[0]), "节：改了章名，这一节关着的还关着")
    shelf.toggleSectionMuted("高数", "第一章 函数", "1.2 映射")
    check(shelf.inScope(shelf.atoms[0]) && shelf.mutedSections.isEmpty, "节：再点一下放回来")
    shelf.renameChapter("第一章 函数", to: "第一章", in: "高数")
    shelf.move(shelf.atoms[0], toSubject: "高数", chapter: "第二章")
    check(shelf.atoms[0].section.isEmpty, "节：挪到别的章，节名清空（那一章没这一节）")

    let old = #"{"title": "老知识点", "subject": "高数", "chapter": "第一章"}"#
    check((try? Library.decoder.decode(Atom.self, from: Data(old.utf8)))?.section == "", "节：老文件没有节，照读、算没分节")
    let draft = #"{"atoms": [{"title": "新的", "section": " 1.1 集合 "}]}"#
    check((try? Importer.parse(Data(draft.utf8)))?.atoms.first?.section == "1.1 集合", "节：导入时认 section，去掉两头空格")

    // 预习 / 复习（用户 2026-10-20 要的）：记在每条上，不改章名；复习再抽时同一条更新、进度接着。
    check((try? Library.decoder.decode(Atom.self, from: Data(old.utf8)))?.prep == nil, "预习复习：老文件没有这一项，照读")
    let prepped = #"{"atoms": [{"title": "新的", "prep": "预习"}, {"title": "另一条", "prep": "瞎写"}]}"#
    let parsedPrep = try? Importer.parse(Data(prepped.utf8))
    check(parsedPrep?.atoms.first?.prep == .preview && parsedPrep?.atoms.last?.prep == nil && parsedPrep?.atoms.count == 2,
          "预习复习：导入认中文写法，写坏了当没写、不丢那一条")
    var preview = Atom(title: "函数的定义", kind: .concept)
    preview.subject = "高数"; preview.chapter = "第二章"; preview.prep = .preview
    shelf.merge(atoms: [preview], items: [])
    check(shelf.atoms.count == 1 && shelf.atoms[0].prep == .preview, "预习复习：预习抽的那条记上「预习」")
    var review = preview
    review.id = UUID(); review.prep = .review; review.statement = "复习时重写的"
    shelf.merge(atoms: [review], items: [])
    check(shelf.atoms.count == 1 && shelf.atoms[0].prep == .review && shelf.atoms[0].recognition == progress
          && shelf.atoms[0].statement == "复习时重写的",
          "预习复习：复习时再抽同一条，还是同一条、内容更新、进度接着、标记换成复习")
    var plain = review
    plain.id = UUID(); plain.prep = nil
    shelf.merge(atoms: [plain], items: [])
    check(shelf.atoms[0].prep == .review, "预习复习：再导一次没说，原来的标记留着")
}

// MARK: - 书上的题用到了哪几条知识点

@MainActor
func runUses(check: (Bool, String) -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("用到-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let shelf = Library(directory: folder)
    var even = Atom(title: "偶函数的定义", kind: .concept)
    even.subject = "高数"; even.chapter = "第一章"
    even.recognition.record(.known)
    var other = Atom(title: "偶函数的定义", kind: .concept)        // 别的课里的同名，不许认错
    other.subject = "线代"; other.chapter = "第一章"
    shelf.replaceAll([even, other])
    let progress = shelf.atom(even.id)?.recognition

    // 新抽的：题里写标题，收下那一刻换成 id；同一批新来的也认；找不到的丢掉；题挂的那条不算。
    let draft = #"""
    {"subject": "高数", "chapter": "第一章", "atoms": [
      {"title": "奇函数的定义", "statement": "f(-x)=-f(x)"},
      {"title": "判断函数的奇偶性", "items": [
        {"kind": "free", "prompt": "判断 x·sin x 的奇偶性", "note": "偶函数",
         "uses": ["偶函数的定义", "奇函数的定义", "判断函数的奇偶性", "没有这一条"]},
        {"kind": "free", "prompt": "第二道", "note": "解答", "uses": "偶函数的定义、奇函数的定义"}
      ]}
    ]}
    """#
    guard let parsed = try? Importer.parse(Data(draft.utf8)) else { check(false, "用到：样例读不出来"); return }
    check(parsed.items.first?.usesTitles?.count == 4, "用到：导入时先按标题记下来")
    check(parsed.items.last?.usesTitles == ["偶函数的定义", "奇函数的定义"], "用到：写成一个字符串、用顿号隔开也认")
    shelf.merge(atoms: parsed.atoms, items: parsed.items)
    let odd = shelf.atoms.first { $0.title == "奇函数的定义" }
    let label = shelf.atoms.first { $0.title == "判断函数的奇偶性" }
    let book = label.flatMap { shelf.items(of: $0.id).first }
    check(book?.uses == [even.id, odd?.id].compactMap { $0 },
          "用到：收下时换成同一门课里的那几条（同一批新来的也算），找不到的和题自己挂的那条不算")
    check(book?.usesTitles == nil, "用到：收下之后标题那一格清空，题库里不留")
    check(shelf.atom(even.id)?.recognition == progress, "用到：标了用到不动那条知识点的进度")

    // 补标注：只改标注的待审收下，题身上的「用到」换上，题不多出一份。
    guard let label, var second = shelf.items(of: label.id).last else { check(false, "用到：找不到第二道"); return }
    second.uses = nil
    shelf.store(second)
    let count = shelf.items(of: label.id).count
    let inbox = Inbox(directory: folder)
    inbox.add([Pending(atom: label, items: [second], origin: "Claude 补标注",
                       edits: PendingEdits(uses: [second.id.uuidString: [even.id]]))])
    _ = inbox.approve(inbox.pending[0], into: shelf)
    check(shelf.item(second.id, of: label.id)?.uses == [even.id] && shelf.items(of: label.id).count == count,
          "用到：补标注收下，题身上换上了、题不多出一份")

    // 错题集按知识点归拢：两道错题都用到「偶函数的定义」，它被牵连 2 道。
    let logs = [book, shelf.item(second.id, of: label.id)].compactMap { $0 }.map { item in
        ReviewLog(atomID: label.id, itemID: item.id, mode: .study, kind: .free, outcome: .wrong)
    }
    let entries = MistakeBook.collect(logs: logs, mistakes: [:],
                                      atoms: Dictionary(uniqueKeysWithValues: shelf.atoms.map { ($0.id, $0) }),
                                      items: Dictionary(uniqueKeysWithValues: shelf.items(of: label.id).map { ($0.id, $0) }))
    let groups = MistakeBook.byKnowledge(entries)
    check(groups.first?.atomID == even.id && groups.first?.entries.count == 2,
          "用到：错题集按知识点归拢，被两道错题用到的那条数出来是 2、排最前")
    check(!groups.contains { $0.atomID == label.id }, "用到：书上的题挂的题型标签不算被牵连")
    check(MistakeBook.describe(entries, mistakes: [:], atoms: Dictionary(uniqueKeysWithValues: shelf.atoms.map { ($0.id, $0) }))
            .contains("这题用到的知识点：「偶函数的定义」"), "用到：Claude 读错题集时看得见每道题用到哪几条")

    // 复制到别的章：「用到」跟着走。
    _ = shelf.copy(label, toSubject: "高数", chapter: "第二章")
    let twin = shelf.atoms.first { $0.chapter == "第二章" && $0.title == label.title }
    check(twin.map { shelf.items(of: $0.id).allSatisfy { !($0.uses ?? []).isEmpty } } == true, "用到：复制出去的题照样带着")

    // 老题：存的时候根本没有这一格。
    let plain = Item(atomID: label.id, kind: .free, origin: .manual, payload: .free(prompt: "老题", pointIDs: []))
    let json = String(data: try! Library.encoder.encode(plain), encoding: .utf8)!
    check(!json.contains("\"uses\"") && (try? Library.decoder.decode(Item.self, from: Data(json.utf8)))?.uses == nil,
          "用到：老题没有这一格，照读")
}

// MARK: - 错题重练
@MainActor
func runRedo(check: (Bool, String) -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("重练-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let shelf = Library(directory: folder)
    var atom = Atom(title: "函数的奇偶性", kind: .concept)
    atom.subject = "高数"; atom.chapter = "第一章"
    shelf.replaceAll([atom])
    let now = Date()
    var books = (1...4).map { n in
        Item(atomID: atom.id, kind: .choice, origin: .manual,
             payload: .choice(prompt: "第 \(n) 道", options: ["甲", "乙"], answerIndex: 0))
    }
    books[0].stats.lastShownAt = now.addingTimeInterval(-3 * 24 * 3600)   // 三天前错的
    books[1].stats.lastShownAt = now                                       // 今天刚错的
    books[2].stats.flagged = true                                          // 标了出得不好
    books[3].stats.lastShownAt = now.addingTimeInterval(-2 * 24 * 3600)
    books.forEach(shelf.store)
    var logs = books.map { book in
        var made = ReviewLog(atomID: atom.id, itemID: book.id, mode: .study, kind: .choice, outcome: .wrong)
        made.at = book.stats.lastShownAt ?? now
        return made
    }
    logs.append(ReviewLog(atomID: atom.id, itemID: UUID(), mode: .drill, kind: .judge, outcome: .wrong))
    let entries = MistakeBook.collect(logs: logs, mistakes: [:], atoms: [atom.id: atom],
                                      items: Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) }))
    let plan = MistakeBook.redo(entries, now: now)
    check(Set(plan.items) == [books[0].id, books[3].id],
          "错题重练：练那摞只出以前错的书上的题，今天刚错的、标了出得不好的不出")
    check(plan.today == 1, "错题重练：今天刚做过的数出来，界面上好说「明天再练」")
    check(plan.atoms == [atom.id], "错题重练：刷里错的，重刷的是那条知识点")

    let session = StudySession(title: "错题重练", questions: shelf.redoQuestions([books[3].id, books[0].id]),
                               source: shelf, isCram: true)
    check(session.queue.map(\.item.id) == [books[3].id, books[0].id],
          "错题重练：点名的那几道照点名的顺序出，不管到没到期")
    if let verdict = session.submit(.right, now: now) { shelf.apply(verdict) }
    check(shelf.item(books[3].id, of: atom.id)?.studyTrack.isNew == false,
          "错题重练：做了就照常记进度，跟突击一样")
    check(shelf.redoQuestions([books[2].id]).isEmpty, "错题重练：库里标了出得不好的，点了名也不出")
}

// MARK: - 刷里的题尽量每次都是新的
@MainActor
func runFreshQuizzes(check: (Bool, String) -> Void) {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("新题-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let shelf = Library(directory: folder)
    var atom = Atom(title: "偶函数的定义", kind: .concept)
    atom.subject = "高数"; atom.chapter = "第一章"
    atom.statement = "定义域关于原点对称且 f(-x)=f(x) 的函数叫偶函数"
    atom.quizzes = ["第一道", "第二道", "第三道"].map { text in
        Quiz(kind: .judge, payload: .judge(statement: text, isTrue: true, correction: ""))
    }
    shelf.replaceAll([atom])
    let statement = { (q: Question?) -> String in
        if case .judge(let text, _, _)? = q?.item.payload { return text }
        return ""
    }
    let firstRound = (0..<3).map { _ in statement(shelf.question(for: atom, kind: .judge)) }
    check(Set(firstRound) == ["第一道", "第二道", "第三道"], "新题：出题老师写的几道，没见过的一道一道先出")

    // 都见过了：第二道上次答错，另外两道答对过（第一道隔得最久）。
    let day: TimeInterval = 24 * 3600
    for var item in shelf.items(of: atom.id) {
        let text = statement(Question(atom: atom, item: item))
        let ago: Double = text == "第一道" ? 5 : text == "第二道" ? 2 : 3
        item.stats.record(correct: text != "第二道", firstTry: true, seconds: 3, now: Date().addingTimeInterval(-ago * day))
        shelf.store(item)
    }
    check(statement(shelf.question(for: atom, kind: .judge)) == "第二道",
          "新题：都见过之后，只有上次答错的那道原样再出（哪怕它不是隔得最久的）")
    for var item in shelf.items(of: atom.id) where statement(Question(atom: atom, item: item)) == "第二道" {
        item.stats.record(correct: true, firstTry: true, seconds: 3, now: Date().addingTimeInterval(-day))
        shelf.store(item)
    }
    check(statement(shelf.question(for: atom, kind: .judge)) == "第一道",
          "新题：一道都没错着的，挑隔得最久没见的那道")

    var old = ItemStats()
    old.shown = 2; old.firstTryHits = 1
    check(old.missed, "新题：老题没记上次对错，答过却没全一遍过的算栽过")
}

/// 背单词（用户 2026-10-21 要的）：Notion 生词本里的词，释义照 Mac 自带的牛津英汉抄，刷法跟扇贝一样 —— 只有闪卡。
func runWords(check: (Bool, String) -> Void) {
    let bundle = """
    {"atoms": [{"title": "fiery", "kind": "word", "phonetic": "/ˈfaɪ(ə)ri/", "section": "2026-10-21 导入",
      "example": "He has a fiery temper.",
      "statement": "adj. ① 燃烧着的 ② 暴躁的 ★\\n例：He has a fiery temper. 他脾气火爆。",
      "quiz": [{"kind": "judge", "statement": "a fiery temper 指火爆脾气", "isTrue": true}]}]}
    """
    guard let parsed = try? Importer.parse(Data(bundle.utf8)), let word = parsed.atoms.first else {
        check(false, "单词：生词那份 bundle 读得出来"); return
    }
    check(word.kind == .word && word.phonetic == "/ˈfaɪ(ə)ri/" && word.example == "He has a fiery temper.",
          "单词：种类、音标、提示用的例句照收")
    check(word.availableKinds(in: .drill) == [.recall], "单词：只刷闪卡 —— 不出判断、选择、自述")
    check(word.quizzes.isEmpty, "单词：写了判断选择题也不收（刷不到，留着只占地方）")
    if case .recall(let prompt, let answer)? = ItemFactory.make(.recall, for: word, pool: [])?.payload {
        check(prompt == "fiery 是什么意思？" && answer == word.statement, "单词：闪卡的背面是整条词条")
    } else {
        check(false, "单词：闪卡的背面是整条词条")
    }
    let encoded = try? JSONEncoder().encode(word)
    let back = encoded.flatMap { try? JSONDecoder().decode(Atom.self, from: $0) }
    check(back?.kind == .word && back?.phonetic == word.phonetic && back?.example == word.example,
          "单词：存进去再读出来，种类、音标、例句都在")
    let old = try? JSONDecoder().decode(Atom.self, from: Data(#"{"title": "老知识点"}"#.utf8))
    check(old?.phonetic == "" && old?.example == "" && old?.kind == .concept, "单词：没有音标、例句那两格的老知识点照读")
}
