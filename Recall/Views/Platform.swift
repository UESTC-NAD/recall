import SwiftUI
#if canImport(PencilKit)
import PencilKit
#endif

/// 跨端要绕开的那几处。
///
/// 一套代码跑 Mac 和 iPhone，**差别集中在这个文件里**，
/// 免得每个视图里都散落着 `#if os(iOS)`。
extension View {

    /// 弹窗的尺寸。
    ///
    /// Mac 上弹窗要自己定大小（不定的话会缩成一团）；
    /// **手机上必须不定** —— 定了就超出屏幕，右边整块点不到。
    /// 这是小屏上最容易翻车的一处：在 Mac 上看着好好的，到手机上按钮直接消失。
    @ViewBuilder
    func windowSize(width: CGFloat, height: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width, height: height)
        #else
        frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }
}

extension View {
    /// 勾选框。Mac 上是个真正的方框，iPhone 上只有开关 ——
    /// `.checkbox` 在 iOS 上根本不存在，写死了会编不过。
    @ViewBuilder
    func checkboxStyle() -> some View {
        #if os(macOS)
        toggleStyle(.checkbox)
        #else
        toggleStyle(.switch)
        #endif
    }
}

/// 屏幕窄不窄。窄屏上并排放不下，得改成盖上来的一层。
///
/// 「问一下」在 Mac 上是并排的一栏（**并排才看得见题**），
/// 但 iPhone 上并排等于两边都只剩一条缝 —— 那种情况下盖上来反而对。
struct NarrowScreen: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var narrowScreen: Bool {
        get { self[NarrowScreen.self] }
        set { self[NarrowScreen.self] = newValue }
    }
}

/// 计算题的手写草稿。
///
/// **草稿不判分**，只是存下来，回看错题时知道当时是怎么算的。
/// 所以这一块怎么做都不影响判定，iPad 上能用笔画就画，Mac 上老老实实打字。
struct ScratchPad: View {
    @Binding var text: String
    var placeholder: String

    var body: some View {
        #if canImport(PencilKit) && !os(macOS)
        // iPad 上算题就该拿笔写。**但手写的那块不存** ——
        // 存要么转写（会认错，而草稿的用处正是「认出自己当时的思路」），
        // 要么把图塞进作答流水（几 KB 一条，流水是只追加的，很快就撑爆）。
        // 所以两块都给，并且**当面说清楚存的是哪一份**，不搞悄悄丢东西那套。
        VStack(alignment: .leading, spacing: 6) {
            InkPad()
                .frame(minHeight: 220)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmSurface))
            Text("上面这块是给你算的，**不会存下来**。要留着回看的写在下面。")
                .font(.caption2).foregroundStyle(Palette.calmDim)
                .fixedSize(horizontal: false, vertical: true)
            typed
        }
        #else
        typed
        #endif
    }

    private var typed: some View {
        TextEditor(text: $text)
            .font(.system(size: 14, design: .monospaced))
            .scrollContentBackground(.hidden)
            .padding(10)
            .frame(minHeight: 100)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmSurface.opacity(0.6)))
            .foregroundStyle(Palette.calmText)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.calmDim)
                        .padding(.horizontal, 15).padding(.vertical, 18)
                        .allowsHitTesting(false)
                }
            }
    }
}

#if canImport(PencilKit) && !os(macOS)
/// 一块能用 Apple Pencil 画的画布。
struct InkPad: UIViewRepresentable {
    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        // 手指也能画：不是每个人都有笔，而草稿本来就不要求好看。
        canvas.drawingPolicy = .anyInput
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.tool = PKInkingTool(.pen, color: .white, width: 3)
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {}
}
#endif

/// 剪贴板里的图。Mac 和 iPhone 的剪贴板是两套东西。
enum Clipboard {
    static func imageData() -> Data? {
        #if os(macOS)
        let board = NSPasteboard.general
        // 截图在剪贴板里是 PNG 或 TIFF；从访达拷的文件是文件地址，要去读那个文件。
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff) { return data }
        if let url = (board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first { return try? Data(contentsOf: url) }
        return nil
        #else
        return UIPasteboard.general.image?.pngData()
        #endif
    }
}
