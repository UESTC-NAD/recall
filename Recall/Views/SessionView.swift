import SwiftUI

/// 一轮的容器。按模式分到两套完全不同的界面上去。
///
/// 不做成「一套界面加个开关」是故意的：两条模式该长得不一样、
/// 手感不一样、连按键都不一样。共用一套壳子只会两边都别扭。
struct SessionView: View {
    @Environment(Library.self) private var library
    let target: SessionTarget
    @Binding var path: [Route]
    /// 「再学一组」换上来的那一组。有了它就不看 `target`。
    ///
    /// 在这一层原地换，不往导航里退一页再进一页：那样在真机上点了没反应。
    /// `.id`：换了组就整个重来，不然留着上一组的成绩单。
    @State private var next: SessionTarget?

    var body: some View {
        let shown = next ?? target
        Group {
            switch shown.mode {
            case .drill: DrillView(target: shown, path: $path, next: { next = $0 }).id(shown)
            case .study: StudyView(target: shown, path: $path).id(shown)
            }
        }
        .navigationBarBackButtonHidden(true)
    }

    static func atoms(_ target: SessionTarget, from library: Library) -> [Atom] {
        target.atomIDs.compactMap { library.atom($0) }
    }
}
