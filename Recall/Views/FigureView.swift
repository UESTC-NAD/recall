import SwiftUI
import ImageIO

/// 原题配的图，摆在题面上方（见 `Figures`）。练、回顾、待审三处共用这一份。
///
/// 点一下放大：书上的图常有很小的坐标和字母，缩在题面上方看不清，而那几个字母正是题要问的。
struct FigureView: View {
    let name: String
    var maxHeight: CGFloat = 300
    @State private var zoomed = false

    var body: some View {
        if let image = Self.load(name) {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(maxHeight: maxHeight)
                // 图多半是白底：深色界面上不圈一下，看着像一块没贴好的补丁。
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.hairline))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { zoomed = true }
                .help("点一下放大")
                .sheet(isPresented: $zoomed) {
                    VStack(spacing: 10) {
                        HStack {
                            Spacer()
                            Button("关上") { zoomed = false }.keyboardShortcut(.cancelAction)
                        }
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(16)
                    .windowSize(width: 900, height: 700)
                }
        } else {
            // 文件不见了（换过数据目录、手动删过）：明说，别让「如图所示」对着一片空白。
            Text("⚠︎ 这道题配的图找不到了（\(name)）")
                .font(.caption).foregroundStyle(Palette.bad)
        }
    }

    static func load(_ name: String) -> CGImage? {
        // 走 `CloudFile`：手机上云盘里的图可能还没下载，直接按路径读读不到。
        guard let data = CloudFile.read(Figures.url(name)),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
