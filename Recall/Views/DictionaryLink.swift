import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// 「查词典」：翻过来那一面只摆常用释义，想看全的点这个，打开系统自带的词典（用户 2026-10-21 要的）。
///
/// 两边都是系统现成的入口，不联网、不另存一份词典：
/// - Mac：`dict://` 打开「词典」App，直接翻到这个词。
/// - iPhone：系统的词典页（别的 App 里长按一个词选「查询」出来的那个）。
///   查的是手机上下载了的词典；一本都没下的话，那一页自己会给「管理词典」的入口。
struct DictionaryLink: View {
    let word: String
    #if os(iOS)
    @State private var showing = false
    #endif

    var body: some View {
        Button {
            #if os(iOS)
            showing = true
            #else
            let escaped = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
            if let url = URL(string: "dict://\(escaped)") { NSWorkspace.shared.open(url) }
            #endif
        } label: {
            Label("查词典", systemImage: "character.book.closed")
        }
        .buttonStyle(PillButtonStyle())
        #if os(iOS)
        .sheet(isPresented: $showing) { SystemDictionary(word: word).ignoresSafeArea() }
        #endif
    }
}

#if os(iOS)
private struct SystemDictionary: UIViewControllerRepresentable {
    let word: String
    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: word)
    }
    func updateUIViewController(_ controller: UIReferenceLibraryViewController, context: Context) {}
}
#endif
