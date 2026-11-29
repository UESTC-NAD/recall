import Foundation

/// 数据放在哪。
///
/// **没用 iCloud 的容器接口**（`url(forUbiquityContainerIdentifier:)`）：
/// 那套要代码签名和 iCloud 权限，而这个 App 是本地自用、**没签名**的。
/// 换个办法一样管用：直接把数据目录指到 iCloud 云盘那个普通文件夹里
/// （`~/Library/Mobile Documents/com~apple~CloudDocs/`），系统照样同步。
///
/// 代价要说清楚：**两台机器同时开着会互相覆盖**。
/// 这不是真正的同步（没有合并、没有冲突处理），是「把文件放在云盘上」。
/// 单人一台一台轮着用没问题，这也正是这个 App 的用法。
enum DataLocation {

    private static let key = "dataDirectory"

    /// 现在用的那个目录。
    static var current: URL {
        #if !os(macOS)
        if let picked { return picked }
        #endif
        if let path = UserDefaults.standard.string(forKey: key), !path.isEmpty {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }
        return local
    }

    /// 这台机器上的老地方。
    static var local: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recall", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// iCloud 云盘里那个文件夹。云盘没开就是 nil。
    ///
    /// **只在 Mac 上有。** iPhone 上够不着别的 App 的云盘目录（沙盒挡着），
    /// 要在手机上同步得走真正的 iCloud 容器 —— 那需要代码签名和权限，
    /// 而这个 App 是本地自用、没签名的。手机那边先老实用本机目录。
    static var cloud: URL? {
        #if os(macOS)
        let drive = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        return drive.appendingPathComponent("记得", isDirectory: true)
        #else
        return nil
        #endif
    }

    static var isCloud: Bool {
        guard let cloud else { return false }
        return current.standardizedFileURL == cloud.standardizedFileURL
    }

    /// 要搬的那几个文件。**`reviews.jsonl` 也搬** —— 它是只追加的流水，
    /// 丢了不影响做题，但「哪道题坑过我」的历史就没了。
    /// 错因和配图（`图/` 是个文件夹）是后来才有的，一开始漏了 —— 搬过去的题会「如图所示」对着一片空白。
    static let files = ["knowledge.json", "reviews.jsonl", "inbox.json", "ai.json", "mistakes.jsonl", "图"]

    // MARK: - iPhone：从「文件」里选云盘那个文件夹

    #if !os(macOS)
    private static let bookmarkKey = "dataBookmark"

    /// 用户在「文件」里选中的那个文件夹（云盘里 Mac 搬过去的「记得」）。
    ///
    /// iPhone 上软件只能碰自己的地盘，别的地方得用户亲手选一次、系统发一张「长期通行证」
    /// （bookmark），以后每次启动凭它进去。**一次启动只解析一次**：换了文件夹要重开 App 才生效 ——
    /// 题库、待审都是启动时读进内存的，半路换目录的话，一半东西写到新地方、一半还在老地方。
    private static let picked: URL? = {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
              url.startAccessingSecurityScopedResource() else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return url
    }()

    static var isPicked: Bool { picked != nil }
    static var hasPick: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

    /// 认下用户选的文件夹。**里面得有题库**（`knowledge.json`）才认：选错了地方的话，
    /// 下次启动软件会在那儿新起一份空题库，看着像「我的题全没了」。
    static func adopt(_ url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard CloudFile.exists(url.appendingPathComponent("knowledge.json")) else {
            throw Trouble.failed("这个文件夹里没有题库（knowledge.json）。要选的是 iCloud 云盘里的「记得」—— 先在 Mac 的设置里点「搬到 iCloud 云盘」。")
        }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        // 一次性搬家的标记是记在每台机器上的。那边的题库早就搬过了，这台再搬一遍会把进度搬乱
        // （`splitStudyProgressByItem` 会拿汇总盖掉一道题自己的进度）。
        UserDefaults.standard.set(true, forKey: "migrated.studyPerItem")
        UserDefaults.standard.set(true, forKey: "migrated.sourceSplit")
    }

    static func forgetPick() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }
    #endif

    enum Trouble: LocalizedError {
        case noCloud
        case wouldOverwrite(String)
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .noCloud:
                return "这台机器上没找到 iCloud 云盘。系统设置里先把 iCloud 云盘打开。"
            case .wouldOverwrite(let name):
                return "那边已经有 \(name) 了。\n先去那个文件夹里看一眼：要是那份更新，直接留着别搬；要是没用，删掉再来。我不会替你覆盖。"
            case .failed(let why):
                return "搬不过去：\(why)"
            }
        }
    }

    /// 搬家。**复制，不删原件** —— 搬完发现不对还能改回来。
    ///
    /// 目标已经有同名文件时**一律停下来问人**，绝不覆盖：
    /// 那边那份很可能是另一台机器刚写的，覆盖掉就是把那台机器的进度抹了。
    static func move(to destination: URL) throws {
        let manager = FileManager.default
        let source = current
        guard source.standardizedFileURL != destination.standardizedFileURL else { return }
        do {
            try manager.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            throw Trouble.failed(error.localizedDescription)
        }

        for name in files where manager.fileExists(atPath: destination.appendingPathComponent(name).path) {
            guard manager.fileExists(atPath: source.appendingPathComponent(name).path) else { continue }
            throw Trouble.wouldOverwrite(name)
        }
        for name in files {
            let from = source.appendingPathComponent(name)
            guard manager.fileExists(atPath: from.path) else { continue }
            do {
                try manager.copyItem(at: from, to: destination.appendingPathComponent(name))
            } catch {
                throw Trouble.failed("\(name)：\(error.localizedDescription)")
            }
        }
        UserDefaults.standard.set(destination.path, forKey: key)
    }

    static func useCloud() throws {
        guard let cloud else { throw Trouble.noCloud }
        try move(to: cloud)
    }

    static func useLocal() throws {
        try move(to: local)
    }
}
