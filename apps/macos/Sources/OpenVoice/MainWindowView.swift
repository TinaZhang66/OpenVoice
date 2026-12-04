import SwiftUI

/// The "settings" window's root view — a single tabbed window instead of
/// three separate dialogs, so vocabulary/history/settings all live in one
/// place the user can navigate without reopening anything.
struct MainWindowView: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        // The product name lives in the window's own title bar (see
        // Window("OpenVoice", id: "settings") in OpenVoiceApp.swift) rather
        // than duplicated here in the content — cleaner than an extra line
        // of text above the tabs saying the same thing the title bar
        // already does.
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
        .frame(minWidth: 480, minHeight: 400)
    }
}
