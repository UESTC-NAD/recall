import Foundation

/// 查 Mac 自带的《牛津英汉汉英词典》（用户 2026-10-21 要的：释义要有出处，不让 Claude 凭记忆写）。
///
/// 系统只公开了「按默认词典查一段字」那一个接口，指定不了是哪本 —— 默认那本可能是英英的。
/// 所以走 DictionaryServices 里没公开的那几个函数，按名字挑出牛津英汉。自用软件，系统哪天改了就查不到，
/// 那时候 `look_up` 会明说，Claude 退回去问他，不会悄悄改成凭记忆写。
enum Oxford {
    static let name = "牛津英汉汉英词典"

    struct Entry {
        var word: String
        /// 词典里的词头。跟查的那个不一样时（他记的是变形、或者拼错了）要说出来。
        var headword: String
        /// 美式音标，`/…/`。
        var phonetic: String
        /// 去掉了网页标签和拼音的整段释义，一个义项一行。
        var text: String
    }

    enum Trouble: Error { case unavailable, missing }

    private typealias CopyAvailable = @convention(c) () -> Unmanaged<CFSet>?
    private typealias GetName = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?
    private typealias CopyRecords = @convention(c) (CFTypeRef, CFString, UnsafeRawPointer?, UnsafeRawPointer?) -> Unmanaged<CFArray>?
    private typealias RecordCopyData = @convention(c) (CFTypeRef, Int) -> Unmanaged<CFString>?
    private typealias RecordHeadword = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?

    private static let library = dlopen("/System/Library/Frameworks/CoreServices.framework/Frameworks/DictionaryServices.framework/DictionaryServices", RTLD_NOW)

    private static func function<T>(_ symbol: String, as type: T.Type) -> T? {
        guard let library, let pointer = dlsym(library, symbol) else { return nil }
        return unsafeBitCast(pointer, to: type)
    }

    /// 所有装着的词典。整个集合一直攥着：词典对象由它持有，放掉集合就只剩挑出来那一个在撑着，不保险。
    private static let all: [AnyObject] = {
        guard let available = function("DCSCopyAvailableDictionaries", as: CopyAvailable.self),
              let set = available()?.takeRetainedValue() else { return [] }
        return (set as NSSet).allObjects as [AnyObject]
    }()

    /// 那本词典本身。找一次就记住：所有词典挨个问名字要好一会儿。
    private static let dictionary: AnyObject? = {
        guard let getName = function("DCSDictionaryGetName", as: GetName.self) else { return nil }
        return all.first { getName($0)?.takeUnretainedValue() as String? == name }
    }()

    static func look(_ word: String) throws -> Entry {
        guard let dictionary,
              let records = function("DCSCopyRecordsForSearchString", as: CopyRecords.self),
              let copyData = function("DCSRecordCopyData", as: RecordCopyData.self),
              let headword = function("DCSRecordGetHeadword", as: RecordHeadword.self) else { throw Trouble.unavailable }
        // 名字里带 Copy，可实际交回来的不归我们 —— 当成归我们的放掉一次，开了优化编译当场崩（撞过）。
        // 不放就是每查一个词漏一点点，连接器跑一天也就几 KB，认了。
        guard let found = records(dictionary, word as CFString, nil, nil)?.takeUnretainedValue() as? [AnyObject],
              !found.isEmpty else { throw Trouble.missing }
        // 词头一模一样的那条优先（查 lead 会同时出来 lead¹ 带领、lead² 铅 —— 都要）。
        let exact = found.filter { (headword($0)?.takeUnretainedValue() as String?)?.lowercased() == word.lowercased() }
        let picked = exact.isEmpty ? [found[0]] : exact
        var phonetic = ""
        var texts: [String] = []
        for record in picked {
            guard let html = copyData(record, 0)?.takeRetainedValue() as String? else { continue }
            if phonetic.isEmpty { phonetic = american(html) }
            texts.append(plain(html))
        }
        return Entry(word: word,
                     headword: headword(picked[0])?.takeUnretainedValue() as String? ?? word,
                     phonetic: phonetic.isEmpty ? "" : "/\(phonetic)/",
                     text: texts.joined(separator: "\n\n"))
    }

    /// 美式音标：词典里每个词都给英美两种，他考的是考研，按美式（扇贝默认也是美音）。
    private static func american(_ html: String) -> String {
        guard let range = html.range(of: #"dialect="AmE" class="ph">([^<]+)"#, options: .regularExpression) else { return "" }
        return String(html[range]).components(separatedBy: ">").last?.trimmingCharacters(in: .whitespaces) ?? ""
    }

    /// 网页 → 纯文字：去标签、去拼音、去开头的词头和音标，一个义项一行。
    static func plain(_ html: String) -> String {
        var text = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (from, to) in ["&lt;": "<", "&gt;": ">", "&amp;": "&", "&quot;": "\"", "&#39;": "'", "\u{a0}": " "] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        // 开头是「fiery | BrE …, AmE … |」，音标另给了。
        if let bar = text.range(of: #"^[^|]*\|[^|]*\|"#, options: .regularExpression) { text.removeSubrange(bar) }
        // 拼音：紧跟在汉字（或「为…带路…」那种省略号）后面、带声调符号的一串（「燃烧着的 ránshāozhe de」）。
        // 只认带声调的 —— 后面的英文（「某物 sth」）没有声调符号，不会被误删。
        let tone = "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜ"
        let letters = "a-zA-Z\(tone)ü'’"
        text = text.replacingOccurrences(
            of: "(?<=[\\p{Han}…]) (?=[\(letters) ]*[\(tone)])[\(letters)]+(?: [\(letters)]+)*",
            with: "", options: .regularExpression)
        // 一个义项、一个例子、一种词性各占一行，Claude 读得清，抄进词条也整齐。
        text = text.replacingOccurrences(of: "\\s*([①-⑳▸])", with: "\n$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+([A-H]\\. )", with: "\n\n$1", options: .regularExpression)
        // 没有 A. B. 编号的词性换段（「…领舞. intransitive verb」）也另起一段。
        text = text.replacingOccurrences(
            of: "(?<![A-H])\\.\\s+(noun|adjective|adverb|intransitive verb|transitive verb|preposition|conjunction|pronoun|exclamation|PHRASAL VERBS)",
            with: ".\n\n$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        return text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
