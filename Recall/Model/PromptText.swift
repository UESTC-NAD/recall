import Foundation

/// 题面文本的两件小事：挖空用的占位符，和判重用的归一化。
///
/// 这里原本是填空题的答案判定（整段从 FlashDrill 搬来的）。填空题删掉之后，
/// 判定部分跟着删了，留下的这两样是别处在用的：
/// 选择题的题干就是「把关键词挖成 ____ 的那句要点」；归一化用来判断
/// 库里是不是已经有一道一模一样的题了。
enum PromptText {

    /// 挖空的占位符。
    static let blankToken = "____"

    /// 归一化：全角转半角、去大小写、去空白、去标点。
    ///
    /// 夹在数字中间的小数点留着 —— 它不是标点，是数的一部分，
    /// `3.14` 和 `314` 不该被当成同一个东西。
    /// （FlashDrill 那版的注释写了这条规矩，但实现里 `punctuationCharacters`
    /// 把「.」也一并剥掉了，搬过来写测试时才发现。）
    static func normalize(_ text: String) -> String {
        let folded = text
            .applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        let scalars = Array(folded.lowercased().unicodeScalars)
        var result = ""
        for (index, scalar) in scalars.enumerated() {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if isDecimalPoint(scalars, index) {
                result.unicodeScalars.append(scalar)
                continue
            }
            if CharacterSet.punctuationCharacters.contains(scalar) { continue }
            if CharacterSet.symbols.contains(scalar) { continue }
            result.unicodeScalars.append(scalar)
        }
        return result
    }

    /// 去掉解析开头那个选项字母：「B。DES 把明文……」→「DES 把明文……」。
    ///
    /// 课本原题的解析都是这么写的，那个字母指的是**书上的**选项位置。
    /// 而这个 App 每次出题都会把选项重洗一遍（见 `ItemPayload.shuffledOptions`），
    /// 字母立刻就对不上了 —— 留着它比没有更糟，会把人往错的选项上引。
    /// 正确选项答完当场高亮，本来也不需要靠字母指路。
    ///
    /// 只吃开头那一个大写字母，而且后面必须**紧跟标点**。
    /// 「A 类地址的首字节……」这种正经解析绝不能被误伤 —— 所以空格不算收尾符号，
    /// 哪怕真有「B 分组密码」这种写法宁可不剥，剥错一个字比留个字母危险得多。
    static func stripAnswerLetter(_ note: String) -> String {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        var chars = Array(text)
        guard chars.count >= 3, let first = chars.first,
              first.isASCII, first.isUppercase, ("A"..."F").contains(String(first)) else { return note }
        let marks: Set<Character> = ["。", "、", "．", ".", "，", ",", "：", ":", "（", "("]
        guard marks.contains(chars[1]) else { return note }
        chars.removeFirst(2)
        let rest = String(chars).drop { $0 == " " || $0 == "　" }
        return rest.isEmpty ? note : String(rest)
    }

    /// 书上的解析里「故选(D)」这种字母指路，换成那个选项的原话：「故选「偶函数」」（用户 2026-10-17 拍的板）。
    ///
    /// 选项每次出题都重洗（`ItemPayload.shuffledOptions`），书上的 D 摆到哪儿都有可能 ——
    /// 实测那道 1997 年的题，正确的那个洗到了 A，解析还写着「故选(D)」，而他选的恰好是 D、被判错。
    /// **只在显示时换，存的原文一个字不动。** `options` 必须是**存着的那份顺序**（= 书上的顺序），
    /// 不能是洗过的。
    ///
    /// 只认一看就是在指选项的写法：「选(D)」「选 D」「选项 C」「（B）」。光秃秃的「A 是……」不换 ——
    /// 「A 类地址」「C 语言」里的字母不是选项，换错一个比留着更糟。公式（`$…$`）里的一律不碰。
    static func spellOutOptionLetters(_ note: String, options: [String]) -> String {
        guard !options.isEmpty, note.range(of: "[A-F]", options: .regularExpression) != nil else { return note }
        let patterns = [
            #"选项?\s*[（(]\s*([A-F])\s*[)）]"#,
            #"选项?\s*([A-F])(?![A-Za-z0-9])[ 　]?"#,     // 尾巴上那个空格一起吃掉：「选项 C 是」→「「散列码」是」
            #"[（(]\s*([A-F])\s*[)）]"#,
        ]
        let regexes = patterns.compactMap { try? NSRegularExpression(pattern: $0) }
        // 奇数段是公式，原样留着
        let parts = note.components(separatedBy: "$")
        return parts.enumerated().map { index, part -> String in
            guard index % 2 == 0 else { return part }
            var text = part
            for (which, regex) in regexes.enumerated() {
                let ns = text as NSString
                var out = ""
                var last = 0
                for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                    let letter = ns.substring(with: match.range(at: 1))
                    let slot = Int(letter.unicodeScalars.first!.value) - 65
                    guard slot < options.count else { continue }
                    out += ns.substring(with: NSRange(location: last, length: match.range.location - last))
                    let lead = which < 2 && ns.substring(with: match.range).hasPrefix("选项") ? "" : (which < 2 ? "选" : "")
                    out += lead + "「" + options[slot] + "」"
                    last = match.range.location + match.range.length
                }
                out += ns.substring(from: last)
                text = out
            }
            return text
        }.joined(separator: "$")
    }

    /// 前后都是数字的那个点，留着。
    private static func isDecimalPoint(_ scalars: [Unicode.Scalar], _ index: Int) -> Bool {
        guard scalars[index] == "." , index > 0, index + 1 < scalars.count else { return false }
        let digits = CharacterSet.decimalDigits
        return digits.contains(scalars[index - 1]) && digits.contains(scalars[index + 1])
    }

    /// 把题面里混进来的那一串选项剥掉。
    ///
    /// 模型抄原题时经常**把选项同时抄进题面和选项列表**，界面上就重复两遍：
    /// 上面一大段 `(A)… (B)… (C)… (D)…`，下面还有四个按钮，一模一样。
    ///
    /// 剥的条件卡得死：**得有选项列表**（说明选项已经单独存着了），
    /// 而且题面里至少出现**两个**连着的选项标号。只有一个的多半是题面本身在引用某个选项
    /// （「下列中 (A) 的说法……」），那种不许动。
    static func withoutOptionList(_ prompt: String, options: [String]) -> String {
        guard options.count >= 2 else { return prompt }
        let lines = prompt.components(separatedBy: "\n")
        guard lines.count >= 2 else { return prompt }

        // 从哪一行开始是选项：那一行以 (A) / A. / A、 开头，且后面还跟着 B
        func marker(_ line: String, _ letter: Character) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            return ["(\(letter))", "（\(letter)）", "\(letter).", "\(letter)、", "\(letter)．"]
                .contains { t.hasPrefix($0) }
        }
        guard let start = lines.indices.first(where: { marker(lines[$0], "A") }),
              start > 0,
              lines[start...].contains(where: { marker($0, "B") })
        else { return prompt }

        let kept = lines[..<start].joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // 剥完啥也不剩就别剥 —— 宁可重复显示，也不能把题面弄没了。
        return kept.isEmpty ? prompt : kept
    }
}
