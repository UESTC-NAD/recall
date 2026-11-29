import Foundation
import Observation

/// 模型服务说的是哪套「话」。
///
/// 两家格式吃遍全场：Anthropic 的 `/v1/messages` 和 OpenAI 的 `/chat/completions`。
/// DeepSeek 两套都提供 —— 这里默认走它的 Anthropic 端点。
enum ProviderKind: String, Codable, CaseIterable, Identifiable {
    case anthropic
    case openai

    var id: String { rawValue }

    var label: String {
        switch self {
        case .anthropic: return "Anthropic 格式"
        case .openai: return "OpenAI 格式"
        }
    }

    /// 地址后面自动补的那一截。
    var pathSuffix: String {
        switch self {
        case .anthropic: return "/v1/messages"
        case .openai: return "/chat/completions"
        }
    }
}

/// DeepSeek 认的思考档位。`rawValue` 就是发出去的那个词（`off` 除外，它发 `disabled`）。
enum ThinkingEffort: String, Codable, CaseIterable, Identifiable {
    case off, low, high, max

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "不想"
        case .low: return "低"
        case .high: return "高"
        case .max: return "最高"
        }
    }
}

/// 一个模型服务：地址 + 模型名 + 说哪套话。**钥匙不在这儿**，在钥匙串里。
struct AIProvider: Codable, Hashable {
    var kind: ProviderKind = .anthropic
    var baseURL: String = "https://api.deepseek.com/anthropic"
    var model: String = "deepseek-chat"
    /// 看图用的模型名。**空着 = 跟上面同一个** —— 很多家的主力模型本身就能看图。
    /// 只有当你那家把「能看图的」单独做成一个模型名时才需要填。
    var visionModel: String = ""

    /// 留给**回答**的字数上限。**思考的字不算在这里面。**
    ///
    /// Anthropic 那套的 `max_tokens` 其实是把思考和回答一起算的，
    /// 可让人自己去做这道加法早晚要算错 —— 算小了接口当场打回来（思考预算
    /// 必须严格小于 `max_tokens`），算大了话说一半被截。
    /// 所以这儿存的是「回答要多少」，加法由 `AIClient.requestBody` 做。
    var maxTokens: Int = 4096

    /// 留给**思考**的字数。**0 = 不开思考**，也就是这个 App 一直以来的行为。
    ///
    /// 同一个数发出去的形状按格式分叉（见 `AIClient.thinkingFields`）：
    /// Anthropic 自家认 `budget_tokens`；通义、智谱认 `thinking_budget`；
    /// **DeepSeek 只认开关，这个数它直接忽略** —— 照样思考，只是不受这个数管。
    /// 界面上那一格底下原样写着这件事：藏起来比说出来糟。
    var thinkingBudget: Int = 0

    /// DeepSeek 那边「想多少」。**nil = 没选过**，按老的思考上限推（0 = 不想，别的 = 低）。
    ///
    /// DeepSeek 不认字数，认的是档位（官方文档「思考模式」那页，2026-10-17 读的）：
    /// 开关是 `thinking.type`，强度 Anthropic 格式是 `output_config.effort`、
    /// OpenAI 格式是 `reasoning_effort`，取值 low / high / max，**不说就是 high**。
    /// 原来设置里那格「思考上限 2000」发过去被忽略，它每趟都按「高」在想。
    var effort: ThinkingEffort?

    /// 地址里带 deepseek 的就是 DeepSeek —— 两种格式的端点都是这个域名。
    var isDeepSeek: Bool { baseURL.lowercased().contains("deepseek") }

    var deepSeekEffort: ThinkingEffort { effort ?? (thinkingBudget > 0 ? .low : .off) }

    /// 这一趟要不要让它想。
    var thinks: Bool { isDeepSeek ? deepSeekEffort != .off : thinkingBudget > 0 }

    /// 发出去的 `max_tokens` 里给思考留多少。DeepSeek 的思考跟正文共用一个上限
    /// （「一趟发一张图」那次撞出来的），档位越高留得越多，不然正文被挤没。
    var thinkingReserve: Int {
        guard isDeepSeek else { return max(0, thinkingBudget) }
        switch deepSeekEffort {
        case .off: return 0
        case .low: return 8000
        case .high: return 32000
        case .max: return 64000
        }
    }

    /// 要发图的时候用这个。
    var forVision: AIProvider {
        guard !visionModel.trimmed.isEmpty else { return self }
        var copy = self
        copy.model = visionModel
        return copy
    }

    /// 钥匙串里的账号名。换服务商不用换账号 —— 一次只用一家。
    static let keyAccount = "ai-api-key"

    /// 注意：这一句**每次重画界面都会执行**（「问一下」按钮要靠它决定出不出现）。
    /// 所以 `hasKey` 必须是「只问在不在、不取内容」的那种查询，否则钥匙串会弹框。
    var hasKey: Bool { APIKeyStore.hasKey(for: AIProvider.keyAccount) }
    var isUsable: Bool { endpointURL != nil && !model.trimmed.isEmpty && hasKey }

    /// 把人填的地址补成完整的接口地址。
    ///
    /// 容忍三种常见写法：结尾带不带斜杠、已经把路径写全了、
    /// 以及只写到 `/v1`（别补成 `/v1/v1/messages`）。
    var endpointURL: URL? {
        var text = baseURL.trimmed
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, let parsed = URL(string: text), parsed.scheme != nil else { return nil }

        let suffix = kind.pathSuffix
        if text.hasSuffix(suffix) { return URL(string: text) }
        switch kind {
        case .anthropic:
            if text.hasSuffix("/v1") { text.removeLast(3) }
        case .openai:
            if parsed.path.isEmpty || parsed.path == "/" { text += "/v1" }
        }
        return URL(string: text + suffix)
    }

    /// 填地址时点一下就好的常见服务。模型名只是个起点，以各家文档为准。
    struct Preset: Identifiable {
        var id: String { name }
        var name: String
        var kind: ProviderKind
        var baseURL: String
        var model: String
        /// 这家把「能看图的」单独做成一个模型名时填这儿。空着 = 主力模型自己就能看图。
        var visionModel: String = ""
    }

    static let presets: [Preset] = [
        // DeepSeek 把看图的能力单独放在 flash 上：v4-pro 更会做题但看不了图。
        // 这正是「看图的模型」要单独一栏的原因。
        Preset(name: "DeepSeek", kind: .anthropic, baseURL: "https://api.deepseek.com/anthropic",
               model: "deepseek-v4-pro", visionModel: "deepseek-flash"),
        Preset(name: "Anthropic", kind: .anthropic, baseURL: "https://api.anthropic.com", model: "claude-sonnet-5"),
        Preset(name: "通义千问", kind: .openai, baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-plus"),
        Preset(name: "智谱 GLM", kind: .openai, baseURL: "https://open.bigmodel.cn/api/paas/v4", model: "glm-4-plus"),
        Preset(name: "Kimi", kind: .openai, baseURL: "https://api.moonshot.cn/v1", model: "moonshot-v1-32k"),
    ]
}

// MARK: - 读老的 ai.json

/// 缺了、或者认不出来，就用缺省值 —— 别让整份设置跟着陪葬。
private func lenient<T: Decodable>(_ c: KeyedDecodingContainer<AIProvider.CodingKeys>,
                                   _ key: AIProvider.CodingKeys, _ fallback: T) -> T {
    ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
}

/// 手写的宽容解码器。**跟 `Atom` 那个是同一条铁律，原因也一样：这个结构会长字段。**
///
/// 白送的解码器缺一个键就整份抛错，而 `AIStore.init` 那句 `?? AIProvider()`
/// 会把抛错吞掉、**悄悄退回出厂设置** —— 表现是「升了一版，我的地址和模型名
/// 自己变回 DeepSeek 默认那份了」，还一声不吭。加 `maxTokens` 和 `thinkingBudget`
/// 这两个字段本来就会触发它，所以这条得先补上。
///
/// 写在 **extension 里**：只要在类型体内自己写了 init，Swift 就不再白送
/// 那个「按字段逐个填」的构造器，下面 `init()` 和各处 `AIProvider(...)` 会当场编不过。
extension AIProvider {
    init(from decoder: Decoder) throws {
        self.init()
        guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { return }
        kind = lenient(c, .kind, kind)
        baseURL = lenient(c, .baseURL, baseURL)
        model = lenient(c, .model, model)
        visionModel = lenient(c, .visionModel, visionModel)
        maxTokens = lenient(c, .maxTokens, maxTokens)
        thinkingBudget = lenient(c, .thinkingBudget, thinkingBudget)
        effort = lenient(c, .effort, effort)
    }

    /// 白送的那个是 `private`，上面那个 `lenient` 是文件里的自由函数，够不着它。
    /// 写出来还有个好处：`ai.json` 里的键名从此是白纸黑字，不靠猜。
    enum CodingKeys: String, CodingKey {
        case kind, baseURL, model, visionModel, maxTokens, thinkingBudget, effort
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// 模型这一摊的设置。存成 `ai.json`，**这个文件里没有秘密**。
@MainActor
@Observable
final class AIStore {
    var provider: AIProvider {
        didSet { save() }
    }

    /// **你改过的那几格提示词。** 没有这个键 = 没改过，用 `PromptSlot.fallback`。
    ///
    /// 存「改过的」而不是「全部」是有讲究的：以后我改进了默认提示词，
    /// 你没动过的那几格自动跟着升级；动过的那几格我一个字都不碰。
    /// 要是把默认的也一并存下来，你就永远停在下载那天的版本上了。
    private var overrides: [PromptSlot: String] = [:]

    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? Library.defaultDirectory
        let url = (directory ?? Library.defaultDirectory).appendingPathComponent("ai.json")
        provider = CloudFile.read(url)
            .flatMap { try? JSONDecoder().decode(AIProvider.self, from: $0) } ?? AIProvider()
        for slot in PromptSlot.allCases {
            if let saved = UserDefaults.standard.string(forKey: AIStore.key(slot)), !saved.isEmpty {
                overrides[slot] = saved
            }
        }
        // 从「两套抽法各三格」的老版本搬过来：两格合成一格。
        // 只有额外要求那一格值得搬 —— 身份和正文的默认内容整个换掉了，
        // 搬过来的老话跟新格式对不上，反而会让整趟白跑。
        for legacy in ["prompt.knowledgeNote", "prompt.questionsNote", "aiExtractNote"] {
            guard let text = UserDefaults.standard.string(forKey: legacy), !text.isEmpty else { continue }
            if overrides[.extractNote] == nil { overrides[.extractNote] = text }
            UserDefaults.standard.removeObject(forKey: legacy)
            saveOverrides()
        }
        // 老的身份和正文不再适用，留着只会占地方。
        for stale in ["prompt.knowledgeSystem", "prompt.knowledgeBody",
                      "prompt.questionsSystem", "prompt.questionsBody"] {
            UserDefaults.standard.removeObject(forKey: stale)
        }
        if let legacy = UserDefaults.standard.string(forKey: "aiTutorPrompt"), !legacy.isEmpty {
            if overrides[.tutor] == nil { overrides[.tutor] = legacy }
            UserDefaults.standard.removeObject(forKey: "aiTutorPrompt")
            saveOverrides()
        }
    }

    // MARK: - 提示词

    private static func key(_ slot: PromptSlot) -> String { "prompt.\(slot.rawValue)" }

    /// 这一格**现在实际用的**那段字。界面上摆的就是它 —— 不是空框。
    func prompt(_ slot: PromptSlot) -> String { overrides[slot] ?? slot.fallback }

    /// 「问一下」真正发出去的那段：口气 + 怎么画图。分两格存，是为了改口气的时候碰不坏画图的写法 ——
    /// 后者是软件要照着解析的格式，跟抽资料那段 JSON 格式同一个性质。
    var tutorPrompt: String {
        [prompt(.tutor), prompt(.tutorFigures)].filter { !$0.trimmed.isEmpty }.joined(separator: "\n\n")
    }

    /// 这一格是你改过的，还是代码里那份默认的。
    func isCustom(_ slot: PromptSlot) -> Bool { overrides[slot] != nil }

    /// 改成跟默认一模一样时**自动算作没改过** —— 免得你手动抄回默认之后，
    /// 以后我改进默认提示词你却收不到。
    func set(_ text: String, for slot: PromptSlot) {
        overrides[slot] = (text == slot.fallback) ? nil : text
        saveOverrides()
    }

    func reset(_ slot: PromptSlot) {
        overrides[slot] = nil
        saveOverrides()
    }

    private func saveOverrides() {
        for slot in PromptSlot.allCases {
            let key = AIStore.key(slot)
            if let text = overrides[slot] {
                UserDefaults.standard.set(text, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    /// 抽取要用的三段话。**只有一套** —— 题和讲解由模型自己分，
    /// 不再让人先替它判断这份资料属于哪一套。
    func prompts() -> AIExtractor.Prompts {
        .init(system: prompt(.extractSystem), body: prompt(.extractBody), note: prompt(.extractNote),
              marks: prompt(.extractMarks), review: prompt(.extractReview),
              supplement: prompt(.extractSupplement))
    }

    var fileURL: URL { directory.appendingPathComponent("ai.json") }

    private func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(provider) else { return }
        try? CloudFile.write(data, to: fileURL)
    }
}
