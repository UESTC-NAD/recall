import SwiftUI
import UniformTypeIdentifiers

/// 设置：每天的量 + 模型。
///
/// 只有这两摊。别的东西都不该跑到这里来 ——
/// 「这次刷哪几章」那种跟着题库走的开关，就长在题库列表上。
struct SettingsView: View {
    @Environment(Library.self) private var library
    @Environment(AIStore.self) private var ai
    @Environment(\.dismiss) private var dismiss

    @State private var keyInput = ""
    @State private var testing = false
    @State private var testResult: String?
    @State private var testFailed = false
    @State private var showingPrompts = false
    @State private var dataPath = DataLocation.current.path
    @State private var dataNote: String?
    @State private var dataFailed = false
    @State private var pickingFolder = false
    @AppStorage("wordAutoSpeak") private var wordAutoSpeak = true

    var body: some View {
        @Bindable var library = library
        @Bindable var ai = ai
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                dailySection($library)
                Divider().overlay(Palette.hairline)
                wordSection
                Divider().overlay(Palette.hairline)
                dataSection
                Divider().overlay(Palette.hairline)
                modelSection($ai)
                HStack {
                    Spacer()
                    // 这一屏全是输入框，回车不该把窗关掉。Esc 关。
                    Button("好") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
            .padding(22)
        }
        .windowSize(width: 520, height: 640)
        .background(Palette.inkSoft)
        .sheet(isPresented: $showingPrompts) { PromptsView() }
    }

    // MARK: - 数据放在哪

    /// 换台机器接着做：把数据目录指到 iCloud 云盘里。
    ///
    /// 不是真正的 iCloud 同步（那要付费开发者账号），是「两边读写云盘里同一个文件夹」+ 回前台时按条合并
    /// （`Library.syncFromDisk` / `Library.merge`）。代价要说在前头：同一条两边都改了只留一边的。
    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("数据放在哪").font(.title2.bold()).foregroundStyle(Palette.text)
            Text("Mac 把题库搬进 iCloud 云盘，手机选中云盘里那个「记得」文件夹，两边用的就是同一份。\n软件每次回到前台都先看另一边改过没有，按条并在一起：手机上答的进度、Mac 上收的新题都留着。\n**同一条两边都改了，后存的那边为准**；刚在一边改完，等云盘传过去（几秒到一两分钟）再开另一边。")
                .font(.caption).foregroundStyle(Palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
            Text(dataPath)
                .font(.caption2).foregroundStyle(Palette.textFaint)
                .lineLimit(1).truncationMode(.head)
            #if os(macOS)
            HStack(spacing: 8) {
                Button("搬到 iCloud 云盘") { relocate { try DataLocation.useCloud() } }
                    .disabled(DataLocation.isCloud || DataLocation.cloud == nil)
                Button("搬回这台机器") { relocate { try DataLocation.useLocal() } }
                    .disabled(!DataLocation.isCloud)
                Spacer()
            }
            #else
            // 手机上不「搬」：题库是 Mac 搬进云盘的，这边只是指过去。手机自己那份（第一次打开时的样例）留着不动。
            Text(DataLocation.isPicked ? "现在用的是你选的那个文件夹。" : "现在用的是手机自己的（第一次打开时那几条样例）。")
                .font(.caption).foregroundStyle(Palette.textDim)
            HStack(spacing: 8) {
                Button("选择题库文件夹") { pickingFolder = true }
                Button("改回手机自己的") {
                    DataLocation.forgetPick()
                    dataFailed = false
                    dataNote = "好了。从后台划掉 App 再打开才换回来。"
                }
                .disabled(!DataLocation.hasPick)
                Spacer()
            }
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                do {
                    try DataLocation.adopt(try result.get())
                    dataFailed = false
                    dataNote = "认下了。从后台划掉 App 再打开，就是 Mac 上那份题库了。"
                } catch {
                    dataFailed = true
                    dataNote = error.localizedDescription
                }
            }
            #endif
            if let dataNote {
                Text(dataNote)
                    .font(.caption)
                    .foregroundStyle(dataFailed ? Palette.bad : Palette.good)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 搬完要重开 —— 题库、待审、设置都是启动时读进内存的，
    /// 不重开的话界面上还是老那份，下一次保存就把新地方覆盖了。
    private func relocate(_ work: () throws -> Void) {
        do {
            try work()
            dataPath = DataLocation.current.path
            dataFailed = false
            dataNote = "搬好了（原来那份留着没删）。关掉 App 重开一下，不然界面上还是老那份。"
        } catch {
            dataFailed = true
            dataNote = error.localizedDescription
        }
    }

    // MARK: - 每天的量

    private func dailySection(_ library: Bindable<Library>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("每天的量").font(.title2.bold()).foregroundStyle(Palette.text)

            VStack(alignment: .leading, spacing: 7) {
                Text("新学").font(.headline).foregroundStyle(Palette.text)
                Text("每天最多学几个没见过的。新学是借债 —— 今天学一堆，后面几天全是复习量。")
                    .font(.caption).foregroundStyle(Palette.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                NumberField(value: library.dailyNewLimit, range: 0...200,
                            suffix: "个", quick: [5, 10, 20, 30])
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("复习").font(.headline).foregroundStyle(Palette.text)
                Text("每天最多复习几个。**填 0 就是不限** —— 到期多少做多少，这是艾宾浩斯本来的意思；\n设上限只是免得某天积压太多，被埋了就不想做了。")
                    .font(.caption).foregroundStyle(Palette.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                NumberField(value: library.dailyReviewLimit, range: 0...500,
                            suffix: "个", quick: [0, 30, 60, 100])
            }

            if library.wrappedValue.streakDays > 0 {
                Text("已经连续 \(library.wrappedValue.streakDays) 天把当天的量清完了")
                    .font(.footnote).foregroundStyle(Palette.gold)
            }
        }
    }

    // MARK: - 背单词

    private var wordSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("背单词").font(.title2.bold()).foregroundStyle(Palette.text)
            Toggle("出词就读一遍", isOn: $wordAutoSpeak)
                .toggleStyle(.switch)
                .foregroundStyle(Palette.text)
            Text("手机上**静音键开着也会出声**。在外面没戴耳机就关掉，想听的时候点词旁边的小喇叭。")
                .font(.caption).foregroundStyle(Palette.textDim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 模型

    private func modelSection(_ ai: Bindable<AIStore>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("模型").font(.title2.bold()).foregroundStyle(Palette.text)
            Text("用来把资料读成知识点。**钥匙存在系统钥匙串里**，不会写进任何文件。\n抽出来的东西一律先进「待审」，你点头才进题库。")
                .font(.caption).foregroundStyle(Palette.textDim)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                ForEach(AIProvider.presets) { preset in
                    Button(preset.name) {
                        ai.wrappedValue.provider.kind = preset.kind
                        ai.wrappedValue.provider.baseURL = preset.baseURL
                        ai.wrappedValue.provider.model = preset.model
                        ai.wrappedValue.provider.visionModel = preset.visionModel
                        testResult = nil
                    }
                    .buttonStyle(.plain)
                    .font(.caption2)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Palette.surface))
                    .foregroundStyle(Palette.violet)
                }
            }

            labeled("地址") {
                TextField("https://api.deepseek.com/anthropic", text: ai.provider.baseURL)
                    .textFieldStyle(.roundedBorder)
            }
            labeled("模型名") {
                TextField("deepseek-chat", text: ai.provider.model)
                    .textFieldStyle(.roundedBorder)
            }
            labeled("看图的模型（选填）") {
                VStack(alignment: .leading, spacing: 3) {
                    TextField("空着就用上面那个", text: ai.provider.visionModel)
                        .textFieldStyle(.roundedBorder)
                    Text("发照片的时候用它。**空着 = 用上面那个模型**。\nDeepSeek 这边填 `deepseek-chat` 就行（它在服务端会转给能看图的那个），实测一页扫描的教辅一字不差。\n换别家之前先按下面的「测一下」——**不是每家的主力模型都认图片**。")
                        .font(.caption2).foregroundStyle(Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            labeled("接口格式") {
                Picker("", selection: ai.provider.kind) {
                    ForEach(ProviderKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
            }

            labeled("回答上限") {
                VStack(alignment: .leading, spacing: 4) {
                    NumberField(value: ai.provider.maxTokens, range: 256...200_000,
                                suffix: "字", stride: 256, quick: [1024, 4096, 8000, 16000])
                    Text("留给**回答**的字数。**思考的字不算在里面** —— 两个数各管各的，该怎么加由程序来，你不用算。\n只有「抽知识点 / 抄原题」那一趟例外：**保底按 8000 发**，哪怕这儿填得更低。那一趟吐的是一整份 JSON，截一半整趟的钱就白花了。")
                        .font(.caption2).foregroundStyle(Palette.textFaint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if ai.provider.wrappedValue.isDeepSeek {
                // DeepSeek 不认字数、认档位（官方文档，2026-10-17）。给它填数等于没填。
                labeled("想多少") {
                    VStack(alignment: .leading, spacing: 4) {
                        Picker("", selection: Binding(
                            get: { ai.provider.wrappedValue.deepSeekEffort },
                            set: { ai.provider.wrappedValue.effort = $0 })) {
                            ForEach(ThinkingEffort.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented).labelsHidden()
                        Text("答之前让它先想一想。**想得越多答得越准，但越慢、越贵**。\n「问一下」用「低」就够了；抽题想更准可以试「高」。\nDeepSeek 不认字数，只认这几档 —— 不告诉它的话，它每次都按「高」想。改完按下面的「测一下」。")
                            .font(.caption2).foregroundStyle(Palette.textFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                labeled("思考上限") {
                    VStack(alignment: .leading, spacing: 4) {
                        NumberField(value: ai.provider.thinkingBudget, range: 0...128_000,
                                    suffix: "字", stride: 1000, quick: [0, 2000, 8000, 32000])
                        Text("留给**思考**的字数。**填 0 就是不让它想** —— 这是默认。\n想得多答得准，但**更慢也更贵**，刷题时问一句要多等一会儿。\n各家认法不一样：Anthropic 自家认这个数，通义、智谱也认。\n改完按下面的「测一下」：你那家收不收，当场就知道。")
                            .font(.caption2).foregroundStyle(Palette.textFaint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // key 这一栏：只进不出。存进去之后只显示头尾，界面上永远拿不回整串。
            labeled("API key") {
                VStack(alignment: .leading, spacing: 6) {
                    if let masked = APIKeyStore.masked(for: AIProvider.keyAccount) {
                        HStack(spacing: 8) {
                            Text("已存：\(masked)").font(.caption).foregroundStyle(Palette.good)
                            Button("删掉") {
                                APIKeyStore.set(nil, for: AIProvider.keyAccount)
                                keyInput = ""
                                testResult = nil
                            }
                            .buttonStyle(.plain).font(.caption2).foregroundStyle(Palette.bad)
                        }
                    }
                    HStack(spacing: 8) {
                        SecureField("粘贴 key", text: $keyInput)
                            .textFieldStyle(.roundedBorder)
                        Button("存起来") {
                            APIKeyStore.set(keyInput, for: AIProvider.keyAccount)
                            keyInput = ""
                            testResult = nil
                        }
                        .disabled(keyInput.trimmed.isEmpty)
                    }
                }
            }

            HStack(spacing: 10) {
                Button(testing ? "问着呢…" : "测一下") { test(ai.wrappedValue.provider) }
                    .disabled(testing)
                if let testResult {
                    Text(testResult)
                        .font(.caption)
                        .foregroundStyle(testFailed ? Palette.bad : Palette.good)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("提示词").font(.headline).foregroundStyle(Palette.text)
                Text("发给模型的每一段话都在里面，**默认那份也摆着**，可以直接改。\n每一格都有「恢复默认」，改砸了按一下就回来。")
                    .font(.caption).foregroundStyle(Palette.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                Button("打开提示词…") { showingPrompts = true }
            }
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Palette.textDim)
            content()
        }
    }

    private func test(_ provider: AIProvider) {
        testing = true
        testResult = nil
        // 还没按「存起来」的时候，拿框里那把去试 —— 省得为了测一下先存一把错的。
        let candidate = keyInput.trimmed.isEmpty ? nil : keyInput.trimmed
        Task {
            do {
                let reply = try await AIClient.ping(provider, key: candidate)
                testFailed = false
                testResult = "通了，它说：\(reply.prefix(20))"
            } catch {
                testFailed = true
                testResult = error.localizedDescription
            }
            testing = false
        }
    }
}
