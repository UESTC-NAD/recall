import Foundation

/// 数据目录里的文件一律经这里读写。
///
/// 用户 2026-10-16 定的用法：**手机上刷，Mac 上导题、审题**，两边指着 iCloud 云盘里同一个「记得」文件夹。
/// 云盘里的文件不能像本机文件那样直接读写：
/// - iPhone 上没下载下来的文件只是个占位（`.knowledge.json.icloud`），直接读读到的是「没有这个文件」。
///   经过系统协调（`NSFileCoordinator`）去读，系统会先把它下载下来再交给你。
/// - 不经协调写进去的东西，云盘那头不一定知道它变了，同步可能迟迟不发生。
///
/// 本机目录走这里也一样能用，只是多一层不花什么的手续，所以不分情况，一律走。
enum CloudFile {

    static func read(_ url: URL) -> Data? {
        var result: Data?
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &failure) { real in
            result = try? Data(contentsOf: real)
        }
        return result
    }

    static func write(_ data: Data, to url: URL) throws {
        var failure: NSError?
        var inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { real in
            do { try data.write(to: real, options: .atomic) } catch { inner = error }
        }
        if let error = failure ?? inner { throw error }
    }

    /// 往只追加的流水后面接一行。**不整份重写**：两边各自追加的行都得留下。
    static func append(_ data: Data, to url: URL) throws {
        var failure: NSError?
        var inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forMerging, error: &failure) { real in
            do {
                if !FileManager.default.fileExists(atPath: real.path) {
                    FileManager.default.createFile(atPath: real.path, contents: nil)
                }
                let handle = try FileHandle(forWritingTo: real)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } catch { inner = error }
        }
        if let error = failure ?? inner { throw error }
    }

    /// 文件的修改时间。拿来认「另一台机器动过它没有」。
    static func modified(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    /// 有这个文件，或者它在云盘上、只是这台机器还没下载（`.名字.icloud` 占位）。
    static func exists(_ url: URL) -> Bool {
        if FileManager.default.fileExists(atPath: url.path) { return true }
        let placeholder = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".icloud")
        return FileManager.default.fileExists(atPath: placeholder.path)
    }
}
