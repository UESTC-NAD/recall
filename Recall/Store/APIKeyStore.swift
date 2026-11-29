import Foundation
import Security

/// API key 的存放处。
///
/// 放钥匙串（macOS 自己的密码保险箱）而不是普通设置文件：
/// 设置文件是明文的，备份、同步、把文件发给别人的时候都可能把钥匙一起带出去。
/// **这个项目里的任何 JSON 文件都不该出现 key。**
enum APIKeyStore {
    private static let service = "com.example.Recall"

    /// 这一次运行里已经取出来的 key，取过就不再去动钥匙串。
    ///
    /// **这不是性能优化，是为了不烦人。** 这个 App 没有代码签名，
    /// 系统认不出它是不是上次存钥匙的那个程序，于是每次**读取数据**都会弹框问密码。
    /// 刷题刷到一半突然弹出来要密码，比什么都糟。
    private static var cache: [String: String] = [:]

    static func key(for account: String) -> String? {
        if let hit = cache[account] { return hit }
        guard let value = read(account) else { return nil }
        cache[account] = value
        return value
    }

    static func set(_ value: String?, for account: String) {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            cache[account] = nil
            delete(account)
        } else {
            cache[account] = trimmed
            write(trimmed, account)
        }
    }

    /// 有没有存过 —— **只问「在不在」，不取内容**。
    ///
    /// 关键就在这儿：钥匙串只有在读**数据**时才会弹框要密码，
    /// 光问「这条记录存在吗」不会。而界面上每画一次「问一下」按钮都要判断一次有没有
    /// 配 key，要是这一步就去取数据，你每答一道题都会被问一次密码。
    static func hasKey(for account: String) -> Bool {
        if cache[account] != nil { return true }
        var lookup = query(account)
        lookup[kSecReturnAttributes as String] = true   // 只要属性，不要 data
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        return SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess
    }

    /// 只显示头尾。设置页拿它确认「存进去的是哪一把」，又不必把整串亮出来。
    static func masked(for account: String) -> String? {
        guard let key = read(account) else { return nil }
        guard key.count > 12 else { return String(repeating: "•", count: key.count) }
        return key.prefix(8) + "…" + key.suffix(4)
    }

    // MARK: - 钥匙串

    private static func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    private static func read(_ account: String) -> String? {
        var lookup = query(account)
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8),
              !string.isEmpty
        else { return nil }
        return string
    }

    private static func write(_ value: String, _ account: String) {
        let base = query(account)
        let data = Data(value.utf8)
        // 先试更新，没有再新建。
        let updated = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecItemNotFound {
            var insert = base
            insert[kSecValueData as String] = data
            insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(insert as CFDictionary, nil)
        }
    }

    private static func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }
}
