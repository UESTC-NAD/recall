import Foundation
import Observation

/// 一条等着你点头的知识点。
///
/// 模型抽出来的东西**不直接进题库**。理由很实在：抽错一条，你要刷它三个月，
/// 而且刷得越熟错得越深。审几十条知识点翻得完，审几百道题翻不完 ——
/// 所以关卡设在知识点这一层，题还是由程序照着要点拼。
struct Pending: Identifiable, Codable, Hashable {
    var id = UUID()
    var atom: Atom
    /// 跟着它一起来的原题（课本题、老师的题）。
    var items: [Item] = []
    /// 同一次抽出来的共用一个批次号，可以整批放行、整批丢掉。
    var batch = UUID()
    /// 从哪儿来的：文件名、「粘贴的文字」、「拍的照片」。
    var origin = ""
    /// 解析时发现的毛病（比如某条要点的关键词跟正文对不上）。审的时候要看得见。
    var problems: [String] = []
    /// 这条知识点底下有几道原题**没抄进来**。
    ///
    /// **只能是 Optional**：待审文件是逐条解码的，一条读不出来就整条丢掉，
    /// 加个必填字段等于把已经躺在里面的那些全抹了。（这条是仓库铁律，
    /// 跟往作答流水里加字段是同一回事。）
    var droppedItems: Int?
    /// Claude 改「出得不好的题」交上来的：换掉的是库里哪一道（整道题的快照，待审里要摆出来对比）。
    /// 收下之后那道旧题记成「改好了」（`Library.markFixed`），照旧不出。Optional，理由同上。
    var replacing: Item?
    /// **只改标注**的条目（Claude 用 `annotate` 补分节交上来的）：`atom` 是题库里那条原样的一份，
    /// 收下时**不走 `merge`**，只把这几样改到题库里那条身上（`Library.applyEdits`）。
    /// Optional，理由同上。
    var edits: PendingEdits?
    var createdAt = Date()
}

/// 只改标注：内容、题、进度一概不动。
struct PendingEdits: Codable, Hashable {
    /// 放进哪一节；nil = 节不动。`""` = 拿出来不分节。
    var section: String?
    /// 改之前在哪一节（摆给人看「从哪儿 → 到哪儿」用）。
    var fromSection: String?
    /// 书上的题用到了哪几条知识点：题 id（字符串）→ 知识点 id。连接器那头已经按标题找好了 id。
    var uses: [String: [UUID]]?

    /// 待审里那一行字。
    var summary: String {
        var parts: [String] = []
        if let section {
            let from = (fromSection ?? "").isEmpty ? "没分节" : fromSection!
            parts.append("节：\(from) → \(section.isEmpty ? "没分节" : section)")
        }
        if let uses, !uses.isEmpty { parts.append("给 \(uses.count) 道书上的题标上「用到了哪几条知识点」") }
        return parts.joined(separator: "；")
    }
}

/// 待审队列。存成 `inbox.json`，跟题库分开两个文件。
///
/// 分开是有意的：**模型写的东西永远碰不到 `knowledge.json`**，
/// 除非你按了「收下」。一次抽疯了的结果最多把这个文件搞乱，
/// 删掉重来就是，进度一点不受影响。
@MainActor
@Observable
final class Inbox {
    private(set) var pending: [Pending] = []

    private let directory: URL
    var fileURL: URL { directory.appendingPathComponent("inbox.json") }

    init(directory: URL? = nil) {
        self.directory = directory ?? Library.defaultDirectory
        load()
        watch()
    }

    /// 上一次读 / 写时文件的修改时间。对不上 = 别人动过（Claude 通过连接器放了东西进来）。
    private var stamp: Date?
    private var watcher: DispatchSourceFileSystemObject?

    var count: Int { pending.count }
    var isEmpty: Bool { pending.isEmpty }

    /// 按批次分组，新的在上面。
    var batches: [(id: UUID, origin: String, at: Date, items: [Pending])] {
        var order: [UUID] = []
        var table: [UUID: [Pending]] = [:]
        for item in pending {
            if table[item.batch] == nil { order.append(item.batch) }
            table[item.batch, default: []].append(item)
        }
        return order.compactMap { id in
            guard let group = table[id], let first = group.first else { return nil }
            return (id, first.origin, first.createdAt, group)
        }.sorted { $0.at > $1.at }
    }

    // MARK: - 进出

    func add(_ newcomers: [Pending]) {
        refresh()
        pending.append(contentsOf: newcomers)
        save()
    }

    /// 收下：并进题库，从队列里拿掉。
    @discardableResult
    func approve(_ item: Pending, into library: Library) -> Bool {
        refresh()
        if let edits = item.edits {
            library.applyEdits(edits, to: item.atom.id)
        } else {
            library.merge(atoms: [item.atom], items: carried(item, in: library))
        }
        if let old = item.replacing { library.markFixed(old) }
        pending.removeAll { $0.id == item.id }
        save()
        return true
    }

    /// 改好的书上原题接着旧题的练进度（`Library.inheritingProgress`）：是同一道题改对了，不是新题。
    private func carried(_ item: Pending, in library: Library) -> [Item] {
        guard let old = item.replacing else { return item.items }
        return library.inheritingProgress(of: old, into: item.items)
    }

    func approveBatch(_ batch: UUID, into library: Library) {
        refresh()
        let group = pending.filter { $0.batch == batch }
        guard !group.isEmpty else { return }
        for item in group { if let edits = item.edits { library.applyEdits(edits, to: item.atom.id) } }
        let whole = group.filter { $0.edits == nil }
        if !whole.isEmpty {
            library.merge(atoms: whole.map(\.atom), items: whole.flatMap { carried($0, in: library) })
        }
        for old in group.compactMap(\.replacing) { library.markFixed(old) }
        pending.removeAll { $0.batch == batch }
        save()
    }

    /// 不要：直接丢掉。**丢掉的东西不留档** —— 留着也不会有人回头看，
    /// 只会让这个文件越来越大。要的话重抽一次就是。
    func reject(_ item: Pending) {
        refresh()
        pending.removeAll { $0.id == item.id }
        save()
    }

    func rejectBatch(_ batch: UUID) {
        refresh()
        pending.removeAll { $0.batch == batch }
        save()
    }

    /// 整批换个科目、章节。
    ///
    /// 抽的时候章节是先定好的（软件里抽是抽之前选，Claude 抽是照书的页眉自己定），
    /// 定错了原来只能整批丢掉重抽。**名字要跟题库里那一章一字不差**，
    /// 收下时才认得出是同一章、并进去 —— 所以界面上优先让人从已有的章节里挑。
    func move(batch: UUID, subject: String, chapter: String) {
        refresh()
        for index in pending.indices where pending[index].batch == batch {
            pending[index].atom.subject = subject
            pending[index].atom.chapter = chapter
        }
        save()
    }

    /// 审的时候顺手改一改（改标题、删掉一条离谱的要点）。
    func update(_ item: Pending) {
        refresh()
        guard let index = pending.firstIndex(where: { $0.id == item.id }) else { return }
        pending[index] = item
        save()
    }

    // MARK: - 读写

    private func load() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        stamp = modified()
        guard let data = CloudFile.read(fileURL) else { return }
        // 逐条解码：一条坏的丢掉，其余照收。
        let decoded = try? Library.decoder.decode([Lenient<Pending>].self, from: data)
        pending = decoded?.compactMap(\.value) ?? []
    }

    private func save() {
        guard let data = try? Library.encoder.encode(pending) else { return }
        try? CloudFile.write(data, to: fileURL)
        stamp = modified()
    }

    // MARK: - 别人往里放了东西

    /// **待审文件不只软件自己写**：Claude 通过连接器（`Connector/main.swift`）也往里放。
    /// 软件是把整份待审攥在内存里、改一下就整份写回去的 —— 不先看一眼文件，
    /// 一按「收下」就把 Claude 刚放进来的那一批**一声不响地盖掉了**。
    /// 所以每次动手之前先比一下修改时间，变了就重读。文件是真相，内存只是它的副本。
    func refresh() {
        guard modified() != stamp else { return }
        load()
    }

    private func modified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    /// 盯着数据目录：Claude 放进来的东西**当场冒出来**，不用重开软件。
    ///
    /// 盯的是目录不是文件：写文件用的是「先写临时文件再换名」（`.atomic`），
    /// 换完之后老文件就不是这个文件了，盯着它的那个钩子从此再也不响。
    /// 目录里任何一个文件变了都会响（题库存盘也算），`refresh` 自己比修改时间，多响几次没关系。
    private func watch() {
        let handle = open(directory.path, O_EVTONLY)
        guard handle >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
        source.setCancelHandler { close(handle) }
        source.resume()
        watcher = source
    }
}
