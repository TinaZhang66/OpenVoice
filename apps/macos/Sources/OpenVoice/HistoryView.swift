import AppKit
import SwiftUI

/// "语音历史" tab — every past transcribe/translate result, newest first,
/// persisted by HistoryStore so it survives an app restart.
struct HistoryView: View {
    @ObservedObject private var store = HistoryStore.shared
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(tr("Click an entry to copy it back to the clipboard.", "点击一条记录可把它重新复制到剪贴板。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(tr("Clear", "清空"), role: .destructive) { store.clear() }
                    .disabled(store.entries.isEmpty)
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 8)

            if store.entries.isEmpty {
                ContentUnavailableView(
                    tr("No history yet", "暂无历史记录"),
                    systemImage: "clock.arrow.circlepath",
                    description: Text(tr("Transcribe or translate something and it'll show up here.", "转写或翻译后，结果会出现在这里。"))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(store.entries) { entry in
                    HistoryRow(entry: entry)
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 480, minHeight: 360)
    }
}

private struct HistoryRow: View {
    let entry: TranscriptEntry

    var body: some View {
        Button {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(entry.translatedText ?? entry.text, forType: .string)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: iconName(for: entry.mode))
                        .foregroundStyle(.secondary)
                    Text(entry.date, style: .date) + Text(" ") + Text(entry.date, style: .time)
                    if let speakerLabel = entry.speakerLabel {
                        Text("· \(speakerLabel)")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)

                Text(entry.text)
                    .font(.body)
                    .lineLimit(2)
                if let translated = entry.translatedText, !translated.isEmpty {
                    Text("→ \(translated)")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
    }

    private func iconName(for mode: DictationMode) -> String {
        switch mode {
        case .translate: return "character.bubble"
        case .respond: return "bubble.left.and.bubble.right"
        case .transcribe: return "waveform"
        }
    }
}
