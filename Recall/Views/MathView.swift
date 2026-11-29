import SwiftUI
import WebKit

/// 真排版的公式。**里面是一个跑 MathJax 的浏览器。**
///
/// 这跟 `MathText`（换成 Unicode 字符）是两条路，各有各的地盘：
///
/// - 换字那条：快、能选中、不占内存，但**排不出来**上下叠的分式、
///   盖住整个式子的根号、`lim` 底下的下标。网络安全那种课够用。
/// - 这条：真排版，代价是慢、每块要一个浏览器实例、字选不中。**数学课非它不可。**
///
/// 所以不是二选一，是**按内容挑**：`MathText.needsRealLayout` 说了算，
/// 一段纯中文的题面永远不会开浏览器。
struct MathView: View {
    let text: String
    var size: CGFloat = 16
    /// CSS 颜色。`Palette` 里那几个十六进制常量。
    var color: String = Palette.textHex
    /// `text` 已经是拼好的 HTML（聊天框那条路），别再转义一遍。
    var isHTML: Bool = false

    @State private var height: CGFloat = 24

    var body: some View {
        MathWeb(text: text, size: size, color: color, isHTML: isHTML, height: $height)
            .frame(height: height)
            // 高度是量出来之后才知道的，跳一下不如淡一下
            .animation(.easeOut(duration: 0.15), value: height)
    }
}

#if os(macOS)
private typealias PlatformRepresentable = NSViewRepresentable
#else
private typealias PlatformRepresentable = UIViewRepresentable
#endif

#if os(macOS)
/// 上下滚的滚轮**让给外面那层**。
///
/// 这一块的高度是按内容撑开的，自己从来不需要上下滚。可 WKWebView 默认把滚轮
/// 全吃掉 —— 于是鼠标停在模型那段回复上面时，整个聊天框就滚不动了，
/// 而模型的回复恰好占满一整栏，等于长回复根本看不到后半截。iPhone 那边
/// 关掉 `scrollView.isScrollEnabled` 就解决了，Mac 上没有这个开关，只能自己让。
///
/// 左右方向留给自己：行内公式太长时那一条还得能横着拨。
/// 方向在**手势开始那一下**定死，中途不改 —— 触控板划一下的过程中
/// 横竖分量会来回变，每个事件各判各的会一卡一卡。
private final class PassThroughWeb: WKWebView {
    private var handOff = true

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began || (event.phase == [] && event.momentumPhase == []) {
            handOff = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
        }
        if handOff {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}
#endif

private struct MathWeb: PlatformRepresentable {
    let text: String
    let size: CGFloat
    let color: String
    let isHTML: Bool
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { make(context) }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context) }
    #else
    func makeUIView(context: Context) -> WKWebView { make(context) }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, context) }
    #endif

    private func make(_ context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "size")
        #if os(macOS)
        let web = PassThroughWeb(frame: .zero, configuration: config)
        #else
        let web = WKWebView(frame: .zero, configuration: config)
        #endif
        web.navigationDelegate = context.coordinator
        // 背景透明：这一块嵌在题目卡片里，不该是块白板。
        #if os(macOS)
        web.setValue(false, forKey: "drawsBackground")
        #else
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        // 高度是按内容撑开的，里面再滚一层只会打架
        web.scrollView.isScrollEnabled = false
        #endif

        guard let page = Bundle.main.url(forResource: "math", withExtension: "html") else {
            return web
        }
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        return web
    }

    private func update(_ view: WKWebView, _ context: Context) {
        context.coordinator.parent = self
        context.coordinator.draw(view)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: MathWeb
        private var ready = false
        private var pending: String?

        init(_ parent: MathWeb) { self.parent = parent }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            draw(web)
        }

        /// 页面还没加载完就先攒着 —— 视图会在网页就绪之前先 update 好几次。
        func draw(_ web: WKWebView) {
            guard ready else { pending = parent.text; return }
            let payload = [parent.text, "\(Int(parent.size))", parent.color]
            guard let json = try? JSONSerialization.data(withJSONObject: payload),
                  let args = String(data: json, encoding: .utf8) else { return }
            pending = nil
            web.evaluateJavaScript("\(parent.isHTML ? "renderHTML" : "render").apply(null, \(args))")
        }

        func userContentController(_ controller: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            guard let value = message.body as? NSNumber else { return }
            let measured = max(CGFloat(value.doubleValue), 18)
            if abs(measured - parent.height) > 0.5 { parent.height = measured }
        }
    }
}
