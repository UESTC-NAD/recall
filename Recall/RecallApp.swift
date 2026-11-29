import SwiftUI

@main
struct RecallApp: App {
    @State private var library = Library()
    @State private var ai = AIStore()
    @State private var inbox = Inbox()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library)
                .environment(ai)
                .environment(inbox)
                // 全程深色。两条模式的差别靠饱和度和留白拉开，不靠明暗。
                .preferredColorScheme(.dark)
                // 手机上刷、Mac 上收题，两边指着云盘里同一个文件夹（见 `DataLocation`）。
                // 回到前台先看另一边动过没有；切走之前把没写的写掉。
                .onChange(of: phase) { _, now in
                    switch now {
                    case .active:
                        library.syncFromDisk()
                        inbox.refresh()
                    case .background, .inactive:
                        library.flush()
                    @unknown default:
                        break
                    }
                }
                #if os(macOS)
                .frame(minWidth: 720, minHeight: 560)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 960, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
        #endif
    }
}
