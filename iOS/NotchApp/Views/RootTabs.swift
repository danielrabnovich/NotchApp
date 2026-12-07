import SwiftUI

/// NP: your Mac, your day (tasks, calendar and the note), the Mac's clipboard, and Ask (iOS's
/// search tab, set apart on the right of the tab bar), where you tell the Mac what to do.
struct RootTabs: View {
    @State private var tab = Self.firstTab
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TabView(selection: $tab) {
            Tab("Mac", systemImage: "laptopcomputer", value: "mac") {
                NavigationStack { MacHome() }
            }
            Tab("Today", systemImage: "checklist", value: "today") {
                NavigationStack { TodayView() }
            }
            Tab("Clipboard", systemImage: "doc.on.clipboard", value: "clipboard") {
                NavigationStack { ClipboardView() }
            }
            Tab("Ask", systemImage: "sparkle.magnifyingglass", value: "ask", role: .search) {
                NavigationStack { AskView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // A tapped Guide notification opens its run.
        .onChange(of: Router.shared.conversation) { _, id in if id != nil { tab = "ask" } }
        .onChange(of: phase, initial: true) { _, phase in
            // The "New Task" control opened the app.
            if phase == .active, AppGroup.defaults.bool(forKey: AppGroup.focusAddKey) { tab = "today" }
        }
    }

    /// Debug builds can open on a tab (`-NPTab ask`), for screenshots.
    private static var firstTab: String {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "NPTab") { return name }
        #endif
        return "mac"
    }
}
