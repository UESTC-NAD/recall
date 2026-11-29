import Foundation

/// 跟模型说话的那一层。**只管发和收，不懂题库。**
///
/// 不做流式：抽知识点是一次性的活，等几秒就等几秒，
/// 换来的是这一整个文件只有一条路径，出了问题好查。
/// 真等到一次抽一整章要等一分钟的时候，再回来加进度条。
enum AIClient {

    /// 报错一律翻成人话 —— 「401」对着屏幕的人毫无意义。
    enum Failure: LocalizedError {
        case noKey
        case badURL(String)
        /// `images` 记着这一次是不是带了图 —— 同一个状态码，带图和不带图
        /// 该说的话完全不一样（多半就是「这个模型不认图」）。
        case http(Int, String, images: Bool)
        case empty
        case notJSON(String)

        var errorDescription: String? {
            switch self {
            case .noKey:
                return "还没填 API key。设置里填一把再来。"
            case .badURL(let text):
                return "这个地址不像个网址：\(text)"
            case .http(let code, let message, let images):
                switch code {
                case 400 where images, 404 where images, 415, 422:
                    return """
                    这个模型多半**不认图片**（\(code)）。
                    看图得用能看图的模型：设置 →「看图的模型」那一栏填上。
                    （DeepSeek 不用管这一栏 —— 实测 deepseek-chat 就能看图。）
                    服务商原话：\(message)
                    """
                case 400:
                    return "请求里有服务商不认的东西（400）。多半是模型名写错了。\n\(message)"
                case 401, 403:
                    return "钥匙不对或者没权限（\(code)）。确认 key 复制全了，前后别带空格。\n\(message)"
                case 402:
                    return "账户余额不够了（402）。去服务商那边充一下。\n\(message)"
                case 404:
                    return "地址或者模型名不对（404）。确认地址填到域名为止、模型名跟文档一致。\n\(message)"
                case 429:
                    return "请求太密被限速了（429），等一会儿再试。\n\(message)"
                case 500...599:
                    return "服务商那边出错了（\(code)），不是你的问题，过会儿再试。\n\(message)"
                default:
                    return "请求失败（\(code)）。\n\(message)"
                }
            case .empty:
                // 实测撞过：一趟发两张对开跨页，模型光「思考」就用掉三万多字，
                // 正文一个字都没留下 —— 而思考和正文是共用同一个字数上限的。
                return """
                模型只顾着「想」，正文一个字都没说。
                多半是这一趟塞的东西太多：它的思考和回答共用同一个字数上限，想得太长就没额度写正文了。
                一次少发几页，或者到设置里把「回答上限」调高、「思考上限」调低。
                """
            case .notJSON(let hint):
                return "模型没有按要求吐出 JSON：\(hint)"
            }
        }
    }

    // MARK: - 发一句话

    /// 最小请求，用来验地址、钥匙、模型名对不对。
    ///
    /// - Parameter key: 还没存进钥匙串的那把新钥匙。传 nil 就用已经存好的。
    static func ping(_ provider: AIProvider, key explicit: String? = nil) async throws -> String {
        // **按设置里那份发**（包括思考那两个数）—— 写死一个小预算的话，
        // 「测一下」测的就不是你实际要发的那份，等于白测。
        try await complete(provider, system: nil, user: "只回复两个字：可以", key: explicit)
    }

    /// 问一句，等它说完。
    ///
    /// - Parameter images: 一起发过去的图。先压过再来（`ImageEncoder`）：
    ///   DeepSeek 一张图封顶约 1000 token（实测一页 1007），别家按面积算，压小了都便宜。空数组就是纯文字。
    /// 一句话的简写。
    static func complete(
        _ provider: AIProvider,
        system: String? = nil,
        user: String,
        images: [ImageEncoder.Encoded] = [],
        answerFloor: Int = 0,
        key explicit: String? = nil
    ) async throws -> String {
        try await complete(provider, system: system, turns: [Turn(role: .user, text: user)],
                           images: images, answerFloor: answerFloor, key: explicit)
    }

    /// 一来一回的一句。
    struct Turn: Hashable, Identifiable {
        enum Role: String { case user, assistant }
        var id = UUID()
        var role: Role
        var text: String
    }

    /// 带着上下文接着聊。**图只跟在最后一句用户的话上** —— 前面轮次里的图不重发，
    /// 那是最贵的东西，重发一遍纯属烧钱。
    static func complete(
        _ provider: AIProvider,
        system: String? = nil,
        turns: [Turn],
        images: [ImageEncoder.Encoded] = [],
        /// 这一趟**至少**要留多少字给回答。0 = 就按设置里那个数。
        answerFloor: Int = 0,
        key explicit: String? = nil
    ) async throws -> String {
        let candidate = explicit?.trimmed
        guard let key = (candidate?.isEmpty == false ? candidate : APIKeyStore.key(for: AIProvider.keyAccount)),
              !key.isEmpty
        else { throw Failure.noKey }
        guard let url = provider.endpointURL else { throw Failure.badURL(provider.baseURL) }

        let body = requestBody(provider, system: system, turns: turns,
                               images: images, answerFloor: answerFloor)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        switch provider.kind {
        case .anthropic:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai:
            request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 180
        config.timeoutIntervalForResource = 600
        let (data, response) = try await URLSession(configuration: config).data(for: request)

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let raw = String(data: data, encoding: .utf8) ?? ""
        guard status == 200 else {
            throw Failure.http(status, errorMessage(from: raw), images: !images.isEmpty)
        }

        let text = self.text(from: data, kind: provider.kind).trimmed
        guard !text.isEmpty else { throw Failure.empty }
        return text
    }


    // MARK: - 拼请求体

    /// 拼这一趟要发出去的那份 JSON。
    ///
    /// **单独抽出来是为了能测。** 里面那道「思考 + 回答」的加法一旦算错，
    /// 表现是接口当场把整趟打回来 —— 而那时候人正等着一趟花了钱的抽取。
    /// 这种错不该等到线上才发现。
    static func requestBody(
        _ provider: AIProvider,
        system: String? = nil,
        turns: [Turn],
        images: [ImageEncoder.Encoded] = [],
        answerFloor: Int = 0
    ) -> [String: Any] {
        // 设置里那个数是「留给**回答**的」。抽知识点那一趟**保底 8000**：
        // JSON 截一半，整趟的钱就白花了。这条比「听话」要紧，设置界面上原样写着。
        let answer = max(provider.maxTokens, answerFloor)
        // Anthropic 那套把思考的字**也算进** max_tokens，而且思考预算必须
        // **严格小于**它。两个数加起来发出去，这个不等式天然成立 ——
        // 不指望人自己去做这道加法，算错一次就是一个 400。
        let thinking = provider.thinkingReserve
        var body: [String: Any] = [
            "model": provider.model.trimmed,
            "max_tokens": answer + thinking,
            "stream": false,
        ]
        // 图在前、字在后：先让它看见东西，再听要求。
        // 两家的图片块长得不一样，这是唯一真正的差别。
        var messages: [[String: Any]] = []
        if provider.kind == .openai, let system {
            messages.append(["role": "system", "content": system])
        }
        for (index, turn) in turns.enumerated() {
            let isLastUser = index == turns.count - 1 && turn.role == .user
            guard isLastUser, !images.isEmpty else {
                messages.append(["role": turn.role.rawValue, "content": turn.text])
                continue
            }
            var blocks: [[String: Any]] = images.map { image in
                switch provider.kind {
                case .anthropic:
                    return ["type": "image",
                            "source": ["type": "base64", "media_type": image.mediaType, "data": image.base64]]
                case .openai:
                    return ["type": "image_url",
                            "image_url": ["url": "data:\(image.mediaType);base64,\(image.base64)"]]
                }
            }
            blocks.append(["type": "text", "text": turn.text])
            messages.append(["role": turn.role.rawValue, "content": blocks])
        }
        body["messages"] = messages
        switch provider.kind {
        case .anthropic:
            if let system { body["system"] = system }
        case .openai:
            // OpenAI 那套新模型改叫 max_completion_tokens 了，两个都塞着，多的那个会被忽略。
            body["max_completion_tokens"] = answer + thinking
        }
        for (key, value) in thinkingFields(provider) { body[key] = value }
        return body
    }

    /// 同一个「思考上限」，按格式换个形状发出去。**各家认的不是同一样东西：**
    ///
    /// - Anthropic 自家：`thinking.budget_tokens`，**认这个数**。
    /// - DeepSeek：不认这个数，认档位（见最后一段）。设置里它那一格是「想多少」不是字数。
    /// - 通义、智谱（OpenAI 格式）：`enable_thinking` + `thinking_budget`。
    ///
    /// 所以设置里那一格底下那行字不是客套话：**你那家认不认，按「测一下」才知道。**
    ///
    /// **填 0 要明说「关」，不能一个键都不发。** 原来是不发，以为不发 = 不想；
    /// 可 DeepSeek 的新模型（`deepseek-flash`、`deepseek-v4-pro`，也就是设置里那个预设）
    /// **默认就开着思考**（官方文档写的，2026-09-28 实测：不发时照样吐 thinking 块，
    /// 发了 `disabled` 才停）。老名字 `deepseek-chat` 默认不想，所以一直没露馅。
    /// `thinking.type = disabled` 是 Anthropic 格式本来就有的写法，自家和 DeepSeek 都认；
    /// OpenAI 格式那边各家没有统一写法，只对 DeepSeek 发 —— 发给不认的家可能直接 400。
    ///
    /// **DeepSeek 单走一条**（2026-10-17 照官方文档改）：它不认字数，认档位 ——
    /// Anthropic 格式发 `output_config.effort`，OpenAI 格式发 `reasoning_effort`，
    /// 开关两种格式都是 `thinking.type`。不发档位它就按 high 想。
    private static func thinkingFields(_ provider: AIProvider) -> [String: Any] {
        if provider.isDeepSeek {
            let effort = provider.deepSeekEffort
            guard effort != .off else { return ["thinking": ["type": "disabled"]] }
            switch provider.kind {
            case .anthropic:
                return ["thinking": ["type": "enabled"], "output_config": ["effort": effort.rawValue]]
            case .openai:
                return ["thinking": ["type": "enabled"], "reasoning_effort": effort.rawValue]
            }
        }
        guard provider.thinks else {
            switch provider.kind {
            case .anthropic:
                return ["thinking": ["type": "disabled"]]
            case .openai:
                return [:]
            }
        }
        switch provider.kind {
        case .anthropic:
            return ["thinking": ["type": "enabled", "budget_tokens": provider.thinkingBudget]]
        case .openai:
            return ["enable_thinking": true, "thinking_budget": provider.thinkingBudget]
        }
    }

    // MARK: - 拆回复

    private static func text(from data: Data, kind: ProviderKind) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "" }
        switch kind {
        case .anthropic:
            let blocks = root["content"] as? [[String: Any]] ?? []
            return blocks.compactMap { $0["text"] as? String }.joined()
        case .openai:
            let choices = root["choices"] as? [[String: Any]] ?? []
            let message = choices.first?["message"] as? [String: Any]
            return message?["content"] as? String ?? ""
        }
    }

    /// 从报错的 JSON 里把那句人能看的捞出来；捞不着就把原文截一段。
    private static func errorMessage(from raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return String(raw.prefix(300)) }
        if let error = root["error"] as? [String: Any], let message = error["message"] as? String {
            return message
        }
        if let message = root["message"] as? String { return message }
        return String(raw.prefix(300))
    }

    // MARK: - 把模型吐的东西里那段 JSON 抠出来

    /// 模型很爱在 JSON 前后加一句「好的，以下是……」，或者套一层 ```json 代码块。
    /// 与其在提示词里反复叮嘱，不如收到之后自己抠 —— 提示词管不住，代码管得住。
    static func extractJSON(_ text: String) throws -> Data {
        var body = text.trimmed
        if let fence = body.range(of: "```") {
            body = String(body[fence.upperBound...])
            if body.lowercased().hasPrefix("json") { body = String(body.dropFirst(4)) }
            if let end = body.range(of: "```") { body = String(body[..<end.lowerBound]) }
            body = body.trimmed
        }
        guard let start = body.firstIndex(where: { $0 == "{" || $0 == "[" }),
              let end = body.lastIndex(where: { $0 == "}" || $0 == "]" }),
              start < end
        else { throw Failure.notJSON(String(text.prefix(200))) }
        return Data(body[start...end].utf8)
    }

    /// 读得出来吗。`extractJSON` 只负责把那一段抠出来，抠出来的东西合不合法是另一回事。
    static func isWellFormed(_ data: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    /// **写到一半被截断的回复，把已经写完的那几条救回来。**
    ///
    /// 这是「坏的那条跳过，别整批全丢」那条铁律的最外面一层。一趟抽取是花了钱的，
    /// 而截断偏偏是最容易撞上的一种坏：模型的「思考」跟正文共用同一个字数上限
    /// （DeepSeek 那边尤其能想，实测一页能想三万字），正文写着写着就没额度了。
    ///
    /// 救法是切一刀：从头扫一遍，记住**最后一个「括号收完了、但外面还包着东西」**
    /// 的位置 —— 那儿正好是某一条写完的地方。在那儿切断，把还没闭合的括号补上，
    /// 得到的就是一份完整的 JSON，里面是前面那些**完整**的条目。
    ///
    /// 救不回来（一条都没写完）就返回 nil，由调用方报出来 —— **不许悄悄当成空**。
    static func salvage(_ data: Data) -> Data? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        var stack: [Character] = []
        var safeStack: [Character] = []
        var cut: String.Index?
        var inString = false
        var escaped = false

        for index in text.indices {
            let c = text[index]
            if inString {
                // 反斜杠转义要认，否则 "他说：\"好\"" 里那个引号会把状态翻过来
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
                continue
            }
            switch c {
            case "\"": inString = true
            case "{", "[": stack.append(c)
            case "}", "]":
                guard !stack.isEmpty else { return nil }   // 括号本来就是乱的，救不了
                stack.removeLast()
                if !stack.isEmpty {
                    cut = index
                    safeStack = stack
                }
            default: break
            }
        }
        // 括号全配平了 = 根本没被截断，那它读不出来是别的毛病，不该由这儿兜
        guard !stack.isEmpty, let cut else { return nil }

        var repaired = String(text[...cut])
        for open in safeStack.reversed() { repaired.append(open == "{" ? "}" : "]") }
        let rescued = Data(repaired.utf8)
        return isWellFormed(rescued) ? rescued : nil
    }
}
