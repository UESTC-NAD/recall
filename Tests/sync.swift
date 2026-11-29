import Foundation

/// 手机上刷、Mac 上收题，两边指着云盘里同一个文件夹（用户 2026-10-16 定的用法）。
/// 两个 `Library` 开在同一个目录上，就是「手机那份」和「Mac 那份」。
@MainActor
func runSync() {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-同步-\(UUID().uuidString.prefix(6))")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    var odd = Atom(title: "奇函数的定义"); odd.subject = "高数"; odd.chapter = "第一章"
    var even = Atom(title: "偶函数的定义"); even.subject = "高数"; even.chapter = "第一章"
    var doomed = Atom(title: "要删掉的"); doomed.subject = "高数"; doomed.chapter = "第一章"

    let mac = Library(directory: dir)
    mac.replaceAll([odd, even, doomed])
    mac.saveNow()
    let phone = Library(directory: dir)
    check(phone.atoms.count == 3, "同步：手机打开就是 Mac 那份题库")

    // Mac 收下一批新题、删掉一条；手机这边同时答了一道（改的是进度），还没存。
    var fresh = Atom(title: "周期函数的定义"); fresh.subject = "高数"; fresh.chapter = "第一章"
    mac.add([fresh])
    mac.remove(mac.atom(doomed.id)!)
    mac.saveNow()

    var answered = phone.atom(odd.id)!
    answered.recognition.record(.known, now: .now)
    phone.update(answered)
    phone.saveNow()

    let reread = Library(directory: dir)
    check(reread.atom(fresh.id) != nil,
          "同步：手机答完一道写回去，Mac 刚收下的那条新题**不能被盖掉**")
    check(reread.atom(odd.id)?.recognition.isNew == false,
          "同步：手机上答的那一道进度留着")
    check(reread.atom(doomed.id) == nil,
          "同步：Mac 删掉的、手机没动过的，手机写回去时别把它捡回来")
    check(reread.atoms.filter { $0.id == odd.id }.count == 1, "同步：合并之后一条都不重复")

    // 手机这边什么都没改，Mac 又收了一条：手机回到前台就该看见，不用重开。
    var another = Atom(title: "有界函数的定义"); another.subject = "高数"; another.chapter = "第一章"
    mac.syncFromDisk()
    mac.add([another])
    mac.saveNow()
    phone.syncFromDisk()
    check(phone.atom(another.id) != nil, "同步：手机回到前台，Mac 刚收下的当场冒出来")
    check(phone.atom(odd.id)?.recognition.isNew == false, "同步：重读之后手机自己答过的进度还在")

    // 手机刚答完一道就切到后台：攒着没写的立刻写掉。
    var again = phone.atom(even.id)!
    again.recognition.record(.known, now: .now)
    phone.update(again)
    phone.flush()
    check(Library(directory: dir).atom(even.id)?.recognition.isNew == false,
          "同步：切到后台那一下就落盘，不等那 400 毫秒（手机上切走之后 App 随时可能被收掉）")

    // 合并规则本身：这边删了的不捡回来；那边删了、这边改过的留着。
    let a = Atom(title: "甲"), b = Atom(title: "乙")
    var bChanged = b; bChanged.statement = "改过"
    let base = [a.id: a, b.id: b]
    check(Library.merge(ours: [b], base: base, theirs: [a, b]).map(\.id) == [b.id],
          "合并：这边删了的，那边没动过，就不从那边捡回来")
    check(Library.merge(ours: [a, bChanged], base: base, theirs: [a]).map(\.id) == [a.id, b.id],
          "合并：那边删了、这边改过的留着 —— 多一条比丢进度好")
}
