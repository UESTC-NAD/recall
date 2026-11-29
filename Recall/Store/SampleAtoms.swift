import Foundation

/// 装好就能用的第一批知识点。
///
/// 内容全部对着作者手上的网络安全课本核过 ——
/// 拿真材料当样例，才看得出出题规则在真知识点上灵不灵；
/// 编几条「示例知识点甲乙丙」什么都验证不了。
enum SampleAtoms {

    /// 用 `static let` 而不是计算属性：计算属性每取一次就生成一批新的 UUID，
    /// 同一个知识点前后两次取出来会对不上号。
    static let all: [Atom] = [hashParams, birthday, keyCount, des, smAlgorithms, collision, avalanche, foundation]

    /// 内置这批全是网络安全的内容，归科目。
    private static let subject = "网络安全"
    private static let chapter3 = "第 3 章 · 消息认证"
    private static let chapter2 = "第 2 章 · 密码学基础"

    // MARK: 散列算法参数（必背数字）

    static let hashParams: Atom = {
        var atom = Atom(title: "MD5 与 SHA-1 的参数", kind: .fact)
        atom.subject = subject
        atom.chapter = chapter3
        atom.tags = ["散列函数", "必背数字"]
        atom.statement = "MD5 与 SHA-1 都建立在 MD4 之上：分组同为 512 位、填充方式相同、都是 4 轮；不同在输出长度（128 vs 160）、寄存器个数（4 vs 5 个 32 位字）、每轮步数（16 vs 20，共 64 vs 80 步）。"
        atom.points = [
            KeyPoint(text: "MD5 的摘要长度是 128 位", keyword: "128 位",
                     distractors: ["160 位", "256 位", "512 位"]),
            KeyPoint(text: "SHA-1 的摘要长度是 160 位", keyword: "160 位",
                     distractors: ["128 位", "256 位", "512 位"]),
            KeyPoint(text: "MD5 和 SHA-1 的分组长度都是 512 位", keyword: "512 位",
                     distractors: ["128 位", "256 位", "1024 位"]),
            KeyPoint(text: "SHA-1 每轮 20 步，四轮共 80 步", keyword: "80 步",
                     distractors: ["64 步", "48 步", "128 步"]),
        ]
        atom.source = AtomSource(label: "考场合订本 · 第 3 章 算法参数与安全现状")
        return atom
    }()

    // MARK: 生日攻击（概念 + 计算）

    static let birthday: Atom = {
        var atom = Atom(title: "生日攻击与散列长度", kind: .concept)
        atom.subject = subject
        atom.chapter = chapter3
        atom.tags = ["散列函数", "攻击"]
        atom.statement = "由生日悖论，找出一对碰撞只需要约 2^(n/2) 次尝试，散列的抗碰撞强度直接减半。这就是「建议散列码长度 ≥ 128、标准取 ≥ 160」的由来。"
        atom.points = [
            KeyPoint(text: "生日攻击找一对碰撞只要约 2^(n/2) 次，强度减半", keyword: "2^(n/2)",
                     distractors: ["2^n", "2^(n-1)", "n^2"]),
            KeyPoint(text: "128 位散列的实际抗碰撞强度只有 2^64", keyword: "2^64",
                     distractors: ["2^128", "2^32", "2^16"]),
        ]
        atom.numeric = [
            NumericSpec(prompt: "一个输出 128 位的散列函数，抵抗生日攻击的实际强度大约是 2 的多少次方？",
                        answer: NumericAnswer(value: 64, tolerance: .exact),
                        solution: "生日攻击的复杂度是 2^(n/2)。n = 128，所以 128 / 2 = 64，强度为 2^64 —— 而不是想当然的 2^128。"),
            NumericSpec(prompt: "要让抗生日攻击强度达到 2^80，散列输出至少要多少位？",
                        answer: NumericAnswer(value: 160, unit: "位", tolerance: .exact),
                        solution: "2^(n/2) = 2^80 → n = 160。这正是标准把散列长度定在 ≥ 160 位的原因。"),
        ]
        atom.source = AtomSource(label: "考场合订本 · 第 3 章 抗碰撞")
        return atom
    }()

    // MARK: 对称密钥数量（公式）

    static let keyCount: Atom = {
        var atom = Atom(title: "对称密码的密钥数量", kind: .formula)
        atom.subject = subject
        atom.chapter = chapter2
        atom.tags = ["对称密码", "密钥管理"]
        atom.statement = "N 个用户两两之间都要能保密通信时，对称密码需要 N(N−1)/2 把密钥 —— 密钥数量随用户数平方增长，这是对称体制的第二个致命缺点（第一个是分发）。"
        atom.formula = FormulaSpec(
            latex: "N(N-1)/2",
            reading: "N 个用户两两通信所需的对称密钥数",
            symbols: [
                FormulaSpec.Symbol(symbol: "N", meaning: "用户数", unit: "个"),
            ],
            variants: ["C(N,2)"]
        )
        atom.points = [
            KeyPoint(text: "N 个用户两两通信，对称密码需要 N(N−1)/2 把密钥", keyword: "N(N−1)/2",
                     distractors: ["N(N+1)/2", "N²", "2N"]),
            KeyPoint(text: "公钥体制把密钥数量降到 2N", keyword: "2N",
                     distractors: ["N", "N²", "N(N−1)/2"]),
        ]
        atom.numeric = [
            NumericSpec(prompt: "100 个用户两两之间都要能保密通信，用对称密码一共需要多少把密钥？",
                        answer: NumericAnswer(value: 4950, unit: "把", tolerance: .exact),
                        solution: "N(N−1)/2 = 100 × 99 / 2 = 4950。同样 100 个用户，公钥体制只要 2N = 200 把。"),
        ]
        atom.source = AtomSource(label: "考场合订本 · 第 2 章 对称密码的缺点")
        return atom
    }()

    // MARK: DES

    static let des: Atom = {
        var atom = Atom(title: "DES 的关键参数", kind: .fact)
        atom.subject = subject
        atom.chapter = chapter2
        atom.tags = ["对称密码", "必背数字"]
        atom.statement = "DES 把明文按 64 位固定长度分组，有效密钥只有 56 位、密钥空间 2^56 —— 它输在密钥长度而不是算法设计。1985 年的 3DES 把有效密钥提到 168 位，代价是慢 3 倍。"
        atom.points = [
            KeyPoint(text: "DES 的分组长度是 64 位", keyword: "64 位",
                     distractors: ["56 位", "128 位", "168 位"]),
            KeyPoint(text: "DES 的有效密钥长度只有 56 位", keyword: "56 位",
                     distractors: ["64 位", "128 位", "168 位"]),
            KeyPoint(text: "3DES 的有效密钥长度是 168 位，但速度慢 3 倍", keyword: "168 位",
                     distractors: ["112 位", "128 位", "256 位"]),
            KeyPoint(text: "DES 属于分组密码", keyword: "分组密码",
                     distractors: ["序列密码", "公开密码", "散列函数"]),
        ]
        atom.numeric = [
            NumericSpec(prompt: "DES 的密钥空间是 2 的多少次方？",
                        answer: NumericAnswer(value: 56, tolerance: .exact),
                        solution: "DES 密钥名义 64 位，其中 8 位是奇偶校验位，有效密钥 56 位，所以密钥空间是 2^56。"),
        ]
        atom.source = AtomSource(label: "考场合订本 · 第 2 章 对称密码")
        return atom
    }()

    // MARK: 国密算法

    static let smAlgorithms: Atom = {
        var atom = Atom(title: "国密算法的关键参数", kind: .fact)
        atom.subject = subject
        atom.chapter = chapter2
        atom.tags = ["国密", "必背数字"]
        atom.statement = "SM2 基于 ECC（256 位）对标 RSA；SM3 是杂凑算法，分组 512 比特、摘要 256 比特，对标 SHA-256；SM4 是对称分组密码，密钥与分组均 128 位、32 轮；SM9 是标识密码，不需要申请数字证书。"
        atom.points = [
            KeyPoint(text: "SM3 的摘要长度是 256 比特", keyword: "256 比特",
                     distractors: ["128 比特", "160 比特", "512 比特"]),
            KeyPoint(text: "SM4 的密钥与分组长度均为 128 位", keyword: "128 位",
                     distractors: ["64 位", "256 位", "512 位"]),
            KeyPoint(text: "SM4 一共 32 轮", keyword: "32 轮",
                     distractors: ["16 轮", "10 轮", "64 轮"]),
            KeyPoint(text: "SM2 基于 ECC，对标的是 RSA", keyword: "ECC",
                     distractors: ["大整数分解", "离散对数", "格密码"]),
            KeyPoint(text: "SM9 是标识密码，不需要申请数字证书", keyword: "不需要申请数字证书",
                     distractors: ["必须申请数字证书", "只能用于签名", "不支持密钥交换"]),
        ]
        atom.source = AtomSource(label: "考场合订本 · 第 2 章 国密算法一览")
        return atom
    }()

    // MARK: 抗碰撞的概念陷阱

    static let collision: Atom = {
        var atom = Atom(title: "抗碰撞不等于不存在碰撞", kind: .concept)
        atom.subject = subject
        atom.chapter = chapter3
        atom.tags = ["散列函数", "易错点"]
        atom.statement = "输入空间是无限的、输出只有 2^n 个值，由鸽笼原理碰撞必然存在。所谓「抗碰撞」指的是找到一对碰撞在计算上不可行，而不是碰撞不存在 —— 这是概念题最爱设的陷阱。"
        atom.points = [
            KeyPoint(text: "碰撞必然存在，依据是鸽笼原理", keyword: "鸽笼原理",
                     distractors: ["雪崩效应", "生日悖论", "单向性"]),
            KeyPoint(text: "抗碰撞的真正含义是找到碰撞在计算上不可行", keyword: "计算上不可行",
                     distractors: ["碰撞不存在", "碰撞可以被检测", "碰撞可以被修复"]),
        ]
        atom.source = AtomSource(label: "考场合订本 · 第 3 章 3.1 散列函数")
        return atom
    }()

    // MARK: 雪崩效应

    static let avalanche: Atom = {
        var atom = Atom(title: "雪崩效应", kind: .concept)
        atom.subject = subject
        atom.chapter = chapter3
        atom.tags = ["散列函数"]
        atom.statement = "输入改动 1 个比特，输出约有一半比特发生变化。它保证攻击者无法从散列值的相似程度反推原文的相似程度。"
        atom.points = [
            KeyPoint(text: "输入改 1 个比特，输出约有一半比特发生变化", keyword: "一半",
                     distractors: ["全部", "四分之一", "1 个"]),
            KeyPoint(text: "雪崩效应的意义是攻击者无法从散列值的相似度推断原文的相似度", keyword: "无法从散列值的相似度推断原文的相似度",
                     distractors: ["可以快速比对两份文件", "让散列值分布均匀", "让计算速度更快"]),
        ]
        atom.source = AtomSource(label: "考场合订本 · 第 3 章 3.1 散列函数")
        return atom
    }()

    // MARK: 全书地基的因果链

    static let foundation: Atom = {
        var atom = Atom(title: "第 2–4 章的因果链", kind: .procedure)
        atom.subject = subject
        atom.chapter = "全书脉络"
        atom.tags = ["脉络"]
        atom.statement = "第 2 章密码学造锁（对称锁快但钥匙送不出去 → 公钥解决了分发）→ 第 3 章认证造封条和签名（锁只管看不懂，管不了真不真）→ 第 4 章 PKI 造身份证系统（签名要用公钥验，可那把公钥凭什么是他的）。后面十章都在用这三样零件。"
        atom.points = [
            KeyPoint(text: "对称密码最难的是密钥分发，公钥体制解决的正是分发", keyword: "分发",
                     distractors: ["速度", "密钥长度", "算法公开"]),
            KeyPoint(text: "加密只管「看不懂」，管不了「真不真」，所以才需要认证", keyword: "真不真",
                     distractors: ["快不快", "长不长", "公不公开"]),
            KeyPoint(text: "验签要用对方的公钥，而公钥的归属要靠 PKI 的证书来担保", keyword: "PKI",
                     distractors: ["MAC", "DES", "散列函数"]),
        ]
        atom.source = AtomSource(label: "考场合订本 · 封面 三段因果链")
        return atom
    }()
}
