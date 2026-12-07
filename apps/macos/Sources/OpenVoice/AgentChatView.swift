import SwiftUI

struct AgentChatView: View {
    @ObservedObject var state: AgentChatState
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // The window's own title bar already says "OpenVoice — Agent",
            // but matches the small brand row the other two modes' overlay
            // HUD shows, for consistency across all three.
            HStack(spacing: 4) {
                BrandIconView(size: 12)
                Text("OpenVoice · \(DictationMode.respond.label)")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding([.horizontal, .top], 16)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity, alignment: .leading)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if state.turns.isEmpty && state.liveQuestion.isEmpty && !state.isThinking && !state.isSessionActive {
                            Text(tr("Tap the Agent hotkey and ask something — each exchange will appear here and stay, instead of fading away.",
                                    "按一下 Agent 热键开始提问——每一轮对话都会留在这里，不会消失。"))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                        ForEach(state.turns) { turn in
                            AgentTurnRow(turn: turn)
                                .id(turn.id)
                        }
                        if !state.liveQuestion.isEmpty || state.isThinking {
                            AgentDraftRow(question: state.liveQuestion, isThinking: state.isThinking)
                        } else if state.isSessionActive {
                            HStack(spacing: 8) {
                                Image(systemName: "mic.fill")
                                    .foregroundStyle(Color.accentColor)
                                Text(tr("Listening…", "正在聆听…"))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(16)
                }
                .onChange(of: state.turns.count) { _, _ in scrollToBottom(proxy) }
                .onChange(of: state.liveQuestion) { _, _ in scrollToBottom(proxy) }
                .onChange(of: state.isThinking) { _, _ in scrollToBottom(proxy) }
                .onChange(of: state.isSessionActive) { _, _ in scrollToBottom(proxy) }
            }
            Divider()
            HStack {
                Text(tr("\(state.turns.count) exchanges this run", "本次运行 \(state.turns.count) 轮对话"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(tr("Clear", "清空"), role: .destructive, action: onClear)
                    .disabled(state.turns.isEmpty)
            }
            .padding(10)
        }
        .frame(minWidth: 360, minHeight: 300)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.15)) {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }
}

private struct AgentTurnRow: View {
    let turn: AgentTurn

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let speakerLabel = turn.speakerLabel {
                    Text(speakerLabel)
                }
                Text(turn.date, style: .time)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "person.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(turn.question)
                    .font(.body)
                    .textSelection(.enabled)
            }
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 16)
                Text(turn.answer)
                    .font(.body)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AgentDraftRow: View {
    let question: String
    let isThinking: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !question.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "person.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 16)
                    Text(question)
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
            if isThinking {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 16)
                    Text(tr("Thinking…", "思考中…"))
                        .font(.body)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
