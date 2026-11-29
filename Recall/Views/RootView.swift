import SwiftUI
import UniformTypeIdentifiers

/// 要给谁改名。
enum RenameTarget: Hashable, Identifiable {
    case subject(String)
    case chapter(subject: String, name: String)

    var id: Self { self }

    var current: String {
        switch self {
        case .subject(let name): return name
        case .chapter(_, let name): return name
        }
    }

    var what: String {
        switch self {
        case .subject: return "这门课改叫"
        case .chapter: return "这一章改叫"
        }
    }
}

/// 正要删掉的东西。**代价在弹框弹出来之前就数好了。**
///
/// 「确定要删吗？」问了等于没问 —— 人在那一下是按肌肉记忆点「确定」的。
/// 拦得住手的是具体的数：「23 个已经开始记的进度一起没」。
struct Doomed {
    enum What {
        case subject(String)
        case chapter(subject: String, name: String)
        case atom(Atom)
    }
    var what: What
    var title: String
    var cost: Library.Cost

    var question: String {
        switch what {
        case .subject: return "删掉「\(title)」这门课？"
        case .chapter: return "删掉「\(title)」这一章？"
        case .atom: return "删掉「\(title)」？"
        }
    }

    var detail: String {
        var lines: [String] = []
        switch what {
        case .atom:
            lines.append("它和挂在它下面的 \(cost.items) 道题一起没。")
        default:
            lines.append("\(cost.atoms) 个知识点、\(cost.items) 道题一起没。")
        }
        if cost.started > 0 {
            lines.append("其中 \(cost.started) 个已经开始记进度了。"
                + "知识点能再导一次，进度不能 —— 那是一次一次答出来的。")
        }
        lines.append("删之前会把整份题库抄一份放在数据目录里。想反悔，"
            + "把那个 knowledge.json.bak-… 改回 knowledge.json 就全回来了。")
        return lines.joined(separator: "\n\n")
    }
}

/// 删除确认。首页（课、章）和章节页（知识点）都要用，所以做成一个修饰器。
struct DeleteConfirm: ViewModifier {
    @Environment(Library.self) private var library
    @Binding var doomed: Doomed?
    @Binding var note: String?

    func body(content: Content) -> some View {
        content
            .alert(doomed?.question ?? "删掉？", isPresented: .init(
                get: { doomed != nil },
                set: { if !$0 { doomed = nil } }
            )) {
                Button("算了", role: .cancel) { doomed = nil }
                Button("删掉", role: .destructive) { commit() }
            } message: {
                Text(doomed?.detail ?? "")
            }
            .alert("删掉了", isPresented: .init(
                get: { note != nil },
                set: { if !$0 { note = nil } }
            )) {
                Button("好") { note = nil }
            } message: {
                Text(note ?? "")
            }
    }

    /// 备份抄不成就什么都不删（`Library.commitRemoval` 那条规矩），
    /// 所以这儿拿不到备份路径 = 一个字都没动，得原样说出来。
    private func commit() {
        guard let target = doomed else { return }
        let backup: URL?
        switch target.what {
        case .subject(let name): backup = library.removeSubject(name)
        case .chapter(let subject, let name): backup = library.removeChapter(name, in: subject)
        case .atom(let atom): backup = library.remove(atom)
        }
        doomed = nil
        if let backup {
            note = "「\(target.title)」删掉了。\n\n删之前那一份抄在数据目录里：\n"
                + "\(backup.lastPathComponent)\n\n改回 knowledge.json 就全回来了，进度也在。"
        } else {
            note = "没删成：备份没抄下来，所以一个字都没动。"
                + (library.errorMessage.map { "\n\n\($0)" } ?? "")
        }
    }
}

extension View {
    func deleteConfirm(_ doomed: Binding<Doomed?>, note: Binding<String?>) -> some View {
        modifier(DeleteConfirm(doomed: doomed, note: note))
    }
}

/// 拖动时传的那个字符串。
///
/// 科目和章节都能拖，但**不能互相拖** —— 所以前面带个记号，
/// 放下的时候先认一眼是不是同类，不是就不接。
enum DragKey {
    static func subject(_ name: String) -> String { "S\u{1}" + name }
    static func chapter(_ subject: String, _ name: String) -> String {
        "C\u{1}" + subject + "\u{1}" + name
    }

    static func parseSubject(_ key: String) -> String? {
        let parts = key.components(separatedBy: "\u{1}")
        return parts.count == 2 && parts[0] == "S" ? parts[1] : nil
    }

    static func parseChapter(_ key: String) -> (subject: String, name: String)? {
        let parts = key.components(separatedBy: "\u{1}")
        return parts.count == 3 && parts[0] == "C" ? (parts[1], parts[2]) : nil
    }
}

/// 一门课被拖到另一门课头上时，到底想干嘛。
///
/// 靠**落点的高低**区分，跟访达、笔记软件里拖文件夹是一个路子：
/// 落在行的上下边缘 = 排顺序；落在中间 = 并进去，当它的一章。
///
/// 不用「按住某个键」来区分：那种约定没人猜得到，也没地方写。
struct SubjectDrop: DropDelegate {
    let subject: String
    let library: Library
    @Binding var nestTarget: String?

    /// 行高大约 70，中间那 40% 算「并进去」。
    private static let rowHeight: CGFloat = 70

    private func isNesting(_ info: DropInfo) -> Bool {
        let y = info.location.y
        return y > SubjectDrop.rowHeight * 0.3 && y < SubjectDrop.rowHeight * 0.7
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) }

    func dropEntered(info: DropInfo) { refresh(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        refresh(info)
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) {
        if nestTarget == subject { nestTarget = nil }
    }

    private func refresh(_ info: DropInfo) {
        let nesting = isNesting(info)
        if nesting { nestTarget = subject } else if nestTarget == subject { nestTarget = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let nesting = isNesting(info)
        nestTarget = nil
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        let target = subject
        let library = library
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let key = object as? String, let moved = DragKey.parseSubject(key), moved != target
            else { return }
            Task { @MainActor in
                withAnimation(.snappy) {
                    if nesting {
                        library.nestSubject(moved, into: target)
                    } else {
                        library.moveSubject(moved, before: target)
                    }
                }
            }
        }
        return true
    }
}

/// 一轮的目标：哪条模式、哪些知识点。
struct SessionTarget: Hashable {
    var title: String
    var mode: Mode
    var atomIDs: [UUID]
    var isCram = false
    /// 练里点名要做的那几道书上的题（错题集「重练」）。有它就照它出，不看 `atomIDs` 到没到期。
    var itemIDs: [UUID]? = nil

    /// 「再学一组」：今天的刷完了还想学。没东西可学时是 nil，按钮就不摆。
    @MainActor
    static func extraGroup(_ library: Library) -> (target: SessionTarget, label: String)? {
        let group = library.extraGroup()
        let atoms = group.fresh + group.ahead
        guard !atoms.isEmpty else { return nil }
        let parts = [group.fresh.isEmpty ? nil : "\(group.fresh.count) 个新的",
                     group.ahead.isEmpty ? nil : "提前复习 \(group.ahead.count) 个"].compactMap { $0 }
        return (SessionTarget(title: "再学一组", mode: .drill, atomIDs: atoms.map(\.id)),
                parts.joined(separator: " + "))
    }
}

enum Route: Hashable {
    /// 章节页得同时知道是哪门课的哪一章 —— 两门课都有「第 2 章」。
    case chapter(subject: String, name: String)
    case atom(UUID)
    case session(SessionTarget)
}

/// 首页。
///
/// 最显眼的位置放两个按钮：**刷**和**练**，各自写着今天有多少待办、大概要花多久。
/// 人是按「手头有多少时间」来选模式的 —— 排队的三分钟和书桌前的半小时，
/// 要做的事完全不一样。所以这是两个并列的入口，不是设置里的一个开关。
struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(Inbox.self) private var inbox
    @State private var path: [Route] = []
    @State private var reviewing = false
    @State private var mistakesOpen = false
    @State private var flaggedOpen = false
    @State private var easyOpen = false
    @State private var extracting = false
    @State private var renaming: RenameTarget?
    /// 正在挪哪一章。
    @State private var relocating: Relocating?
    /// 挪没挪成的那句话。
    @State private var moveNote: String?

    struct Relocating: Identifiable {
        var subject: String
        var chapter: String
        var id: String { subject + "\u{1}" + chapter }
    }
    @State private var newName = ""
    /// 正被拖着的那一行，拖的时候把它自己压暗。
    @State private var dragging: String?
    /// 正悬停在哪一门课的「并进去」区。拖到行中间才亮。
    @State private var nestTarget: String?
    @State private var importing = false
    @State private var importSummary: String?
    @State private var cramming = false
    @State private var settings = false
    @State private var doomed: Doomed?
    @State private var removalNote: String?

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Palette.ink.ignoresSafeArea()
                AuroraBackground(tint: Palette.violet, intensity: 0).opacity(0.5).ignoresSafeArea()
                content
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .chapter(let subject, let name):
                    ChapterView(subject: subject, chapter: name, path: $path)
                case .atom(let id):
                    AtomDetailView(atomID: id)
                case .session(let target):
                    // 「再学一组」在 SessionView 里原地换，不走这儿。
                    SessionView(target: target, path: $path)
                }
            }
            .toolbar {
                ToolbarItem {
                    Button {
                        extracting = true
                    } label: {
                        Label("抽知识点", systemImage: "wand.and.stars")
                    }
                    .help("从资料抽知识点")
                }
                ToolbarItem {
                    Button {
                        reviewing = true
                    } label: {
                        // 有东西等着审的时候，图标里那个点会亮 —— 不做红色角标，
                        // 这不是别人给你发的消息，是你自己让模型抽的东西。
                        Label("待审", systemImage: inbox.isEmpty ? "tray" : "tray.full.fill")
                    }
                    .help(inbox.isEmpty ? "待审（空的）" : "待审 \(inbox.count) 条")
                }
                ToolbarItem {
                    Button {
                        mistakesOpen = true
                    } label: {
                        Label("错题集", systemImage: "exclamationmark.bubble")
                    }
                    .help("错题集：做错过的题和你记的错因")
                }
                ToolbarItem {
                    Button {
                        flaggedOpen = true
                    } label: {
                        Label("出得不好的题", systemImage: "flag")
                    }
                    .help("标成「出得不好」、等 Claude 改的题")
                }
                ToolbarItem {
                    Button {
                        settings = true
                    } label: {
                        Label("设置", systemImage: "slider.horizontal.3")
                    }
                }
                ToolbarItem {
                    Button {
                        importing = true
                    } label: {
                        Label("导入题库", systemImage: "square.and.arrow.down")
                    }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                let outcome = library.importBundle(from: url)
                importSummary = summarize(outcome)
            case .failure(let error):
                importSummary = "没能打开这个文件：\(error.localizedDescription)"
            }
        }
        .alert("导入结果", isPresented: .init(
            get: { importSummary != nil },
            set: { if !$0 { importSummary = nil } }
        )) {
            Button("好") { importSummary = nil }
        } message: {
            Text(importSummary ?? "")
        }
        .sheet(isPresented: $settings) {
            SettingsView()
        }
        .sheet(isPresented: $reviewing) {
            InboxView()
        }
        .sheet(isPresented: $mistakesOpen) {
            MistakesView { target in
                mistakesOpen = false
                path.append(.session(target))
            }
        }
        .sheet(isPresented: $flaggedOpen) {
            FlaggedView()
        }
        .sheet(isPresented: $easyOpen) {
            EasyView()
        }
        .sheet(isPresented: $extracting) {
            ExtractView()
        }
        .deleteConfirm($doomed, note: $removalNote)
        .alert(renaming?.what ?? "改名", isPresented: .init(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("新名字", text: $newName)
            Button("取消", role: .cancel) { renaming = nil }
            Button("改") { commitRename() }
        } message: {
            Text("改完之后，这底下所有知识点跟着走，进度、排期、屏蔽状态一个不丢。")
        }
        .sheet(item: $relocating) { target in
            ChapterMoveSheet(subject: target.subject, chapter: target.chapter) { why in
                moveNote = why
            }
        }
        .alert("没挪成", isPresented: .init(
            get: { moveNote != nil },
            set: { if !$0 { moveNote = nil } }
        )) {
            Button("好") { moveNote = nil }
        } message: {
            Text(moveNote ?? "")
        }
        .sheet(isPresented: $cramming) {
            CramSheet { target in
                cramming = false
                path.append(.session(target))
            }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let message = library.errorMessage {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(Palette.bad)
                        .padding(12)
                        .glassCard(radius: 14)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { drillCard; modeCard(.study) }
                    VStack(spacing: 14) { drillCard; modeCard(.study) }
                }
                if library.atoms.contains(where: { !$0.recognition.isNew }) {
                    forecastRow
                }
                cramRow
                easyRow
                chapterList
            }
            .padding(20)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("记得")
                .font(.system(size: 34, weight: .heavy, design: .rounded))
                .foregroundStyle(Palette.text)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(Palette.textDim)
        }
    }

    /// 屏蔽了章节的时候要把「范围内还有多少」写出来。
    /// 否则首页说「58 个知识点」，今天却只给你 12 个，看着像出了故障。
    private var subtitle: String {
        var text = "\(library.atoms.count) 个知识点 · 掌握 \(library.masteredCount()) 个"
        if library.hasMuted {
            text += " · 这次只刷 \(library.atomsInScope.count) 个"
        }
        return text
    }

    /// 刷这张卡片显示的是**今天的账**：还剩几个新的、几个要复习。
    ///
    /// 人是按「手头有多少时间」来决定做不做的，所以把量和预计耗时摆在最显眼处；
    /// 清完了就换成连续天数 —— 背单词软件靠的就是这个。
    private var drillCard: some View {
        let plan = library.todayPlan()
        let total = plan.newLeft + plan.reviewLeft
        // 今天的刷完了，这张卡片就变成「再学一组」的入口（用户 2026-10-17 要的）
        let extra = total == 0 ? SessionTarget.extraGroup(library) : nil
        return Button {
            if let extra {
                path.append(.session(extra.target))
                return
            }
            let atoms = library.queue(.drill)
            guard !atoms.isEmpty else { return }
            path.append(.session(SessionTarget(
                title: "今天要刷的", mode: .drill, atomIDs: atoms.map(\.id)
            )))
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Mode.drill.label)
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .foregroundStyle(Palette.violet)
                    Spacer()
                    if total > 0 {
                        HStack(spacing: 8) {
                            countPill("新学", plan.newLeft, Palette.gold)
                            countPill("复习", plan.reviewLeft, Palette.cyan)
                        }
                    }
                }
                Text(Mode.drill.tagline)
                    .font(.subheadline)
                    .foregroundStyle(Palette.textDim)
                HStack(spacing: 8) {
                    Text(total > 0 ? "约 \(drillMinutes(plan)) 分钟" : "今天的刷完了")
                        .foregroundStyle(total > 0 ? Palette.violet : Palette.textFaint)
                    if let extra {
                        Text("· 再学一组（\(extra.label)）")
                            .foregroundStyle(Palette.violet)
                    }
                    if library.streakDays > 0 {
                        Text("· 连续 \(library.streakDays) 天")
                            .foregroundStyle(Palette.gold)
                    }
                }
                .font(.footnote)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(radius: 20, fill: total > 0 ? Palette.surfaceStrong : Palette.surface)
        }
        .buttonStyle(.plain)
        .disabled(total == 0 && extra == nil)
        .opacity(total == 0 && extra == nil ? 0.55 : 1)
    }

    private func countPill(_ label: String, _ count: Int, _ tint: Color) -> some View {
        VStack(spacing: 1) {
            Text("\(count)")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(count > 0 ? tint : Palette.textFaint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Palette.textFaint)
        }
    }

    /// 新学的一个要在本轮里撞见三次左右，复习的一次就过，都按一次八秒算。
    private func drillMinutes(_ plan: (newLeft: Int, reviewLeft: Int)) -> Int {
        max(1, (plan.newLeft * 3 + plan.reviewLeft) * 8 / 60)
    }

    /// 未来七天的复习量。
    ///
    /// 「用了艾宾浩斯曲线」这件事得看得见 —— 不然它只是后台的一串数字，
    /// 你也没法判断今天多学几个会不会把周末埋掉。
    private var forecastRow: some View {
        let data = library.forecast()
        let peak = max(1, data.map(\.count).max() ?? 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text("接下来七天要复习的")
                .font(.caption)
                .foregroundStyle(Palette.textDim)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(Array(data.enumerated()), id: \.offset) { index, entry in
                    VStack(spacing: 4) {
                        Text(entry.count > 0 ? "\(entry.count)" : " ")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Palette.textDim)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(index == 0 ? Palette.violet : Palette.violet.opacity(0.4))
                            .frame(height: max(3, 52 * CGFloat(entry.count) / CGFloat(peak)))
                        Text(Self.dayLabel(index, entry.day))
                            .font(.caption2)
                            .foregroundStyle(Palette.textFaint)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .glassCard(radius: 16)
    }

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "E"
        return f
    }()

    private static func dayLabel(_ index: Int, _ day: Date) -> String {
        switch index {
        case 0: return "今天"
        case 1: return "明天"
        default: return weekdayFormatter.string(from: day)
        }
    }

    private func modeCard(_ mode: Mode) -> some View {
        let due = library.dueCount(mode)
        let count = min(due, mode.sessionSize)
        return Button {
            let atoms = library.queue(mode)
            guard !atoms.isEmpty else { return }
            path.append(.session(SessionTarget(
                title: mode == .drill ? "今天要刷的" : "今天要练的",
                mode: mode,
                atomIDs: atoms.map(\.id)
            )))
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(mode.label)
                        .font(.system(size: 40, weight: .heavy, design: .rounded))
                        .foregroundStyle(Palette.accent(mode))
                    Spacer()
                    if due > 0 {
                        Text("\(count)")
                            .font(.system(size: 40, weight: .heavy, design: .rounded))
                            .foregroundStyle(Palette.text)
                    }
                }
                Text(mode.tagline)
                    .font(.subheadline)
                    .foregroundStyle(Palette.textDim)
                // 练那张空着时**要说清是哪种空**。
                // 「今天没有到期的」和「这门课根本没导过题」是两回事，
                // 后者摆个 0 会让人以为软件坏了 —— 练只出教辅原题，
                // 只导过讲义、没导过题的时候，它本来就该是空的。
                Text(due > 0 ? "约 \(minutes(mode, count)) 分钟"
                             : (mode == .study && library.stocked(.study).isEmpty
                                ? "还没导过题 —— 练做的是书上的原题"
                                : "今天没有到期的"))
                    .font(.footnote)
                    .foregroundStyle(due > 0 ? Palette.accent(mode) : Palette.textFaint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(radius: 20, fill: due > 0 ? Palette.surfaceStrong : Palette.surface)
        }
        .buttonStyle(.plain)
        .disabled(due == 0)
        .opacity(due == 0 ? 0.55 : 1)
    }

    /// 刷按十秒一题，练按三分钟一题。宁可说多一点 ——
    /// 说好「三分钟」结果花了十分钟，下次就不想点了。
    private func minutes(_ mode: Mode, _ count: Int) -> Int {
        mode == .drill ? max(1, count * 10 / 60) : max(1, count * 3)
    }

    private var cramRow: some View {
        Button {
            cramming = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "bolt.fill").foregroundStyle(Palette.gold)
                VStack(alignment: .leading, spacing: 2) {
                    Text("突击").font(.headline).foregroundStyle(Palette.text)
                    Text("不管排期，挑一章，弱的先出").font(.caption).foregroundStyle(Palette.textDim)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.textFaint)
            }
            .padding(14)
            .glassCard(radius: 16)
        }
        .buttonStyle(.plain)
    }

    /// 标了「简单」的有几道。一道都没有就不摆这一行 —— 首页不多一个用不上的入口。
    @ViewBuilder
    private var easyRow: some View {
        let count = library.easyAtoms().count + library.easyItems().count
        if count > 0 {
            Button {
                easyOpen = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle").foregroundStyle(Palette.good)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("简单题 \(count) 道").font(.headline).foregroundStyle(Palette.text)
                        Text("你觉得会了、先不出的，在这儿放回来").font(.caption).foregroundStyle(Palette.textDim)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Palette.textFaint)
                }
                .padding(14)
                .glassCard(radius: 16)
            }
            .buttonStyle(.plain)
        }
    }

    private var chapterList: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("题库").font(.headline).foregroundStyle(Palette.textDim)
                Spacer()
                if library.hasMuted {
                    Button("全都刷") { library.unmuteAll() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(Palette.violet)
                }
            }
            if library.atoms.isEmpty {
                Text("题库是空的。用右上角「导入题库」读一份 JSON 进来，格式见 题库/格式.md。")
                    .font(.footnote)
                    .foregroundStyle(Palette.textFaint)
                    .padding(14)
                    .glassCard(radius: 14)
            } else if library.atomsInScope.isEmpty {
                Text("一门都没勾，今天不会有题。")
                    .font(.footnote)
                    .foregroundStyle(Palette.gold)
                    .padding(14)
                    .glassCard(radius: 14)
            }
            ForEach(library.subjects, id: \.self) { subject in
                subjectRow(subject)
                if !library.isCollapsed(subject) {
                    ForEach(library.chapters(in: subject), id: \.self) { chapter in
                        chapterRow(subject, chapter)
                            .padding(.leading, 18)   // 缩进，一眼看出谁挂在谁下面
                    }
                }
            }
        }
    }

    static func subjectLabel(_ subject: String) -> String {
        subject.isEmpty ? "未分科" : subject
    }

    /// 科目行。
    ///
    /// 左边那个勾是**范围开关**：关掉它，底下所有章节一起不出题。
    /// 点行上别的地方是**折叠**：课多了以后，展开的章节会把首页撑得老长，
    /// 而你平时只盯着在学的那一两门。
    ///
    /// 折叠和屏蔽是两回事：折起来的课照样出题，只是列表里不摊开。
    /// 所以折叠用的是箭头，屏蔽用的是勾，不共用一个控件。
    private func subjectRow(_ subject: String) -> some View {
        let atoms = library.atoms(in: subject)
        let muted = library.isSubjectMuted(subject)
        let collapsed = library.isCollapsed(subject)
        let chapterCount = library.chapters(in: subject).count
        return HStack(spacing: 0) {
            scopeToggle(muted: muted, size: 21) { library.toggleSubject(subject) }
            Button {
                withAnimation(.snappy(duration: 0.22)) { library.toggleCollapsed(subject) }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(RootView.subjectLabel(subject))
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Palette.text)
                        Text(muted ? "\(atoms.count) 个知识点 · 这阵子不刷"
                                   : "\(atoms.count) 个知识点 · \(chapterCount) 章")
                            .font(.caption)
                            .foregroundStyle(muted ? Palette.textFaint : Palette.textDim)
                    }
                    Spacer()
                    trackRing(atoms, .drill)
                    trackRing(atoms, .study)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Palette.textFaint)
                        .rotationEffect(.degrees(collapsed ? -90 : 0))
                        .frame(width: 14)
                }
                .padding(.vertical, 12)
                .padding(.trailing, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(collapsed ? "展开这门课的章节" : "折起这门课")
        }
        .glassCard(radius: 16, fill: Palette.surfaceStrong)
        // 悬停在「并进去」区时整行镶个边 —— 不给反馈的话，
        // 「往中间拖是并进去、往边上拖是排顺序」这件事没人猜得到。
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Palette.gold, lineWidth: 2)
                .opacity(nestTarget == subject ? 1 : 0)
        )
        .opacity(dragging == DragKey.subject(subject) ? 0.35 : (muted ? 0.45 : 1))
        .contextMenu {
            Button("改名…") { startRename(.subject(subject)) }
            Divider()
            Button("删掉这门课…", role: .destructive) { askDelete(.subject(subject)) }
        }
        .draggable(DragKey.subject(subject)) {
            // 拖起来时手上跟着的那个小标签。
            Text(RootView.subjectLabel(subject)).padding(8).background(Palette.surfaceStrong)
        }
        .onDrop(of: [.text], delegate: SubjectDrop(subject: subject, library: library,
                                                  nestTarget: $nestTarget))
        .padding(.top, 6)
    }

    /// 弹框弹出来之前先把代价数清楚 —— 数完才知道该吓唬人还是该放行。
    private func askDelete(_ what: Doomed.What) {
        switch what {
        case .subject(let name):
            doomed = Doomed(what: what, title: RootView.subjectLabel(name),
                            cost: library.cost(of: library.atoms(in: name)))
        case .chapter(let subject, let name):
            doomed = Doomed(what: what, title: name.isEmpty ? "未分章" : name,
                            cost: library.cost(of: library.atoms(in: subject, chapter: name)))
        case .atom(let atom):
            doomed = Doomed(what: what, title: atom.title, cost: library.cost(of: [atom]))
        }
    }

    private func startRename(_ target: RenameTarget) {
        newName = target.current
        renaming = target
    }

    /// 章节行。左边那个勾是**范围开关**：取消掉，这一章就不再进今天的刷和练。
    ///
    /// 开关放在列表上，不放进设置页 —— 你是在看着「第 5 章还有 20 个没学」
    /// 的时候才决定这次先不管它的，不是在设置里翻着找的时候。
    ///
    /// 屏蔽不动进度。放回来的时候，该到期的照样到期。
    private func chapterRow(_ subject: String, _ chapter: String) -> some View {
        let atoms = library.atoms(in: subject, chapter: chapter)
        let own = library.isChapterMuted(subject: subject, chapter: chapter)
        // 科目整个关了的时候，底下的章节也灰着 —— 但勾还是它自己的那个状态，
        // 不然把科目放回来之后，你会以为章节被偷偷改过。
        let dimmed = own || library.isSubjectMuted(subject)
        return HStack(spacing: 0) {
            scopeToggle(muted: own, size: 19) {
                library.toggleChapter(subject: subject, chapter: chapter)
            }
            Button {
                path.append(.chapter(subject: subject, name: chapter))
            } label: {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(chapter.isEmpty ? "未分章" : chapter)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.text)
                        Text((own ? "\(atoms.count) 个知识点 · 这次不刷"
                             : mutedSections(atoms) > 0 ? "\(atoms.count) 个知识点 · 有 \(mutedSections(atoms)) 节不刷"
                             : "\(atoms.count) 个知识点") + previewNote(atoms))
                            .font(.caption)
                            .foregroundStyle(own ? Palette.textFaint : Palette.textDim)
                    }
                    Spacer()
                    trackRing(atoms, .drill)
                    trackRing(atoms, .study)
                    Image(systemName: "chevron.right").foregroundStyle(Palette.textFaint)
                }
                .padding(.vertical, 14)
                .padding(.trailing, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .glassCard(radius: 16)
        .opacity(dragging == DragKey.chapter(subject, chapter) ? 0.35 : (dimmed ? 0.45 : 1))
        .contextMenu {
            Button("改名…") { startRename(.chapter(subject: subject, name: chapter)) }
            Button("挪到别的课…") { relocating = Relocating(subject: subject, chapter: chapter) }
            Divider()
            Button("删掉这一章…", role: .destructive) {
                askDelete(.chapter(subject: subject, name: chapter))
            }
        }
        .draggable(DragKey.chapter(subject, chapter)) {
            Text(chapter.isEmpty ? "未分章" : chapter).padding(8).background(Palette.surface)
        }
        .dropDestination(for: String.self) { items, _ in
            // 只接同一门课里的章节 —— 跨课拖过来的话，「移到谁前面」根本无从谈起。
            guard let moved = items.compactMap(DragKey.parseChapter).first,
                  moved.subject == subject else { return false }
            withAnimation(.snappy) { library.moveChapter(moved.name, before: chapter, in: subject) }
            return true
        }
    }

    /// 这一章里关掉了几节。章节行上要说出来：不然点进去才发现少了一块，以为题丢了。
    /// 这一章里还停在预习那一版的有几条。学完了该让 Claude 按复习再抽一遍 —— 首页上看得见还剩多少。
    private func previewNote(_ atoms: [Atom]) -> String {
        let count = atoms.filter { $0.prep == .preview }.count
        return count > 0 ? " · \(count) 条预习时抽的" : ""
    }

    private func mutedSections(_ atoms: [Atom]) -> Int {
        Set(atoms.filter { library.isSectionMuted($0.subject, $0.chapter, $0.section) }.map(\.section)).count
    }

    private func scopeToggle(muted: Bool, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: muted ? "circle" : "checkmark.circle.fill")
                .font(.system(size: size))
                .foregroundStyle(muted ? Palette.textFaint : Palette.violet)
                .frame(width: 46, height: 46)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(muted ? "放回来" : "这阵子先不刷")
    }

    /// 两个环：认得多少、会做多少。分开显示是这个 App 的立场 ——
    /// 合成一个数字就看不出「认得出但写不出」这件事了。
    private func trackRing(_ atoms: [Atom], _ mode: Mode) -> some View {
        let value = atoms.isEmpty ? 0 : atoms.reduce(0.0) { $0 + $1.track(mode).progress } / Double(atoms.count)
        return VStack(spacing: 3) {
            MasteryRing(value: value, size: 34, tint: Palette.accent(mode))
            Text(mode.label).font(.caption2).foregroundStyle(Palette.textFaint)
        }
    }

    /// 改名落地。
    ///
    /// 名字重了**就是合并**（两门课并成一门），不拦 —— 改错了想合回去，
    /// 这是唯一的办法。
    private func commitRename() {
        defer { renaming = nil }
        guard let renaming else { return }
        switch renaming {
        case .subject(let old):
            library.renameSubject(old, to: newName)
        case .chapter(let subject, let old):
            library.renameChapter(old, to: newName, in: subject)
        }
    }

    private func summarize(_ result: Importer.Result) -> String {
        var lines = ["读进来 \(result.atoms.count) 个新知识点、\(result.items.count) 道原题。"]
        if !result.problems.isEmpty {
            lines.append("\n有 \(result.problems.count) 条没收：")
            lines.append(contentsOf: result.problems.prefix(6).map { "· \($0)" })
            if result.problems.count > 6 { lines.append("…") }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 章节

/// 刷的阶梯：判断 → 选择 → 回忆 → 自述。
///
/// **练不摆档位** —— 它出的是书上的原题，书上印什么题就是什么题，谈不上阶梯。
func drillStageLabel(_ stage: Int) -> String {
    ["判断", "选择", "回忆", "自述"][max(0, min(stage, 3))]
}

struct ChapterView: View {
    @Environment(Library.self) private var library
    let subject: String
    let chapter: String
    @Binding var path: [Route]
    @State private var doomed: Doomed?
    @State private var removalNote: String?
    /// 正在挪哪个知识点（右键单挪一个）。
    @State private var moving: Atom?
    @State private var moveNote: String?
    /// 多选：一条一条挪太麻烦（用户 2026-10-14 原话）。点「选择」进来，点行打勾，底下一条栏统一挪。
    @State private var selecting = false
    @State private var picked: Set<UUID> = []
    @State private var movingPicked = false
    /// 复制：跟挪是一对，选法一样，只是原来那条留着。
    @State private var copying: Atom?
    @State private var copyingPicked = false
    /// 放进哪一节：右键单个 / 多选一批。
    @State private var sectioning: Atom?
    @State private var sectioningPicked = false
    /// 正在改名的那一节。
    @State private var renamingSection: String?
    @State private var newSectionName = ""

    private var atoms: [Atom] { library.atoms(in: subject, chapter: chapter) }

    /// 按节分组，书上的顺序；没分节的那些放最后。**一节都没分时不分组**，跟原来一样平铺。
    private var groups: [(name: String, atoms: [Atom])] {
        let sections = library.sections(in: subject, chapter: chapter)
        guard !sections.isEmpty else { return [("", atoms)] }
        var result = sections.map { section in (section, atoms.filter { $0.section == section }) }
        let loose = atoms.filter { $0.section.isEmpty }
        if !loose.isEmpty { result.append(("", loose)) }
        return result
    }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            ScrollView {
                LazyVStack(spacing: 8) {
                    let grouped = groups
                    if grouped.count == 1 && grouped[0].name.isEmpty {
                        ForEach(atoms) { atom in
                            row(atom)
                        }
                    } else {
                        ForEach(grouped, id: \.name) { group in
                            sectionHeader(group.name, group.atoms)
                            if !library.isSectionCollapsed(subject, chapter, group.name) {
                                ForEach(group.atoms) { atom in
                                    row(atom)
                                }
                            }
                        }
                    }
                }
                // 进出多选时整张重画：知识点刚从一节挪到另一节的那一下，SwiftUI 会留着那一行的旧样子，
                // 退出多选了它还挂着勾（装上去点出来的）。
                .id(selecting)
                .padding(16)
                .frame(maxWidth: 820)
                .frame(maxWidth: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar }
        }
        .toolbar {
            ToolbarItem {
                Button(selecting ? "完成" : "选择") {
                    selecting.toggle()
                    picked = []
                }
            }
        }
        .deleteConfirm($doomed, note: $removalNote)
        // 知识点连同它的题一起挪：进度、排期不动，只换挂在哪儿。
        .sheet(item: $moving) { atom in
            ChapterPicker(title: "把「\(atom.title)」挪到哪一章", confirm: "挪过去",
                          subject: atom.subject, chapter: atom.chapter) { subject, chapter in
                moveNote = library.move(atom, toSubject: subject, chapter: chapter)
            }
        }
        .sheet(item: $copying) { atom in
            ChapterPicker(title: "把「\(atom.title)」复制到哪一章", confirm: "复制过去",
                          subject: atom.subject, chapter: atom.chapter) { subject, chapter in
                moveNote = library.copy(atom, toSubject: subject, chapter: chapter)
            }
        }
        .sheet(isPresented: $copyingPicked) {
            ChapterPicker(title: "把选中的 \(picked.count) 个知识点复制到哪一章", confirm: "复制过去",
                          subject: subject, chapter: chapter) { target, targetChapter in
                copyPicked(to: target, chapter: targetChapter)
            }
        }
        .sheet(item: $sectioning) { atom in
            SectionPicker(title: "把「\(MathText.plain(atom.title).replacingOccurrences(of: "$", with: ""))」放进哪一节",
                          subject: subject, chapter: chapter) { section in
                library.setSection([atom.id], to: section)
            }
        }
        .sheet(isPresented: $sectioningPicked) {
            SectionPicker(title: "把选中的 \(picked.count) 个知识点放进哪一节",
                          subject: subject, chapter: chapter) { section in
                library.setSection(picked, to: section)
                picked = []
                selecting = false
            }
        }
        .alert("这一节改叫", isPresented: .init(
            get: { renamingSection != nil },
            set: { if !$0 { renamingSection = nil } }
        )) {
            TextField("新名字", text: $newSectionName)
            Button("取消", role: .cancel) { renamingSection = nil }
            Button("改") {
                if let old = renamingSection {
                    library.renameSection(old, to: newSectionName, subject: subject, chapter: chapter)
                }
                renamingSection = nil
            }
        } message: {
            Text("改成已有的节名就是并进去。知识点的内容和进度都不动。")
        }
        .sheet(isPresented: $movingPicked) {
            ChapterPicker(title: "把选中的 \(picked.count) 个知识点挪到哪一章", confirm: "挪过去",
                          subject: subject, chapter: chapter) { target, targetChapter in
                movePicked(to: target, chapter: targetChapter)
            }
        }
        .alert("有几个没办成", isPresented: .init(
            get: { moveNote != nil },
            set: { if !$0 { moveNote = nil } }
        )) {
            Button("好") { moveNote = nil }
        } message: {
            Text(moveNote ?? "")
        }
        .navigationTitle(chapter)
    }

    /// 节的标题行：点一下折起来 / 摊开。两个小圆环是这一节刷、练的平均进度。
    /// 多选的时候点它是把这一节整个勾上（或整个取消）—— 按节分好的东西往往要整节一起挪。
    /// 左边那个勾是**范围开关**，跟首页章节行上那个一样：取消掉，这一节就不进今天的刷和练（不动进度）。
    private func sectionHeader(_ name: String, _ members: [Atom]) -> some View {
        let muted = library.isSectionMuted(subject, chapter, name)
        return HStack(spacing: 0) {
            if !selecting {
                Button {
                    library.toggleSectionMuted(subject, chapter, name)
                } label: {
                    Image(systemName: muted ? "circle" : "checkmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(muted ? Palette.textFaint : Palette.violet)
                        .padding(.leading, 6).padding(.top, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(muted ? "这一节放回来，接着刷和练" : "这一节这阵子先不刷、不练（进度不动）")
            }
            sectionTitle(name, members, muted: muted)
        }
        .opacity(muted && !selecting ? 0.5 : 1)
    }

    private func sectionTitle(_ name: String, _ members: [Atom], muted: Bool) -> some View {
        let collapsed = library.isSectionCollapsed(subject, chapter, name)
        let ids = Set(members.map(\.id))
        let allPicked = !ids.isEmpty && ids.isSubset(of: picked)
        let average = { (value: (Atom) -> Double) in
            members.isEmpty ? 0 : members.map(value).reduce(0, +) / Double(members.count)
        }
        return Button {
            if selecting {
                if allPicked { picked.subtract(ids) } else { picked.formUnion(ids) }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { library.toggleSectionCollapsed(subject, chapter, name) }
            }
        } label: {
            HStack(spacing: 10) {
                if selecting {
                    Image(systemName: allPicked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 17))
                        .foregroundStyle(allPicked ? Palette.violet : Palette.textFaint)
                } else {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.textFaint)
                        .frame(width: 14)
                }
                Text(name.isEmpty ? "没分节" : name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(name.isEmpty ? Palette.textDim : Palette.text)
                Text(muted ? "\(members.count) 条 · 这次不刷" : "\(members.count) 条")
                    .font(.caption).foregroundStyle(Palette.textFaint)
                Spacer()
                MasteryRing(value: average { $0.recognition.progress }, size: 20, tint: Palette.violet)
                MasteryRing(value: average { $0.production.progress }, size: 20, tint: Palette.calmAccent)
            }
            .padding(.horizontal, 6).padding(.top, 10).padding(.bottom, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if !name.isEmpty {
                Button("改名…") {
                    newSectionName = name
                    renamingSection = name
                }
            }
            Button("突击这一节（刷）") { cram(.drill, members) }
            Button("突击这一节（练）") { cram(.study, members) }
        }
    }

    /// 突击某一节：不管排期，这一节里最弱的先来（跟首页「突击」同一条路，只是范围点到节）。
    private func cram(_ mode: Mode, _ members: [Atom]) {
        let atoms = Scheduler.cram(mode: mode, atoms: members, limit: max(mode.sessionSize, members.count),
                                   stocked: library.stocked(mode))
        guard !atoms.isEmpty else {
            moveNote = mode == .study ? "这一节没有书上的题，练不了。" : "这一节没有刷得了的知识点。"
            return
        }
        let name = members.first?.section ?? ""
        path.append(.session(SessionTarget(title: "突击 · \(name.isEmpty ? chapter : name)",
                                           mode: mode, atomIDs: atoms.map(\.id), isCram: true)))
    }

    private func row(_ atom: Atom) -> some View {
        let chosen = picked.contains(atom.id)
        return Button {
            if selecting {
                if chosen { picked.remove(atom.id) } else { picked.insert(atom.id) }
            } else {
                path.append(.atom(atom.id))
            }
        } label: {
            HStack(spacing: 12) {
                if selecting {
                    Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19))
                        .foregroundStyle(chosen ? Palette.violet : Palette.textFaint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(RichText.line(atom.title))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Text(atom.kind.label)
                        // 老标记里有底下没有书上的题的（那时候还没这条规矩），练不了，就不摆
                        if atom.flaggedForStudy != nil, library.hasBookQuestions(atom) {
                            Text("待攻克").foregroundStyle(Palette.gold)
                        }
                        // 只摆「预习」：复习抽的是常态，每行都写一遍等于没写。要看的是哪些还停在预习那一版。
                        if atom.prep == .preview {
                            Text("预习时抽的").foregroundStyle(Palette.cyan)
                        }
                        if atom.easyAt != nil {
                            Text("简单 · 先不出").foregroundStyle(Palette.good)
                        }
                        Text("刷 \(drillStageLabel(atom.recognition.stage))档")
                    }
                    .font(.caption2)
                    .foregroundStyle(Palette.textFaint)
                }
                Spacer()
                MasteryRing(value: atom.recognition.progress, size: 26, tint: Palette.violet)
                MasteryRing(value: atom.production.progress, size: 26, tint: Palette.calmAccent)
            }
            .padding(12)
            .contentShape(Rectangle())
            .glassCard(radius: 14)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("放进哪一节…") { sectioning = atom }
            Button("挪到别的章…") { moving = atom }
            Button("复制到别的章…") { copying = atom }
            Divider()
            Button("删掉这个知识点…", role: .destructive) {
                doomed = Doomed(what: .atom(atom), title: atom.title,
                                cost: library.cost(of: [atom]))
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: 14) {
            Text(picked.isEmpty ? "点知识点打勾" : "已选 \(picked.count) 个")
                .font(.callout).foregroundStyle(Palette.textDim)
            Button(picked.count == atoms.count ? "全不选" : "全选") {
                picked = picked.count == atoms.count ? [] : Set(atoms.map(\.id))
            }
            .buttonStyle(.plain).foregroundStyle(Palette.violet)
            Spacer()
            Button("放进哪一节…") { sectioningPicked = true }
                .disabled(picked.isEmpty)
            Button("复制到别的章…") { copyingPicked = true }
                .disabled(picked.isEmpty)
            Button("挪到别的章…") { movingPicked = true }
                .disabled(picked.isEmpty)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .frame(maxWidth: 820)
        .glassCard(radius: 16, fill: Palette.surfaceStrong)
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    /// 复制跟挪一个路子：成的照复制，同名的攒起来一次说。原来那几条留在这儿，所以选中的不清空
    /// 也说得过去 —— 但清掉更不容易手滑再复制一遍。
    private func copyPicked(to target: String, chapter targetChapter: String) {
        let chosen = atoms.filter { picked.contains($0.id) }
        var stuck: [String] = []
        for atom in chosen where library.copy(atom, toSubject: target, chapter: targetChapter) != nil {
            stuck.append(MathText.plain(atom.title).replacingOccurrences(of: "$", with: ""))
        }
        picked = []
        selecting = false
        if !stuck.isEmpty {
            moveNote = "复制了 \(chosen.count - stuck.count) 个。另外 \(stuck.count) 个那一章里已经有同名的知识点，没复制："
                + stuck.prefix(5).joined(separator: "、") + (stuck.count > 5 ? "…" : "") + "。"
        }
    }

    /// 一个一个挪，挪不成的（目标章里有同名的）攒起来一次说清；挪成的照挪，不因为一条拦住全部。
    private func movePicked(to target: String, chapter targetChapter: String) {
        let chosen = atoms.filter { picked.contains($0.id) }
        var stuck: [String] = []
        for atom in chosen where library.move(atom, toSubject: target, chapter: targetChapter) != nil {
            stuck.append(MathText.plain(atom.title).replacingOccurrences(of: "$", with: ""))
        }
        picked = []
        selecting = false
        if !stuck.isEmpty {
            moveNote = "挪了 \(chosen.count - stuck.count) 个。另外 \(stuck.count) 个那一章里已经有同名的知识点，没挪："
                + stuck.prefix(5).joined(separator: "、") + (stuck.count > 5 ? "…" : "")
                + "。先改个名再挪。"
        }
    }
}

// MARK: - 突击

struct CramSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    var start: (SessionTarget) -> Void

    @State private var mode: Mode = .drill
    // nil = 全部。用可选值而不是空字符串：空字符串是「未分科 / 未分章」本身，
    // 跟「不限」是两个意思。
    @State private var subject: String?
    @State private var chapter: String?
    @State private var section: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("突击").font(.title2.bold()).foregroundStyle(Palette.text)
            Text("不管排期，把这一章最弱的先拉出来。考前用这个。")
                .font(.footnote).foregroundStyle(Palette.textDim)

            Picker("模式", selection: $mode) {
                ForEach(Mode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            Picker("科目", selection: $subject) {
                Text("全部").tag(String?.none)
                ForEach(library.subjects, id: \.self) {
                    Text(RootView.subjectLabel($0)).tag(String?.some($0))
                }
            }
            .onChange(of: subject) { chapter = nil }   // 换了科目，章节得跟着清

            if let subject {
                Picker("章节", selection: $chapter) {
                    Text("全部").tag(String?.none)
                    ForEach(library.chapters(in: subject), id: \.self) {
                        Text($0.isEmpty ? "未分章" : $0).tag(String?.some($0))
                    }
                }
                .onChange(of: chapter) { section = nil }
            }

            if let subject, let chapter, !library.sections(in: subject, chapter: chapter).isEmpty {
                Picker("节", selection: $section) {
                    Text("全部").tag(String?.none)
                    ForEach(library.sections(in: subject, chapter: chapter), id: \.self) {
                        Text($0).tag(String?.some($0))
                    }
                }
            }

            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("开始") {
                    // 点了名的就按你说的来，哪怕它被屏蔽了 ——
                    // 突击本来就是「不管排期、临时抱佛脚」，你都指着它了，
                    // 没道理再拿范围拦一道。两个都选「全部」才按范围走。
                    let pool = (subject == nil && chapter == nil) ? library.atomsInScope : library.atoms
                    let atoms = Scheduler.cram(
                        mode: mode, atoms: pool,
                        subject: subject, chapter: chapter, section: section,
                        limit: mode.sessionSize,
                        stocked: library.stocked(mode)
                    )
                    guard !atoms.isEmpty else { return }
                    let name = [subject.map(RootView.subjectLabel), chapter, section]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    start(SessionTarget(title: name.isEmpty ? "突击" : "突击 · \(name)",
                                        mode: mode, atomIDs: atoms.map(\.id), isCram: true))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Palette.inkSoft)
    }
}
