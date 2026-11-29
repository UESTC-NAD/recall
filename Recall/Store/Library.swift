import Foundation
import Observation

/// 全部知识点 + 题目 + 作答流水。整个 App 只有这一个真数据源。
///
/// 存成普通文件，不上数据库：几百个知识点也就几百 KB，
/// 文件的好处是随时能打开看、能备份、能手改、能塞进 iCloud Drive 当同步。
///
/// 它同时是出题源（`QuestionSource`）：**先从库里捞合适的题，捞不到才现造**，
/// 造出来的立刻落库。题目留着才知道哪道反复坑人、哪道出得烂。
@MainActor
@Observable
final class Library: QuestionSource {
    private(set) var atoms: [Atom] = []
    /// 题目按知识点分桶，出题时要按 atomID 查，用字典省得每次扫全表。
    private(set) var items: [UUID: [Item]] = [:]
    /// 最近的作答流水（只留尾巴，用来做当天互斥和最近出过的题判重）。
    private(set) var recentLogs: [ReviewLog] = []
    /// 答错之后记的错因，按作答（`ReviewLog.id`）找。整份都在内存里：一条几十个字节，攒一年也就几百 KB。
    private(set) var mistakes: [UUID: Mistake] = [:]
    var errorMessage: String?

    private var saveTask: Task<Void, Never>?

    /// 上一次读 / 写 `knowledge.json` 时文件的修改时间，和那一刻的内容。
    /// 对不上 = 另一台机器动过它（手机上刷、Mac 上收题，两边指着云盘里同一个文件夹）。
    /// 留着那一刻的内容是为了合并时分得清「哪几条是我改的、哪几条是那边改的」，见 `Library.merge`。
    private var stamp: Date?
    private var baseAtoms: [UUID: Atom] = [:]
    private var baseItems: [UUID: Item] = [:]

    init(directory: URL? = nil) {
        self.directory = directory ?? Library.defaultDirectory
        let defaults = UserDefaults.standard
        // `integer(forKey:)` 缺键时返回 0，而 0 在复习上限里是「不限」的意思，
        // 区分不开，所以走 object。
        dailyNewLimit = defaults.object(forKey: Keys.newLimit) as? Int ?? 10
        dailyReviewLimit = defaults.object(forKey: Keys.reviewLimit) as? Int ?? 60
        streakDays = defaults.integer(forKey: Keys.streakDays)
        lastFinishedDay = defaults.string(forKey: Keys.lastFinishedDay) ?? ""
        mutedSubjects = Set(defaults.stringArray(forKey: Keys.mutedSubjects) ?? [])
        collapsedSubjects = Set(defaults.stringArray(forKey: Keys.collapsedSubjects) ?? [])
        subjectOrder = defaults.stringArray(forKey: Keys.subjectOrder) ?? []
        chapterOrder = (defaults.dictionary(forKey: Keys.chapterOrder) as? [String: [String]]) ?? [:]
        mutedChapters = Set(defaults.stringArray(forKey: Keys.mutedChapters) ?? [])
        load()
        carryProgressAcrossSplit()
        splitStudyProgressByItem()
    }

    /// 一次性搬家：练的进度从知识点头上搬到每道书上的题身上（2026-10-16，见 `Item.track`）。
    ///
    /// 流水里每一行练的作答都带着题号（从第一天起就带），所以按时间顺序在**那道题**的进度上
    /// 重放一遍，就是它本来该有的样子。「合上书复述」那几行不算 —— 它们本来就不动进度。
    /// 对不上流水的（知识点有进度，可流水里找不到是哪道）：最近露过面的那道接知识点的进度，别的从头开始。
    /// 宁可保守：重放出来的到期时间不晚于知识点原来那个 —— 多复习一次没关系，排远了会忘。
    private func splitStudyProgressByItem() {
        let key = "migrated.studyPerItem"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard !atoms.isEmpty else { return }
        let logs = MistakeBook.loadLogs(reviewsURL, decoder: Library.decoder)
            .filter { $0.mode == .study && $0.kind != .recall && $0.itemID != nil }
            .sorted { $0.at < $1.at }
        let byItem = Dictionary(grouping: logs) { $0.itemID! }
        for atom in atoms {
            var bucket = items(of: atom.id)
            var touched = false
            for index in bucket.indices where bucket[index].origin == .manual && bucket[index].track == nil {
                guard let history = byItem[bucket[index].id] else { continue }
                var track = Track(mode: .study)
                for log in history {
                    switch log.outcome {
                    case .right: track.record(.known, now: log.at)
                    case .half: track.record(.fuzzy, now: log.at)
                    case .wrong, .skipped: track.record(.unknown, now: log.at)
                    }
                    track.lastKind = log.kind
                }
                if !atom.production.isNew, atom.production.dueAt < track.dueAt { track.dueAt = atom.production.dueAt }
                bucket[index].track = track
                touched = true
            }
            if !touched, !atom.production.isNew,
               let last = bucket.indices.filter({ bucket[$0].origin == .manual && bucket[$0].stats.lastShownAt != nil })
                   .max(by: { bucket[$0].stats.lastShownAt! < bucket[$1].stats.lastShownAt! }) {
                bucket[last].track = atom.production
                touched = true
            }
            if touched { items[atom.id] = bucket }
            refreshStudySummary(atom.id)
        }
        scheduleSave()
    }

    /// 一次性搬家：分界线从「题型」换成「来源」那一次。
    ///
    /// 改之前，遮挡回忆和自述算**练**的题型，它们挣来的进度记在练那条轨上。
    /// 改之后它们归刷 —— 那些进度不能就这么作废，按比例搬到刷那条轨上。
    /// 只往上提、不往下压，跟「练答对了顺带把刷提上来」是同一条规矩，
    /// 只是这次一次性补算。**档位不动**（见 `Track.carryStep`）。
    private func carryProgressAcrossSplit() {
        let key = "migrated.sourceSplit"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        guard !atoms.isEmpty else { return }
        var moved = false
        for index in atoms.indices {
            let before = atoms[index].recognition.step
            atoms[index].recognition.carryStep(from: atoms[index].production)
            if atoms[index].recognition.step != before { moved = true }
        }
        if moved { scheduleSave() }
    }

    // MARK: - 每天的量

    /// 每天最多学几个新知识点。借债要有节制 —— 今天学一堆，后面几天全是复习。
    var dailyNewLimit: Int {
        didSet { UserDefaults.standard.set(dailyNewLimit, forKey: Keys.newLimit) }
    }

    /// 每天最多复习几个。0 = 不限（到期多少做多少）。
    var dailyReviewLimit: Int {
        didSet { UserDefaults.standard.set(dailyReviewLimit, forKey: Keys.reviewLimit) }
    }

    /// 连续多少天把当天的账清完了。
    private(set) var streakDays: Int
    private var lastFinishedDay: String

    /// 今天已经学了几个新的、复习了几个。
    ///
    /// 从作答流水里数，不另外存一份 —— 多一份状态就多一个对不上的机会。
    func todayDone(now: Date = .now, calendar: Calendar = .current) -> (learned: Int, reviewed: Int) {
        var learned = Set<UUID>()
        var reviewed = Set<UUID>()
        for log in recentLogs where log.mode == .drill && calendar.isDate(log.at, inSameDayAs: now) {
            if log.wasNew == true { learned.insert(log.atomID) } else { reviewed.insert(log.atomID) }
        }
        // 今天既当新的学过、又被当复习问过的，算新学。
        reviewed.subtract(learned)
        return (learned.count, reviewed.count)
    }

    /// 今天还能学几个新的、还能复习几个（只看配额，不看有没有货）。
    func quotaLeft(now: Date = .now) -> (new: Int, review: Int) {
        let done = todayDone(now: now)
        let newLeft = max(0, dailyNewLimit - done.learned)
        let reviewLeft = dailyReviewLimit == 0 ? Int.max : max(0, dailyReviewLimit - done.reviewed)
        return (newLeft, reviewLeft)
    }

    /// 今天实际还剩多少要做 —— 配额和库存取小的那个。首页显示的就是它。
    func todayPlan(now: Date = .now) -> (newLeft: Int, reviewLeft: Int) {
        let quota = quotaLeft(now: now)
        let excluded = excludedToday(for: .drill, now: now)
        let usable = atomsInScope.filter {
            Scheduler.hasQuestions($0, mode: .drill, stocked: stocked(.drill)) && !excluded.contains($0.id)
        }
        let due = usable.filter { !$0.recognition.isNew && $0.recognition.dueAt <= now }.count
        let fresh = usable.filter(\.recognition.isNew).count
        return (min(fresh, quota.new), min(due, quota.review))
    }

    /// 「再学一组」该出哪些（见 `Scheduler.extraGroup`）。一组的个数跟「每天新学」一样；
    /// 新学设成 0（不学新的）时按 10 个一组 —— 那是不想多借债，不是不想多复习。
    func extraGroup(now: Date = .now) -> (fresh: [Atom], ahead: [Atom]) {
        let drilledToday = Set(Scheduler.touchedToday(recentLogs, now: now).filter { $0.value == .drill }.map(\.key))
        return Scheduler.extraGroup(atoms: atomsInScope, size: dailyNewLimit > 0 ? dailyNewLimit : 10, now: now,
                                    excluding: excludedToday(for: .drill, now: now),
                                    touchedToday: drilledToday, stocked: stocked(.drill))
    }

    /// 今天的账清完了就记一天，隔一天没做就断。
    private func refreshStreak(now: Date, calendar: Calendar = .current) {
        let plan = todayPlan(now: now)
        guard plan.newLeft == 0, plan.reviewLeft == 0 else { return }
        // 今天一题没做也算「清完」是不对的，至少得动过手。
        guard recentLogs.contains(where: { $0.mode == .drill && calendar.isDate($0.at, inSameDayAs: now) })
        else { return }

        let today = Library.dayKey(now)
        guard lastFinishedDay != today else { return }
        let yesterday = Library.dayKey(calendar.date(byAdding: .day, value: -1, to: now) ?? now)
        streakDays = lastFinishedDay == yesterday ? streakDays + 1 : 1
        lastFinishedDay = today
        UserDefaults.standard.set(streakDays, forKey: Keys.streakDays)
        UserDefaults.standard.set(lastFinishedDay, forKey: Keys.lastFinishedDay)
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }

    private enum Keys {
        static let newLimit = "dailyNewLimit"
        static let reviewLimit = "dailyReviewLimit"
        static let streakDays = "streakDays"
        static let lastFinishedDay = "lastFinishedDay"
        static let mutedChapters = "mutedChapters"
        static let mutedSubjects = "mutedSubjects"
        static let collapsedSubjects = "collapsedSubjects"
        static let collapsedSections = "collapsedSections"
        static let mutedSections = "mutedSections"
        static let subjectOrder = "subjectOrder"
        static let chapterOrder = "chapterOrder"
    }

    // MARK: - 位置

    let directory: URL

    /// 数据目录由 `DataLocation` 说了算 —— 可以指到 iCloud 云盘上，换台机器接着做。
    static var defaultDirectory: URL { DataLocation.current }

    var knowledgeURL: URL { directory.appendingPathComponent("knowledge.json") }
    var reviewsURL: URL { directory.appendingPathComponent("reviews.jsonl") }
    var mistakesURL: URL { directory.appendingPathComponent("mistakes.jsonl") }

    // MARK: - 读写

    /// 落盘格式。摊平成两个数组，人能读、能手改、diff 也看得懂。
    ///
    /// 读的时候**逐条解码，坏的那条丢掉，其余照收**。
    /// 题型是会变的（填空题就被删掉了），库里存着的老题目里还留着它 ——
    /// 默认的解码器会因为一道认不出来的题，让整个题库连同所有进度一起读不出来。
    /// 一道题丢了可以再造，几周的记忆状态丢了就没了。
    private struct Snapshot: Codable {
        var atoms: [Atom] = []
        var items: [Item] = []

        init(atoms: [Atom], items: [Item]) {
            self.atoms = atoms
            self.items = items
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            atoms = try c.decode([Lenient<Atom>].self, forKey: .atoms).compactMap(\.value)
            items = try c.decode([Lenient<Item>].self, forKey: .items).compactMap(\.value)
        }

        enum CodingKeys: String, CodingKey { case atoms, items }
    }

    private func load() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if CloudFile.exists(knowledgeURL) {
            do {
                guard let data = CloudFile.read(knowledgeURL) else {
                    throw CocoaError(.fileReadUnknown)
                }
                let snapshot = try Library.decoder.decode(Snapshot.self, from: data)
                atoms = snapshot.atoms
                items = Dictionary(grouping: snapshot.items, by: \.atomID)
                markClean()
            } catch {
                // 读不出来时绝不清空文件，留着让人自己去看一眼。
                errorMessage = "题库读取失败：\(error.localizedDescription)"
            }
        } else {
            atoms = SampleAtoms.all
            items = [:]
            scheduleSave()
        }
        recentLogs = Library.loadRecentLogs(reviewsURL)
        mistakes = MistakeBook.loadMistakes(mistakesURL, decoder: Library.decoder)
    }

    // MARK: - 错因与错题集

    /// 记一条错因（补记、改记也走这里）。**只往 `mistakes.jsonl` 后面追加，不碰任何进度**：
    /// 错因是笔记，不是一次测量（见 `Mistake`）。读的时候同一次作答以最后一行为准。
    func record(_ mistake: Mistake) {
        // 跟上回一样就不写（点开又关上、原样提交，都会走到这儿）。
        if let old = mistakes[mistake.logID], old.reasons == mistake.reasons, old.note == mistake.note { return }
        // 从没记过、这回也是空的：不往文件里写一行空话。
        if mistakes[mistake.logID] == nil, mistake.isEmpty { return }
        var stamped = mistake
        stamped.at = .now
        mistakes[mistake.logID] = stamped
        guard let line = try? Library.encoder.encode(stamped),
              let compact = String(data: line, encoding: .utf8)?.replacingOccurrences(of: "\n", with: " ") else { return }
        do {
            try CloudFile.append(Data((compact + "\n").utf8), to: mistakesURL)
        } catch {
            errorMessage = "错因没记下来：\(error.localizedDescription)"
        }
    }

    /// 错题集。每次现从整份流水里数（见 `MistakeBook`），不另存一份。
    func wrongBook() -> [WrongEntry] {
        let allItems = Dictionary(items.values.flatMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return MistakeBook.collect(logs: MistakeBook.loadLogs(reviewsURL, decoder: Library.decoder),
                                   mistakes: mistakes,
                                   atoms: Dictionary(atoms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }),
                                   items: allItems)
    }

    /// 攒一下再写。答一题改一次进度，逐次落盘太浪费。
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        // 另一台机器在我上回读写之后动过这个文件：先把它那份并进来再写，不然一写就把那边的盖掉了。
        if CloudFile.modified(knowledgeURL) != stamp, let theirs = readDisk() {
            adopt(merging: theirs)
        }
        do {
            let snapshot = Snapshot(atoms: atoms, items: items.values.flatMap { $0 })
            let data = try Library.encoder.encode(snapshot)
            try CloudFile.write(data, to: knowledgeURL)
            markClean()
        } catch {
            errorMessage = "题库保存失败：\(error.localizedDescription)"
        }
    }

    /// 切到后台时调：攒着没写的立刻写掉。手机上切走之后 App 随时可能被系统收掉，
    /// 等那 400 毫秒的话，最后答的那一道就没存上。
    func flush() {
        if saveTask != nil { saveNow() }
    }

    // MARK: - 另一台机器动过题库

    /// 回到前台时调（手机上切回来、Mac 上点回窗口）。**文件是真相，内存只是它的副本** —— 跟待审那边一个道理。
    ///
    /// 用法是手机上刷、Mac 上收题：Mac 收下一批题之后，手机上那份还是老的，
    /// 不重读的话手机答一道就整份写回去，Mac 刚收下的那一批一声不响就没了。
    /// 这边没改过东西就直接换成那边那份；改过就合并、写回去。流水和错因都是只追加的，整份重读。
    func syncFromDisk() {
        if CloudFile.modified(knowledgeURL) != stamp, let theirs = readDisk() {
            if isDirty {
                saveNow()
            } else {
                atoms = theirs.atoms
                items = Dictionary(grouping: theirs.items, by: \.atomID)
                markClean()
            }
        }
        recentLogs = Library.loadRecentLogs(reviewsURL)
        mistakes = MistakeBook.loadMistakes(mistakesURL, decoder: Library.decoder)
    }

    private func readDisk() -> Snapshot? {
        guard let data = CloudFile.read(knowledgeURL) else { return nil }
        return try? Library.decoder.decode(Snapshot.self, from: data)
    }

    private func markClean() {
        stamp = CloudFile.modified(knowledgeURL)
        baseAtoms = Dictionary(atoms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        baseItems = Dictionary(items.values.flatMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private var isDirty: Bool {
        Dictionary(atoms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) != baseAtoms
            || Dictionary(items.values.flatMap { $0 }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) != baseItems
    }

    private func adopt(merging theirs: Snapshot) {
        atoms = Library.merge(ours: atoms, base: baseAtoms, theirs: theirs.atoms)
        let mergedItems = Library.merge(ours: items.values.flatMap { $0 }, base: baseItems, theirs: theirs.items)
        items = Dictionary(grouping: mergedItems, by: \.atomID)
    }

    /// 两边各改各的，**按条合并**：一条知识点（一道题）只要这边改过就用这边的，没改过就用那边的。
    ///
    /// 实际撞上的几乎都是「手机上答了几道（改的是进度）+ Mac 上收了一批（加的是新知识点）」，
    /// 碰的不是同几条，按条合并两边都不丢。真撞上同一条（两边都改了「偶函数的定义」），
    /// 这边的赢 —— 退而求其次，总比整份盖掉强。
    /// 删掉的：这边删了的不再从那边捡回来；那边删了的，这边没改过就跟着删，改过就留着（多一条比丢进度好）。
    /// 顺序以那边为准，这边新加的接在后面。
    nonisolated static func merge<T: Identifiable & Equatable>(ours: [T], base: [UUID: T], theirs: [T]) -> [T] where T.ID == UUID {
        let mine = Dictionary(ours.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var result: [T] = []
        var seen = Set<UUID>()
        for other in theirs where seen.insert(other.id).inserted {
            if let own = mine[other.id] {
                result.append(own != base[other.id] ? own : other)
            } else if base[other.id] == nil {
                result.append(other)          // 那边新加的
            }                                 // 否则：这边删了，不捡回来
        }
        for own in ours where !seen.contains(own.id) {
            if base[own.id] == nil || own != base[own.id] {
                result.append(own)            // 这边新加的，或那边删了、这边又改过的
            }
            seen.insert(own.id)
        }
        return result
    }

    /// 流水只追加，从不改写 —— 历史就该是只读的。
    private func append(_ log: ReviewLog) {
        recentLogs.append(log)
        if recentLogs.count > Library.recentLogLimit {
            recentLogs.removeFirst(recentLogs.count - Library.recentLogLimit)
        }
        guard let line = try? Library.encoder.encode(log),
              let compact = String(data: line, encoding: .utf8)?
                .replacingOccurrences(of: "\n", with: " ") else { return }
        let payload = Data((compact + "\n").utf8)
        do {
            try CloudFile.append(payload, to: reviewsURL)
        } catch {
            // 流水写不进去不该打断做题，但也不能咽掉 —— 界面上提一句。
            errorMessage = "作答流水写入失败：\(error.localizedDescription)"
        }
    }

    private static let recentLogLimit = 800

    private static func loadRecentLogs(_ url: URL) -> [ReviewLog] {
        guard let data = CloudFile.read(url), let text = String(data: data, encoding: .utf8) else { return [] }
        let lines = text.split(separator: "\n").suffix(recentLogLimit)
        return lines.compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(ReviewLog.self, from: data)
        }
    }

    // MARK: - 增删改

    func add(_ newAtoms: [Atom]) {
        atoms.append(contentsOf: newAtoms)
        scheduleSave()
    }

    func replaceAll(_ newAtoms: [Atom]) {
        atoms = newAtoms
        items = [:]
        scheduleSave()
    }

    func update(_ atom: Atom) {
        guard let index = atoms.firstIndex(where: { $0.id == atom.id }) else { return }
        atoms[index] = atom
        scheduleSave()
    }

    // MARK: - 删掉

    /// 删之前先数清楚代价。界面上要把这几个数**原样摆出来**：
    /// 「确定要删吗？」问了等于没问，「连着 23 个已经开始记的进度一起删」才拦得住手。
    struct Cost: Equatable {
        var atoms = 0
        var items = 0
        /// 身上已经带着进度的（刷或练答过至少一次）。这才是**删不回来**的那一部分 ——
        /// 知识点和题目可以再导一次，进度是这几周一次一次答出来的，别处没有第二份。
        var started = 0

        var isEmpty: Bool { atoms == 0 }
    }

    func cost(of doomed: [Atom]) -> Cost {
        var cost = Cost(atoms: doomed.count)
        for atom in doomed {
            cost.items += items(of: atom.id).count
            if !atom.recognition.isNew || !atom.production.isNew { cost.started += 1 }
        }
        return cost
    }

    /// 删之前把整份 `knowledge.json` 抄一份，名字带时间戳。
    ///
    /// **不问「要不要备份」，一律先抄。** 删除是这个 App 里唯一一件不可挽回的事，
    /// 而想反悔的那一刻，人是没心情去翻「备份选项在哪」的。
    /// 抄件就躺在数据目录里，改回 `knowledge.json` 就是完整的还原（连进度一起）。
    @discardableResult
    func backupNow() -> URL? {
        saveNow()      // 先把攒着还没落盘的写下去，否则抄到的是旧的
        guard FileManager.default.fileExists(atPath: knowledgeURL.path) else { return nil }
        let stamp = Library.stampFormatter.string(from: .now)
        let target = directory.appendingPathComponent("knowledge.json.bak-\(stamp)")
        do {
            try? FileManager.default.removeItem(at: target)   // 同一秒里删第二次
            try FileManager.default.copyItem(at: knowledgeURL, to: target)
            return target
        } catch {
            errorMessage = "备份没抄成：\(error.localizedDescription)"
            return nil
        }
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    /// 删一个知识点，连同挂在它下面的题。返回备份文件的位置。
    @discardableResult
    func remove(_ atom: Atom) -> URL? {
        commitRemoval([atom]) {}
    }

    /// 删一整门课。
    @discardableResult
    func removeSubject(_ subject: String) -> URL? {
        commitRemoval(atoms.filter { $0.subject == subject }) {
            // 屏蔽名单、折叠状态、顺序表里的这门课**得一起清掉**。
            // 留着的话，以后重新导一份同名的进来，它会**带着老的屏蔽状态**回来 ——
            // 表现是「导进来了却一道题都不出」，而这一点都不像是上次删的时候留下的。
            // 改名那边踩的是同一个坑（见 `renameSubject`）。
            mutedSubjects.remove(subject)
            collapsedSubjects.remove(subject)
            mutedChapters = mutedChapters.filter { key in
                let parts = key.components(separatedBy: "\u{1}")
                return !(parts.count == 2 && parts[0] == subject)
            }
            rekeySections { s, c, x in s == subject ? nil : Library.sectionKey(s, c, x) }
            chapterOrder[subject] = nil
            setSubjectOrder(subjectOrder.filter { $0 != subject })
            saveScopeKeys()
        }
    }

    /// 删一章。这门课底下别的章不动。
    @discardableResult
    func removeChapter(_ chapter: String, in subject: String) -> URL? {
        commitRemoval(atoms.filter { $0.subject == subject && $0.chapter == chapter }) {
            mutedChapters.remove(Library.chapterKey(subject, chapter))
            mutedChapters.remove(chapter)           // 老格式那条也得摘
            rekeySections { s, c, x in s == subject && c == chapter ? nil : Library.sectionKey(s, c, x) }
            if var order = chapterOrder[subject] {
                order.removeAll { $0 == chapter }
                setChapterOrder(order, in: subject)
            }
            saveScopeKeys()
        }
    }

    /// - Parameter tidy: 名单、顺序表这类**跟着名字走**的东西怎么清。
    /// - Returns: 备份文件的位置；`nil` = 一个字都没删。
    private func commitRemoval(_ doomed: [Atom], tidy: () -> Void) -> URL? {
        guard !doomed.isEmpty else { return nil }
        // **抄不成就不删。** 备份是这件事唯一的退路，退路没铺好就别往前走 ——
        // 跟搬家那边「目标已经有同名文件就停下来问人」是同一条规矩。
        guard let backup = backupNow() else { return nil }

        let ids = Set(doomed.map(\.id))
        atoms.removeAll { ids.contains($0.id) }
        for id in ids { items[id] = nil }
        tidy()
        // 删这种事不攒着，当场落盘。
        saveNow()
        // 作答流水**不动**：它是只追加的，历史就该是只读的。
        // 代价是流水里会留下认不出主人的行 —— 读的时候本来就是按 atomID 查，
        // 查不到就当没有，不会出事。
        return backup
    }

    private func saveScopeKeys() {
        let defaults = UserDefaults.standard
        defaults.set(Array(mutedSubjects), forKey: Keys.mutedSubjects)
        defaults.set(Array(mutedChapters), forKey: Keys.mutedChapters)
        defaults.set(Array(collapsedSubjects), forKey: Keys.collapsedSubjects)
        defaults.set(chapterOrder, forKey: Keys.chapterOrder)
    }

    func atom(_ id: UUID) -> Atom? { atoms.first { $0.id == id } }
    func items(of atomID: UUID) -> [Item] { self.items[atomID] ?? [] }

    func store(_ item: Item) {
        var bucket = self.items[item.atomID] ?? []
        if let index = bucket.firstIndex(where: { $0.id == item.id }) {
            bucket[index] = item
        } else {
            bucket.append(item)
        }
        self.items[item.atomID] = bucket
        if item.origin == .manual { refreshStudySummary(item.atomID) }
        scheduleSave()
    }

    /// 知识点身上那条练的进度 = 它下面还在出的书上原题各自进度的汇总（`Track.summary`）。
    /// 一道都没有（全退役了、或者本来就没有）就原样留着。
    private func refreshStudySummary(_ atomID: UUID) {
        // 标了「简单」的当作已经到顶：他说的就是「这道我会了」。不这样算的话，
        // 那道题的进度停在标的那一刻，知识点永远算不上掌握，还可能一直显示「到期」。
        let tracks = items(of: atomID).filter { $0.origin == .manual && !$0.retired }
            .map { $0.easyAt == nil ? $0.studyTrack : Track.mastered(.study) }
        guard let summary = Track.summary(tracks),
              let index = atoms.firstIndex(where: { $0.id == atomID }),
              atoms[index].production != summary else { return }
        atoms[index].production = summary
    }

    /// Claude 改好的书上原题换上来时，**接着旧题的进度**（还有「用到了哪几条知识点」）—— 是同一道题改对了，不是一道新题。
    /// 只给第一道书上原题接（`fix_flagged` 一次换一道）。
    func inheritingProgress(of old: Item, into fresh: [Item]) -> [Item] {
        guard old.origin == .manual, let stored = item(old.id, of: old.atomID),
              let first = fresh.firstIndex(where: { $0.origin == .manual }) else { return fresh }
        var result = fresh
        result[first].track = stored.track
        // 「用到了哪几条知识点」改题时没重写就照旧 —— 题改对了，用到的知识点多半没变。
        if result[first].usesTitles == nil && result[first].uses == nil { result[first].uses = stored.uses }
        return result
    }

    /// 「这题出得烂」。标了就不再出，但留在库里 —— 以后要看 AI 出题的毛病在哪。
    ///
    /// 用户 2026-10-16 拍的板：**标了先不出**，等 Claude 改好、换上新题；标错了能取消。
    /// 不动任何进度：题有毛病不是知识点的错。
    func flagItem(_ item: Item, complaint: Complaint = Complaint()) {
        var flagged = self.item(item.id, of: item.atomID) ?? item
        flagged.stats.flagged = true
        flagged.retired = true
        flagged.complaint = complaint
        store(flagged)
    }

    /// 取消「出得不好」：照旧出。
    func unflagItem(_ item: Item) {
        guard var back = self.item(item.id, of: item.atomID) else { return }
        back.stats.flagged = false
        back.retired = false
        back.complaint = nil
        store(back)
    }

    /// Claude 改的新题收下了：旧的那道记成「改好了」，**照旧不出**，也不再列在「出得不好的题」里。
    func markFixed(_ old: Item) {
        guard var done = item(old.id, of: old.atomID) else { return }
        done.stats.flagged = true
        done.retired = true
        var complaint = done.complaint ?? Complaint()
        complaint.fixedAt = .now
        done.complaint = complaint
        store(done)
    }

    // MARK: - 简单题

    /// 「这题简单」（用户 2026-10-17 拍的板）：他觉得已经掌握了的，**先不出，等他手动放回来**；
    /// 哪天答错了自动摘掉（`DrillSession` / `StudySession` 里摘）。刷里标知识点，练里标那一道书上的题 ——
    /// 跟两边各自记进度的单位一致。不动任何进度和排期。
    func setEasy(_ atomID: UUID, _ on: Bool) {
        guard var atom = atom(atomID), (atom.easyAt != nil) != on else { return }
        atom.easyAt = on ? .now : nil
        update(atom)
    }

    func setEasy(_ item: Item, _ on: Bool) {
        guard var stored = self.item(item.id, of: item.atomID), (stored.easyAt != nil) != on else { return }
        stored.easyAt = on ? .now : nil
        store(stored)      // 书上的题：`store` 顺手把知识点的练进度汇总重算（简单的算到顶）
    }

    /// 标了简单的：刷里的知识点、练里的书上的题，最近标的在前。首页「简单题」那一页列的就是这些。
    func easyAtoms() -> [Atom] {
        atoms.filter { $0.easyAt != nil }.sorted { ($0.easyAt ?? .distantPast) > ($1.easyAt ?? .distantPast) }
    }

    func easyItems() -> [(atom: Atom, item: Item)] {
        atoms.flatMap { atom in items(of: atom.id).filter { $0.easyAt != nil && !$0.retired }.map { (atom, $0) } }
            .sorted { ($0.item.easyAt ?? .distantPast) > ($1.item.easyAt ?? .distantPast) }
    }

    func item(_ id: UUID, of atomID: UUID) -> Item? {
        items(of: atomID).first { $0.id == id }
    }

    /// 标过「出得不好」、还没改好的题，最近标的在前。
    func flaggedItems() -> [(atom: Atom, item: Item)] {
        atoms.flatMap { atom in
            items(of: atom.id).filter { $0.stats.flagged && $0.complaint?.fixedAt == nil }.map { (atom, $0) }
        }
        .sorted { ($0.item.complaint?.at ?? .distantPast) > ($1.item.complaint?.at ?? .distantPast) }
    }

    /// 把一次作答的后果全部写下来。
    func apply(_ verdict: Verdict) {
        update(verdict.atom)
        // 做题做到一半标了「出得不好」：会话手里那份题还是标之前的样子，原样写回去就把标记抹了。
        var answered = verdict.item
        // 会话手里那份题面是洗过牌、解析换过字母的（`present`），题的内容以库里存着的为准。
        if let stored = item(answered.id, of: answered.atomID) {
            answered.payload = stored.payload
            answered.note = stored.note
        }
        if let stored = item(answered.id, of: answered.atomID), stored.stats.flagged {
            answered.stats.flagged = true
            answered.retired = stored.retired
            answered.complaint = stored.complaint
        }
        store(answered)
        // 会话手里那份知识点的练进度是开场时的汇总，原样写回去会把这一轮别的题记下的盖掉
        // （「合上书复述」那道是代码拼的题，`store` 不会替它重算）。写完一律按题重算一遍。
        refreshStudySummary(verdict.atom.id)
        append(verdict.log)
        if verdict.log.mode == .drill { refreshStreak(now: verdict.log.at) }
    }

    // MARK: - 范围

    /// 这阵子不刷的科目 / 章节。
    ///
    /// 存的是**不要哪些**，不是要哪些。差别在默认值上：空集合 = 全都刷，
    /// 以后导进来的新科目自动就在范围里 —— 你会导它进来，就是因为你想刷它。
    /// 存白名单的话，每导一份新题库都得记得回来勾一次，忘了就是
    /// 「导进来了却一道题都不出」，这种毛病一点都不像 bug，你会以为是题库坏了。
    private(set) var mutedSubjects: Set<String>
    /// 章节的钥匙是「科目 + 分隔符 + 章节」—— 两门课都有「第 2 章」，
    /// 只存章节名会互相误伤。
    private(set) var mutedChapters: Set<String>

    /// 分隔符用一个正文里绝不会出现的控制字符，不用 `/` 或 `|` ——
    /// 章节名里真可能带这些符号。
    static func chapterKey(_ subject: String, _ chapter: String) -> String {
        subject + "\u{1}" + chapter
    }

    func isSubjectMuted(_ subject: String) -> Bool { mutedSubjects.contains(subject) }

    /// 首页上折起来的科目。**纯粹是界面状态**，跟出不出题没有一点关系 ——
    /// 放在这儿只是因为「要存进 UserDefaults 的东西」都在这儿，别处没有第二个地方。
    ///
    /// 折叠 ≠ 屏蔽：折起来的课照样出题，只是列表里不摊开它那一堆章节。
    private(set) var collapsedSubjects: Set<String>

    func isCollapsed(_ subject: String) -> Bool { collapsedSubjects.contains(subject) }

    func toggleCollapsed(_ subject: String) {
        if collapsedSubjects.contains(subject) {
            collapsedSubjects.remove(subject)
        } else {
            collapsedSubjects.insert(subject)
        }
        UserDefaults.standard.set(Array(collapsedSubjects), forKey: Keys.collapsedSubjects)
    }

    /// 这一章**自己**被屏蔽了没有（不看它所属的科目）。界面上那个勾用的是它。
    func isChapterMuted(subject: String, chapter: String) -> Bool {
        // 后半截是给老数据留的：科目这层是后加的，以前存的是光秃秃的章节名。
        mutedChapters.contains(Library.chapterKey(subject, chapter)) || mutedChapters.contains(chapter)
    }

    /// 今天到底刷不刷这个知识点 —— 科目关了，底下的章节一律不出。
    func inScope(_ atom: Atom) -> Bool {
        !isSubjectMuted(atom.subject) && !isChapterMuted(subject: atom.subject, chapter: atom.chapter)
            && !isSectionMuted(atom.subject, atom.chapter, atom.section)
    }

    func setSubjectMuted(_ subject: String, _ muted: Bool) {
        if muted { mutedSubjects.insert(subject) } else { mutedSubjects.remove(subject) }
        UserDefaults.standard.set(Array(mutedSubjects), forKey: Keys.mutedSubjects)
    }

    func setChapterMuted(subject: String, chapter: String, _ muted: Bool) {
        let key = Library.chapterKey(subject, chapter)
        if muted {
            mutedChapters.insert(key)
        } else {
            mutedChapters.remove(key)
            mutedChapters.remove(chapter)   // 老格式那条也得一起摘掉，否则勾不回来
        }
        UserDefaults.standard.set(Array(mutedChapters), forKey: Keys.mutedChapters)
    }

    func toggleSubject(_ subject: String) { setSubjectMuted(subject, !isSubjectMuted(subject)) }

    func toggleChapter(subject: String, chapter: String) {
        setChapterMuted(subject: subject, chapter: chapter,
                        !isChapterMuted(subject: subject, chapter: chapter))
    }

    var hasMuted: Bool { !mutedSubjects.isEmpty || !mutedChapters.isEmpty || !mutedSections.isEmpty }

    /// 全都放回来。
    func unmuteAll() {
        mutedSubjects = []
        mutedChapters = []
        mutedSections = []
        UserDefaults.standard.set([String](), forKey: Keys.mutedSections)
        UserDefaults.standard.set([String](), forKey: Keys.mutedSubjects)
        UserDefaults.standard.set([String](), forKey: Keys.mutedChapters)
    }

    /// 排期、今天的账、七天预报，看的都是这一批。屏蔽掉的等于不存在。
    ///
    /// **但它们的进度一个字不动。** 屏蔽只是「这阵子别问我这个」，不是清零：
    /// 放回来的时候，该到期的照样到期，走到第几个节点还是第几个 ——
    /// 中间空掉的那几天，下次见面时你自然会答成「模糊」或者「不认识」，
    /// 曲线自己会退回去，不用程序替你惩罚。
    var atomsInScope: [Atom] { atoms.filter(inScope) }

    // MARK: - 队列

    /// 今天在另一条模式里已经碰过的知识点。同一天只在一条模式出现，防止互相泄题。
    func excludedToday(for mode: Mode, now: Date = .now) -> Set<UUID> {
        let touched = Scheduler.touchedToday(recentLogs, now: now)
        return Set(touched.filter { $0.value != mode }.map(\.key))
    }

    func queue(_ mode: Mode, limit: Int? = nil, now: Date = .now) -> [Atom] {
        let excluded = excludedToday(for: mode, now: now)
        switch mode {
        case .drill:
            // 刷按今天的配额来：复习是还债，新学是借债。
            let quota = quotaLeft(now: now)
            return Scheduler.drillQueue(atoms: atomsInScope, newLimit: quota.new, reviewLimit: quota.review,
                                        now: now, excluding: excluded, stocked: stocked(.drill))
        case .study:
            return Scheduler.queue(mode: .study, atoms: atomsInScope, limit: limit ?? mode.sessionSize,
                                   now: now, excluding: excluded, stocked: stocked(.study))
        }
    }

    /// 库里已经存着教辅原题的知识点。
    ///
    /// **排队时要带上它**：要点全是解题步骤的知识点自己一道题都拼不出来，
    /// 但教辅原题照样能考。不带的话它们会连人带题被踢出队列，而且一声不吭。
    ///
    /// **只对练有意义。** 教辅原题一律归练（见 `question(for:kind:in:)`），
    /// 所以刷这边永远是空集 —— 刷能不能出题，只看这个知识点自己的要点拼不拼得出来。
    /// 题型不限：原题里的选择、判断挂的是刷的题型，但出的地方是练。
    /// 首页「掌握 N 个」认的就是这个：有书上的题看练，没有的看刷（见 `Atom.isMastered(hasBookQuestions:)`）。
    func hasBookQuestions(_ atom: Atom) -> Bool { !studyStock(of: atom.id).isEmpty }

    func masteredCount() -> Int {
        let books = stocked(.study)
        return atoms.filter { $0.isMastered(hasBookQuestions: books.contains($0.id)) }.count
    }

    func stocked(_ mode: Mode) -> Set<UUID> {
        guard mode == .study else { return [] }
        // items 是按知识点分好组的（[知识点 ID: 它的题]），所以直接看每一组
        var found: Set<UUID> = []
        for (atomID, list) in items {
            if list.contains(where: { $0.origin == .manual && !$0.retired }) {
                found.insert(atomID)
            }
        }
        return found
    }

    func dueCount(_ mode: Mode, now: Date = .now) -> Int {
        switch mode {
        case .drill:
            let plan = todayPlan(now: now)
            return plan.newLeft + plan.reviewLeft
        case .study:
            // 数的是**题**：书上的题各记各的，一个知识点下可能好几道同时到期。
            return Scheduler.queue(mode: .study, atoms: atomsInScope, limit: .max,
                                   now: now, excluding: excludedToday(for: .study, now: now),
                                   stocked: stocked(.study)).reduce(0) { $0 + studyDueCount(of: $1) }
        }
    }

    /// 未来 7 天每天有多少个到期。首页那张小柱图。
    func forecast(days: Int = 7, now: Date = .now) -> [(day: Date, count: Int)] {
        Scheduler.forecast(atomsInScope.filter { $0.easyAt == nil }, days: days, now: now)
    }

    // MARK: - 排顺序、改名字

    /// 你自己拖出来的顺序。**没排过的不在里面** —— 新导进来的科目排在最后，
    /// 不会因为没排过就跑到最前面把你的安排打乱。
    private(set) var subjectOrder: [String]
    /// 每门课底下章节的顺序。
    private(set) var chapterOrder: [String: [String]]

    /// 按你排的顺序把 `all` 理一遍：排过的在前（按你排的来），没排过的按原样跟在后面。
    private func ordered(_ all: [String], by order: [String]) -> [String] {
        let known = order.filter(all.contains)
        return known + all.filter { !known.contains($0) }
    }

    /// 把 `name` 挪到 `target` 前面。拖放用这个 —— 拖放天然是「放到谁前面」，
    /// 不是「放到第几位」。
    func moveSubject(_ name: String, before target: String) {
        guard name != target else { return }
        var list = subjects
        guard let from = list.firstIndex(of: name) else { return }
        list.remove(at: from)
        guard let to = list.firstIndex(of: target) else { return }
        list.insert(name, at: to)
        setSubjectOrder(list)
    }

    func moveChapter(_ name: String, before target: String, in subject: String) {
        guard name != target else { return }
        var list = chapters(in: subject)
        guard let from = list.firstIndex(of: name) else { return }
        list.remove(at: from)
        guard let to = list.firstIndex(of: target) else { return }
        list.insert(name, at: to)
        setChapterOrder(list, in: subject)
    }

    private func setSubjectOrder(_ list: [String]) {
        subjectOrder = list
        UserDefaults.standard.set(list, forKey: Keys.subjectOrder)
    }

    private func setChapterOrder(_ list: [String], in subject: String) {
        chapterOrder[subject] = list
        UserDefaults.standard.set(chapterOrder, forKey: Keys.chapterOrder)
    }

    /// 给一门课改名。
    ///
    /// 改名要连带搬三样东西：知识点身上的名字、屏蔽名单、折叠状态、还有排的顺序。
    /// 漏掉任何一样，表现都是「改完名之后它自己变回全刷了」或者「顺序乱了」——
    /// 而这种毛病一点都不像是改名引起的，能查半天。
    ///
    /// 新名字已经存在时**就是合并**：两门课并成一门。这是有用的（改错了名想合回去），
    /// 不拦。
    func renameSubject(_ old: String, to raw: String) {
        let new = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != old else { return }
        for index in atoms.indices where atoms[index].subject == old {
            atoms[index].subject = new
        }
        if mutedSubjects.remove(old) != nil {
            mutedSubjects.insert(new)
            UserDefaults.standard.set(Array(mutedSubjects), forKey: Keys.mutedSubjects)
        }
        if collapsedSubjects.remove(old) != nil {
            collapsedSubjects.insert(new)
            UserDefaults.standard.set(Array(collapsedSubjects), forKey: Keys.collapsedSubjects)
        }
        // 章节的屏蔽钥匙里带着科目名，也得跟着换。
        let renamed = mutedChapters.map { key -> String in
            let parts = key.components(separatedBy: "\u{1}")
            guard parts.count == 2, parts[0] == old else { return key }
            return Library.chapterKey(new, parts[1])
        }
        mutedChapters = Set(renamed)
        UserDefaults.standard.set(Array(mutedChapters), forKey: Keys.mutedChapters)
        rekeySections { s, c, x in Library.sectionKey(s == old ? new : s, c, x) }

        if let order = chapterOrder.removeValue(forKey: old) {
            chapterOrder[new] = order
            UserDefaults.standard.set(chapterOrder, forKey: Keys.chapterOrder)
        }
        setSubjectOrder(subjectOrder.map { $0 == old ? new : $0 })
        scheduleSave()
    }

    /// 把一门课**并进**另一门课，变成它底下的章节。
    ///
    /// 章名怎么定，分两种情况 —— 这是为了让结果符合直觉，不是为了省事：
    ///
    /// - 被并的这门课**只有一章**：整门课变成一章，章名就是它原来的课名。
    ///   这就是「科目变章节」的字面意思，多数情况都是这种（比如从「未分科」里
    ///   捞一坨东西归到某门课底下）。
    /// - 有好几章：每一章**原样搬过去**，因为那些章名本来就是正经章名。
    ///   只有跟目标课里已有的章**撞名**时才加个「原课名 · 」前缀。
    ///
    /// 屏蔽状态跟着走：整门课原来是关着的，并过去之后那几章也是关着的 ——
    /// 「这阵子不学它」这个意思不该因为换了个挂靠位置就丢了。
    func nestSubject(_ source: String, into target: String) {
        guard source != target, !source.isEmpty || !target.isEmpty else { return }
        let sourceChapters = chapters(in: source)
        guard !sourceChapters.isEmpty else { return }
        let existing = Set(chapters(in: target))
        let sourceMuted = isSubjectMuted(source)

        // 老章名 → 新章名
        var mapping: [String: String] = [:]
        if sourceChapters.count == 1 {
            mapping[sourceChapters[0]] = source.isEmpty ? "未分科" : source
        } else {
            for chapter in sourceChapters {
                mapping[chapter] = existing.contains(chapter) ? "\(source) · \(chapter)" : chapter
            }
        }

        for index in atoms.indices where atoms[index].subject == source {
            let old = atoms[index].chapter
            atoms[index].subject = target
            atoms[index].chapter = mapping[old] ?? old
        }

        // 屏蔽状态搬家
        for (old, new) in mapping {
            let wasMuted = sourceMuted || isChapterMuted(subject: source, chapter: old)
            setChapterMuted(subject: source, chapter: old, false)
            if wasMuted { setChapterMuted(subject: target, chapter: new, true) }
        }
        setSubjectMuted(source, false)
        if collapsedSubjects.remove(source) != nil {
            UserDefaults.standard.set(Array(collapsedSubjects), forKey: Keys.collapsedSubjects)
        }

        // 顺序：并过来的几章接在目标课后面，原来那门课从顺序表里消失
        var order = chapterOrder[target] ?? chapters(in: target)
        for chapter in sourceChapters {
            let new = mapping[chapter] ?? chapter
            if !order.contains(new) { order.append(new) }
        }
        setChapterOrder(order, in: target)
        chapterOrder[source] = nil
        UserDefaults.standard.set(chapterOrder, forKey: Keys.chapterOrder)
        setSubjectOrder(subjectOrder.filter { $0 != source })
        scheduleSave()
    }

    /// 把一章整个挪到另一门课下面。`target` 是题库里还没有的名字，就是**这一章单独成一门课**。
    ///
    /// 跟 `nestSubject`（课 → 章）是反方向的一对：用户 2026-10-14 提的，原来只能把课并成章，
    /// 章没法挪走、也没法升成课。目标课里已经有同名的章就**并进去**，跟改名撞名是一个道理。
    ///
    /// - Returns: 没挪成的理由；挪成了是 nil。
    ///   **标题撞了就不挪**：知识点认人的钥匙是「科目 + 章节 + 标题」，两条同名的落进同一章，
    ///   以后再导一次同一份资料，就分不清该更新哪一条、进度该算给谁。
    @discardableResult
    func relocateChapter(_ chapter: String, from subject: String, to raw: String) -> String? {
        let target = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard target != subject else { return nil }
        let moving = atoms(in: subject, chapter: chapter)
        guard !moving.isEmpty else { return nil }
        let there = Set(atoms(in: target, chapter: chapter).map(\.title))
        let clashes = moving.map(\.title).filter(there.contains)
        if !clashes.isEmpty {
            return "「\(target.isEmpty ? "未分科" : target)」的这一章里已经有同名的知识点（\(clashes.prefix(3).joined(separator: "、"))"
                + "\(clashes.count > 3 ? "等 \(clashes.count) 条" : "")），没挪。先把其中一边改个名再挪。"
        }
        // 屏蔽状态跟着走：「这阵子不学它」不该因为换了个挂靠位置就丢了。
        let wasMuted = isSubjectMuted(subject) || isChapterMuted(subject: subject, chapter: chapter)
        for index in atoms.indices where atoms[index].subject == subject && atoms[index].chapter == chapter {
            atoms[index].subject = target
        }
        setChapterMuted(subject: subject, chapter: chapter, false)
        if wasMuted { setChapterMuted(subject: target, chapter: chapter, true) }
        rekeySections { s, c, x in Library.sectionKey(s == subject && c == chapter ? target : s, c, x) }
        // 顺序：接在目标课的最后；原来那门课的顺序表里拿掉它。
        var order = chapterOrder[target] ?? chapters(in: target)
        if !order.contains(chapter) { order.append(chapter) }
        setChapterOrder(order, in: target)
        if let old = chapterOrder[subject] { setChapterOrder(old.filter { $0 != chapter }, in: subject) }
        scheduleSave()
        return nil
    }

    /// 把一个知识点（连同它底下的题）挪到别的课、别的章。
    ///
    /// 只改它挂在哪儿：**进度、排期、它的题一个不动**（题是按知识点的 id 挂的，不看章节）。
    /// 挪进一个题库里还没有的章，那一章就新出现了；原来那章挪空了就自己消失 ——
    /// 列表是从知识点身上数出来的，不另存一份章节表。
    ///
    /// - Returns: 没挪成的理由；挪成了是 nil。目标章里已经有同名的就不挪，理由见 `relocateChapter`。
    @discardableResult
    func move(_ atom: Atom, toSubject rawSubject: String, chapter rawChapter: String) -> String? {
        let subject = rawSubject.trimmingCharacters(in: .whitespacesAndNewlines)
        let chapter = rawChapter.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = atoms.firstIndex(where: { $0.id == atom.id }) else { return nil }
        let from = atoms[index]
        guard from.subject != subject || from.chapter != chapter else { return nil }
        if atoms.contains(where: { $0.id != atom.id && $0.subject == subject && $0.chapter == chapter && $0.title == from.title }) {
            return "那一章里已经有一个叫「\(MathText.plain(from.title).replacingOccurrences(of: "$", with: ""))」的知识点了，没挪。先把其中一个改个名再挪。"
        }
        // 挪进一个新冒出来的章：原来那章关着的话，新章也关着 —— 跟整章挪是一个道理。
        let isNewChapter = !chapters(in: subject).contains(chapter)
        let wasMuted = isSubjectMuted(from.subject) || isChapterMuted(subject: from.subject, chapter: from.chapter)
        atoms[index].subject = subject
        atoms[index].chapter = chapter
        atoms[index].section = ""           // 别的章里没有这一节
        if isNewChapter, wasMuted { setChapterMuted(subject: subject, chapter: chapter, true) }
        scheduleSave()
        return nil
    }

    /// 把一个知识点**复制**一份到别的课、别的章（用户 2026-10-14 要的）。
    ///
    /// 复制的是「内容」：陈述、要点、公式、出题老师的题、书上的原题。**进度从头开始** ——
    /// 复制出来的是另一条知识点，两份各排各的复习；要是把进度也抄过去，
    /// 「新的这一份其实一次都没在这一章里答过」这件事就看不出来了。
    /// 只复制书上的原题（`.manual`）：代码拼的、老师出的那些题到时候会照着知识点重新落一遍，
    /// 抄过去反而带着老的曝光统计。
    ///
    /// - Returns: 没复制成的理由；成了是 nil。目标章里已经有同名的就不复制，理由同 `relocateChapter`。
    @discardableResult
    func copy(_ atom: Atom, toSubject rawSubject: String, chapter rawChapter: String) -> String? {
        let subject = rawSubject.trimmingCharacters(in: .whitespacesAndNewlines)
        let chapter = rawChapter.trimmingCharacters(in: .whitespacesAndNewlines)
        if atoms.contains(where: { $0.subject == subject && $0.chapter == chapter && $0.title == atom.title }) {
            return "那一章里已经有一个叫「\(MathText.plain(atom.title).replacingOccurrences(of: "$", with: ""))」的知识点了，没复制。"
        }
        var twin = atom
        twin.id = UUID()
        twin.subject = subject
        twin.chapter = chapter
        twin.section = ""
        twin.recognition = Track(mode: .drill)
        twin.production = Track(mode: .study)
        twin.flaggedForStudy = nil
        twin.easyAt = nil
        twin.createdAt = .now
        twin.quizzes = atom.quizzes.map { quiz in
            var copy = quiz
            copy.id = UUID()
            return copy
        }
        atoms.append(twin)
        for original in items(of: atom.id) where original.origin == .manual {
            // 配图跟着走：两道题共用同一张图文件（所以 `Figures` 从不删图）。
            store(Item(atomID: twin.id, kind: original.kind, origin: .manual,
                       payload: original.payload, note: original.note, figure: original.figure,
                       uses: original.uses))
        }
        scheduleSave()
        return nil
    }

    /// 给一章改名。同样要把屏蔽名单和顺序一起搬过去。
    func renameChapter(_ old: String, to raw: String, in subject: String) {
        let new = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != old else { return }
        for index in atoms.indices where atoms[index].subject == subject && atoms[index].chapter == old {
            atoms[index].chapter = new
        }
        if isChapterMuted(subject: subject, chapter: old) {
            setChapterMuted(subject: subject, chapter: old, false)
            setChapterMuted(subject: subject, chapter: new, true)
        }
        rekeySections { s, c, x in Library.sectionKey(s, s == subject && c == old ? new : c, x) }
        if var order = chapterOrder[subject] {
            order = order.map { $0 == old ? new : $0 }
            setChapterOrder(order, in: subject)
        }
        scheduleSave()
    }

    /// 题库里所有的科目，按**你排的顺序**。没归科的那些排在最后，显示成「未分科」。
    ///
    /// **屏蔽掉的也在里面** —— 首页那份列表要连着屏蔽掉的一起列，
    /// 不然你没有地方把它勾回来。
    var subjects: [String] {
        var seen: [String] = []
        for atom in atoms where !seen.contains(atom.subject) { seen.append(atom.subject) }
        let sorted = seen.sorted { a, b in
            if a.isEmpty != b.isEmpty { return !a.isEmpty }   // 未分科垫底
            return false                                       // 其余保持出现顺序
        }
        return ordered(sorted, by: subjectOrder)
    }

    /// 这门课下面的章节，按第一次出现的顺序。
    func chapters(in subject: String) -> [String] {
        var seen: [String] = []
        for atom in atoms where atom.subject == subject && !seen.contains(atom.chapter) {
            seen.append(atom.chapter)
        }
        return ordered(seen, by: chapterOrder[subject] ?? [])
    }

    func atoms(in subject: String, chapter: String? = nil) -> [Atom] {
        atoms.filter { $0.subject == subject && (chapter == nil || $0.chapter == chapter!) }
    }

    // MARK: - 书上的题用到了哪几条知识点

    /// 按标题找这道题用到的知识点：**同一门课**里的，同一章的优先（两章里有同名的时候）。
    /// 题自己挂的那条不算（那是题型标签，指回自己没意义）。找不到的原样报回去，不猜。
    /// - Parameter extra: 还在待审里、没并进来的同一批知识点（预览时用）。
    func resolveUses(_ titles: [String], for item: Item, extra: [Atom] = []) -> (ids: [UUID], missing: [String]) {
        let home = atom(item.atomID) ?? extra.first { $0.id == item.atomID }
        let subject = home?.subject ?? ""
        let pool = (atoms + extra.filter { candidate in !atoms.contains { $0.id == candidate.id } })
            .filter { $0.subject == subject && $0.id != item.atomID }
        var ids: [UUID] = []
        var missing: [String] = []
        for title in titles {
            let named = pool.filter { $0.title == title }
            if let pick = named.first(where: { $0.chapter == home?.chapter }) ?? named.first {
                if !ids.contains(pick.id) { ids.append(pick.id) }
            } else {
                missing.append(title)
            }
        }
        return (ids, missing)
    }

    /// 这道题用到的知识点（已经删掉的不列）。
    func usedAtoms(of item: Item) -> [Atom] {
        (item.uses ?? []).compactMap { atom($0) }
    }

    // MARK: - 节

    /// 这一章下面的节（不含「没分节」），**按书上的顺序**：节名开头的编号（「1.3」「第三节」）排，
    /// 认不出编号的按第一次出现排在后面。不另存一份顺序表 —— 节名就是照书抄的，书的顺序就在名字里。
    func sections(in subject: String, chapter: String) -> [String] {
        var seen: [String] = []
        for atom in atoms where atom.subject == subject && atom.chapter == chapter
            && !atom.section.isEmpty && !seen.contains(atom.section) {
            seen.append(atom.section)
        }
        return Library.orderedSections(seen)
    }

    /// 节名按书上的顺序排：开头的编号（「1.3」「第三节」）在前、按编号；认不出编号的保持原来的先后排在后面。
    /// 连接器也用它（它不开 `Library`，只读文件）。
    static func orderedSections(_ seen: [String]) -> [String] {
        seen.enumerated().sorted { left, right in
            switch (Library.sectionNumber(left.element), Library.sectionNumber(right.element)) {
            case let (a?, b?) where a != b: return a.lexicographicallyPrecedes(b)
            case (_?, nil): return true
            case (nil, _?): return false
            default: return left.offset < right.offset
            }
        }.map(\.element)
    }

    /// 节名开头的编号：「1.3 函数」→ [1, 3]，「第三节」→ [3]，「§2」→ [2]。认不出来是 nil。
    static func sectionNumber(_ name: String) -> [Int]? {
        var text = Substring(name.trimmingCharacters(in: .whitespaces))
        for prefix in ["第", "§"] where text.hasPrefix(prefix) { text = text.dropFirst(prefix.count) }
        var parts: [Int] = []
        var digits = ""
        let chinese: [Character: Int] = ["零": 0, "一": 1, "二": 2, "三": 3, "四": 4, "五": 5,
                                         "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        var chineseRun: [Int] = []
        func flush() {
            if !digits.isEmpty, let value = Int(digits) { parts.append(value) }
            digits = ""
            if !chineseRun.isEmpty {
                // 十 = 10，十二 = 12，二十 = 20，二十三 = 23
                var value = 0
                if let ten = chineseRun.firstIndex(of: 10) {
                    let tens = ten == 0 ? 1 : chineseRun[0]
                    let ones = ten + 1 < chineseRun.count ? chineseRun[ten + 1] : 0
                    value = tens * 10 + ones
                } else {
                    value = chineseRun.reduce(0) { $0 * 10 + $1 }
                }
                parts.append(value)
                chineseRun = []
            }
        }
        for character in text {
            if character.isASCII, character.isNumber { digits.append(character) }
            else if let value = chinese[character] { chineseRun.append(value) }
            else if character == "." || character == "．" || character == "-" { flush() }
            else { break }
        }
        flush()
        return parts.isEmpty ? nil : parts
    }

    /// 把这些知识点放进某一节（`""` = 拿出来，不分节）。只换「挂在哪儿」，内容、进度、题一概不动。
    func setSection(_ ids: Set<UUID>, to raw: String) {
        let section = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for index in atoms.indices where ids.contains(atoms[index].id) { atoms[index].section = section }
        scheduleSave()
    }

    /// 待审里「只改标注」的那种条目收下了：照着改题库里那条，**内容、题、进度一概不动**。
    /// 不走 `merge` —— `merge` 会把带来的题当新题再追加一遍。知识点已经删掉了就算了。
    func applyEdits(_ edits: PendingEdits, to atomID: UUID) {
        guard let index = atoms.firstIndex(where: { $0.id == atomID }) else { return }
        if let section = edits.section { atoms[index].section = section }
        for (key, ids) in edits.uses ?? [:] {
            guard let id = UUID(uuidString: key), var item = item(id, of: atomID) else { continue }
            item.uses = ids
            store(item)
        }
        scheduleSave()
    }

    /// 给一节改名。新名字已经有了就是并进去，不拦（跟改章名一样）。
    func renameSection(_ old: String, to raw: String, subject: String, chapter: String) {
        let new = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, new != old else { return }
        for index in atoms.indices
        where atoms[index].subject == subject && atoms[index].chapter == chapter && atoms[index].section == old {
            atoms[index].section = new
        }
        rekeySections { s, c, x in
            Library.sectionKey(s, c, s == subject && c == chapter && x == old ? new : x)
        }
        scheduleSave()
    }

    static func sectionKey(_ subject: String, _ chapter: String, _ section: String) -> String {
        chapterKey(subject, chapter) + "\u{1}" + section
    }

    /// 章节页里折起来的节。纯界面状态，跟出不出题无关。
    private(set) var collapsedSections: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: Keys.collapsedSections) ?? [])

    func isSectionCollapsed(_ subject: String, _ chapter: String, _ section: String) -> Bool {
        collapsedSections.contains(Library.sectionKey(subject, chapter, section))
    }

    func toggleSectionCollapsed(_ subject: String, _ chapter: String, _ section: String) {
        let key = Library.sectionKey(subject, chapter, section)
        if collapsedSections.remove(key) == nil { collapsedSections.insert(key) }
        UserDefaults.standard.set(Array(collapsedSections), forKey: Keys.collapsedSections)
    }

    /// 这阵子不刷的节（用户 2026-10-19 要的：「节不能选择练或者不练，最小的可选单位还是章」）。
    /// 跟章节同一套：**黑名单**、不动进度和排期、`inScope` 一并挡掉（刷和练都不出）。
    /// 钥匙里带着科目和章名（`sectionKey`），「没分节」那一堆是节名为空的那把钥匙。
    private(set) var mutedSections: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: Keys.mutedSections) ?? [])

    func isSectionMuted(_ subject: String, _ chapter: String, _ section: String) -> Bool {
        !mutedSections.isEmpty && mutedSections.contains(Library.sectionKey(subject, chapter, section))
    }

    func toggleSectionMuted(_ subject: String, _ chapter: String, _ section: String) {
        let key = Library.sectionKey(subject, chapter, section)
        if mutedSections.remove(key) == nil { mutedSections.insert(key) }
        UserDefaults.standard.set(Array(mutedSections), forKey: Keys.mutedSections)
    }

    /// 节的名单（不刷的、折起来的）钥匙里带着科目和章名：改名、挪课、删掉时得跟着换，
    /// 不然改完名它自己变回「全刷」，或者以后导一份同名的进来带着老状态 —— 章节那边踩过的坑。
    /// - Parameter transform: 给出新钥匙；`nil` = 这条丢掉。
    private func rekeySections(_ transform: (_ subject: String, _ chapter: String, _ section: String) -> String?) {
        func rekey(_ keys: Set<String>) -> Set<String> {
            Set(keys.compactMap { key in
                let parts = key.components(separatedBy: "\u{1}")
                guard parts.count == 3 else { return key }
                return transform(parts[0], parts[1], parts[2])
            })
        }
        mutedSections = rekey(mutedSections)
        collapsedSections = rekey(collapsedSections)
        UserDefaults.standard.set(Array(mutedSections), forKey: Keys.mutedSections)
        UserDefaults.standard.set(Array(collapsedSections), forKey: Keys.collapsedSections)
    }

    // MARK: - 出题源

    func question(for atom: Atom, mode: Mode, avoiding: ItemKind?) -> Question? {
        if mode == .study { return studyQuestion(for: atom) }
        for kind in preferredKinds(for: atom, mode: mode, avoiding: avoiding) {
            if let question = question(for: atom, kind: kind, in: mode) { return question }
        }
        return nil
    }

    /// 练：这个知识点下**这一轮要出的书上的题**。每道题自己一条进度（`Item.track`），所以挑的是题，不是题型。
    ///
    /// 到期的**全出**，挨着出：先出到期的老题（最早到期的先），再出没做过的（按书上的顺序 ——
    /// 题是照着书的顺序存进来的）。原来一轮一个知识点只出一道（怕同类的几道互相提示），
    /// 用户 2026-10-16 说「我刷题的速度很快」，改成随便出。
    /// 一道都不到期（刷里认不出来被顶到最前面的、突击点名的）就按老规矩挑一道：没露过面的、坑过人的优先。
    /// 今天出过的不出 —— 同一天里看见同一道题两次，考的是短期记忆。
    func studyQuestions(for atom: Atom) -> [Question] {
        let now = Date()
        // 标了「简单」的先不出（突击也不出），等他手动放回来。
        let stock = studyStock(of: atom.id).filter { $0.easyAt == nil }.filter { item in
            guard let last = item.stats.lastShownAt else { return true }
            return !Calendar.current.isDate(last, inSameDayAs: now)
        }
        let due = stock.filter { !$0.studyTrack.isNew && $0.studyTrack.dueAt <= now }
            .sorted { $0.studyTrack.dueAt < $1.studyTrack.dueAt }
        let picks = due + stock.filter { $0.studyTrack.isNew }
        if !picks.isEmpty { return picks.map { present(atom, $0) } }
        return stock.max(by: { score($0) < score($1) }).map { [present(atom, $0)] } ?? []
    }

    /// 错题集「重练」点名的那几道书上的题，按点名的顺序出（`MistakeBook.redo` 挑的）。
    /// 从库里现取一遍：错题集是打开那一刻数的，中间可能删了、标了出得不好。
    func redoQuestions(_ itemIDs: [UUID]) -> [Question] {
        var owner: [UUID: (Atom, Item)] = [:]
        for atom in atoms {
            for item in studyStock(of: atom.id) where item.easyAt == nil { owner[item.id] = (atom, item) }
        }
        return itemIDs.compactMap { owner[$0] }.map { present($0.0, $0.1) }
    }

    /// 只要一道的时候（`question(for:mode:avoiding:)`）：就是上面那一串的头一道。
    func studyQuestion(for atom: Atom) -> Question? { studyQuestions(for: atom).first }

    /// 这个知识点下这一轮会出几道书上的题。首页练那张卡片数的是题，不是知识点。
    func studyDueCount(of atom: Atom) -> Int { studyQuestions(for: atom).count }

    /// 还在出的书上原题（没退役、没标成出得不好）。
    private func studyStock(of atomID: UUID) -> [Item] {
        items(of: atomID).filter { $0.origin == .manual && !$0.retired && !$0.stats.flagged }
    }

    /// 指定题型出题。收尾的「合上书复述」要的就是 `.recall`。
    ///
    /// 走**刷**那条路：它要的是按知识点现拼的一道，不是教辅原题。
    func question(for atom: Atom, kind: ItemKind) -> Question? {
        question(for: atom, kind: kind, in: .drill)
    }

    /// - Parameter mode: 出给哪条模式用。**这个参数不是摆设** ——
    ///   两条模式的题来源完全不同，规矩就下面这一条。
    private func question(for atom: Atom, kind: ItemKind, in mode: Mode) -> Question? {
        var existing = items(of: atom.id).filter { $0.kind == kind && !$0.retired && !$0.stats.flagged }

        // **分界线在这儿，而且只在这儿：看来源，不看题型。**
        //
        // 刷 = 代码按要点拼的题（`.derived`），考的是那条知识点记住了没有。
        // 练 = 教辅原题（`.manual`），考的是书上那道题会不会做。
        //
        // 原题是**一次性**的东西：教辅作者写的干扰项和解析，值钱的正是
        // 「第一次见到它」那一下。在刷里被反复问上几轮之后，等你在练里遇见它，
        // 它已经不是新题了 —— 而练才是该拿它来考的地方（慢、能想、答完摊开解析）。
        //
        // 刷里还有一层：**出题老师写过这种题，就只用它写的**（`origin == .ai`），
        // 以前挖空拼出来的那几道不再拿出来。而且只认**现在还挂在知识点身上**的那几道 ——
        // 重抽过、在待审里丢掉过的，库里的旧版本对不上签名，就不再出。
        let authored = mode == .drill ? ItemFactory.authored(kind, for: atom) : []
        switch mode {
        case .drill where !authored.isEmpty:
            let current = Set(authored.map { ItemFactory.signature($0.payload) })
            existing = existing.filter { $0.origin == .ai && current.contains(ItemFactory.signature($0.payload)) }
            // 还没露过面的先出：老师写了三道，别让第一道反复出、另外两道永远轮不上。
            // 「露过面」要连被你标成烂题、退役掉的一起算，否则它们会被当成新题再请回来。
            let seen = Set(items(of: atom.id).filter { $0.origin == .ai }.map { ItemFactory.signature($0.payload) })
            if let fresh = authored.filter({ !seen.contains(ItemFactory.signature($0.payload)) }).randomElement() {
                store(fresh)
                return present(atom, fresh)
            }
            // 都见过了：**只有上次栽过的原样再出**（用户 2026-10-21 定的，原话「保证每个知识点出的题目都是新的，
            // 除非上次这个题目做错了」）。答对过的题再出，他认出的是题、不是知识点 —— 秒答，等于没复习。
            // 没有栽过的，挑隔得最久没见的那道（认题的印象最淡）。今天出过的照旧往后放：刚看完答案再问是短期记忆。
            let notToday = existing.filter { item in
                guard let last = item.stats.lastShownAt else { return true }
                return !Calendar.current.isDateInToday(last)
            }
            let pool = notToday.isEmpty ? existing : notToday
            let oldest = { (items: [Item]) in items.min { ($0.stats.lastShownAt ?? .distantPast) < ($1.stats.lastShownAt ?? .distantPast) } }
            if let pick = oldest(pool.filter(\.stats.missed)) ?? oldest(pool) {
                return present(atom, pick)
            }
        case .drill: existing = existing.filter { $0.origin == .derived }
        case .study: existing = existing.filter { $0.origin == .manual }
        }

        // 今天已经出过的不算数 —— 同一天里看见同一道题两次，考的是短期记忆。
        let fresh = existing.filter { item in
            guard let last = item.stats.lastShownAt else { return true }
            return !Calendar.current.isDateInToday(last)
        }

        if let best = fresh.max(by: { score($0) < score($1) }) {
            return present(atom, best)
        }

        // **练绝不现造。** 库里没有教辅原题，那就是没有题 ——
        // 练里冒出一道机器拼的四选一，等于把刷原样搬进了练。
        guard mode == .drill else { return nil }

        // 老师写的几道今天都出过了：宁可重复一道，也不退回去挖空。
        if !authored.isEmpty {
            return existing.max(by: { score($0) < score($1) }).map { present(atom, $0) }
        }

        // 库里没有能用的，现造一道，立刻落库。
        let pool = neighbours(of: atom)
        guard var minted = ItemFactory.make(kind, for: atom, pool: pool) else { return nil }
        // 标成「出得不好」的那道，别原样再造一遍请回来 —— 那等于标了白标。
        let banned = Set(items(of: atom.id).filter(\.stats.flagged).map { ItemFactory.signature($0.payload) })
        if banned.contains(ItemFactory.signature(minted.payload)) {
            return existing.max(by: { score($0) < score($1) }).map { present(atom, $0) }
        }
        let signatures = Set(existing.map { ItemFactory.signature($0.payload) })
        if signatures.contains(ItemFactory.signature(minted.payload)) {
            // 造出来的和已有的一样，说明这个知识点这个题型就这么几种问法，
            // 那就退回去用旧的（宁可重复，也不能没题）。
            if let fallback = existing.max(by: { score($0) < score($1) }) {
                return present(atom, fallback)
            }
        }
        minted.origin = .derived
        store(minted)
        return present(atom, minted)
    }

    /// 出题的最后一道工序：**选项当场重洗**，每次出现都是新顺序。
    ///
    /// 洗过的顺序和换过字母的解析**不存回库里**（`apply` 写回时换回存着的那份）：
    /// 存着的顺序是书上的 ABCD，书上解析里的「故选(D)」全靠它才指得对。原来是洗完就存回去，
    /// 做过一次，书上的顺序就再也找不回来了。
    private func present(_ atom: Atom, _ item: Item) -> Question {
        var shown = item
        var rng = SystemRandomNumberGenerator()
        // 解析里的字母要在洗牌**之前**换成原话：洗完就不知道书上的 D 是哪一个了。
        shown.note = item.readableNote
        shown.payload = item.payload.shuffledOptions(using: &rng)
        return Question(atom: atom, item: shown)
    }

    /// 挑题的偏好：没出过的先出，坑过人的多出，刚出过的往后放。
    private func score(_ item: Item) -> Double {
        var value = 0.0
        if item.origin == .manual { value += 2 }          // 老师的原题永远优先
        if item.stats.lastShownAt == nil { value += 1.5 } // 没露过面的先上
        if let last = item.stats.lastShownAt {
            value += min(Date().timeIntervalSince(last) / (7 * 24 * 3600), 1)
        }
        if let rate = item.stats.firstTryRate { value += (1 - rate) }
        return value
    }

    /// 刷这次该用哪种问法：按这条轨当前的档位在阶梯上挑（判断 → 选择 → 遮挡回忆 → 自述），
    /// 同档挑不出来就往下降一档（宁可问得简单点，也不能没题）。
    /// `avoiding` 和上次用过的题型往后排：同一轮里换个问法再考一遍。
    /// 练不走这儿：它挑的是哪一道书上的题（`studyQuestion`），不是题型。
    private func preferredKinds(for atom: Atom, mode: Mode, avoiding: ItemKind?) -> [ItemKind] {
        let track = atom.track(mode)
        switch mode {
        case .drill:
            return atom.availableKinds(in: .drill).sorted { left, right in
                rank(left, stage: track.stage, avoiding: avoiding, last: track.lastKind)
                    < rank(right, stage: track.stage, avoiding: avoiding, last: track.lastKind)
            }
        case .study:
            // 练不按题型挑，按题挑（`studyQuestion`），不会走到这儿。
            return []
        }
    }

    private func rank(_ kind: ItemKind, stage: Int, avoiding: ItemKind?, last: ItemKind?) -> Int {
        var penalty = abs(kind.stage - stage) * 10
        if kind.stage > stage { penalty += 5 }   // 宁可降档，不要越级
        if kind == avoiding { penalty += 100 }
        if kind == last { penalty += 20 }
        return penalty
    }

    /// 同章节的其它知识点 —— 干扰项从这里借，才像真的。
    private func neighbours(of atom: Atom) -> [Atom] {
        let sameChapter = atoms.filter { $0.chapter == atom.chapter && $0.id != atom.id }
        return sameChapter.isEmpty ? atoms.filter { $0.id != atom.id } : sameChapter
    }

    // MARK: - 编解码

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
