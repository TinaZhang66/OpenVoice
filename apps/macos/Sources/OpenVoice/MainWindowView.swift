import SwiftUI

/// The "settings" window's root view — a single tabbed window instead of
/// three separate dialogs, so vocabulary/history/settings all live in one
/// place the user can navigate without reopening anything.
struct MainWindowView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Above the TabView rather than inside any one tab, so it's
            // visible no matter which tab is selected — the window's own
            // title ("OpenVoice", set on the Window scene) isn't enough on
            // its own since the tab bar sits right below it and draws the
            // eye away from the title bar.
            Text("OpenVoice")
                .font(.title2.bold())
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 4)

            TabView {
                VocabularyView()
                    .tabItem { Label(tr("Vocabulary", "词库"), systemImage: "text.book.closed") }

                HistoryView()
                    .tabItem { Label(tr("History", "历史"), systemImage: "clock.arrow.circlepath") }

                ModelsView()
                    .tabItem { Label(tr("Model", "模型"), systemImage: "cpu") }

                SettingsView()
                    .tabItem { Label(tr("Settings", "设置"), systemImage: "gearshape") }
            }
        }
        .frame(minWidth: 480, minHeight: 400)
    }
}
