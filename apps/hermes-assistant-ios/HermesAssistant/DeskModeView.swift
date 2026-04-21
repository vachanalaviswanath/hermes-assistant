import SwiftUI

struct DeskModeView: View {
    @ObservedObject var viewModel: DeskAssistantViewModel
    let pinnedSessionID: String?
    private let holdToTalkStarted: (() -> Void)?
    private let holdToTalkEnded: (() -> Void)?
    @State private var isHoldingToTalk = false
    @State private var showingConversationHistory = false

    init(
        viewModel: DeskAssistantViewModel,
        pinnedSessionID: String? = nil,
        holdToTalkStarted: (() -> Void)? = nil,
        holdToTalkEnded: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.pinnedSessionID = pinnedSessionID
        self.holdToTalkStarted = holdToTalkStarted
        self.holdToTalkEnded = holdToTalkEnded
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                if let pinnedSessionID {
                    Text("Pinned Session: \(pinnedSessionID)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Circle()
                    .fill(.blue.gradient)
                    .frame(width: 132, height: 132)
                    .overlay(
                        Text("H")
                            .font(.largeTitle.bold())
                            .foregroundStyle(.white)
                    )

                VStack(spacing: 8) {
                    Text("Hermes")
                        .font(.largeTitle.bold())
                    Text(viewModel.statusLabel)
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }

                if let liveSummaryText = viewModel.liveSummaryText {
                    card(title: "Status", body: liveSummaryText)
                }

                if let transcriptPreviewText = viewModel.transcriptPreviewText {
                    card(title: "Heard", body: transcriptPreviewText, leading: true)
                }

                if let completionCardText = viewModel.completionCardText {
                    card(title: "Reply", body: completionCardText, leading: true)
                }

                if !viewModel.turnHistory.isEmpty {
                    Button("Open Conversation") {
                        showingConversationHistory = true
                    }
                    .buttonStyle(.bordered)
                }

                Text(primaryActionLabel)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background((isHoldingToTalk ? Color.blue : Color.accentColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .opacity(isHoldToTalkEnabled ? 1 : 0.6)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !isHoldingToTalk,
                                      isHoldToTalkEnabled,
                                      holdToTalkStarted != nil,
                                      holdToTalkEnded != nil else { return }
                                isHoldingToTalk = true
                                holdToTalkStarted?()
                            }
                            .onEnded { _ in
                                guard isHoldingToTalk else { return }
                                isHoldingToTalk = false
                                holdToTalkEnded?()
                            }
                    )

                Text("Swipe for Chat or Hub")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding()
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showingConversationHistory) {
            DeskConversationHistoryView(entries: viewModel.turnHistory)
        }
    }

    private var isHoldToTalkEnabled: Bool {
        !viewModel.isAwaitingReply && holdToTalkStarted != nil && holdToTalkEnded != nil
    }

    private var primaryActionLabel: String {
        if viewModel.isAwaitingReply {
            return "Hermes Is Replying"
        }
        return isHoldingToTalk ? "Release to Send" : "Hold to Talk"
    }

    private func card(title: String, body: String, leading: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(body)
                .frame(maxWidth: .infinity, alignment: leading ? .leading : .center)
                .multilineTextAlignment(leading ? .leading : .center)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct DeskConversationHistoryView: View {
    let entries: [DeskAssistantViewModel.TurnHistoryEntry]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if entries.isEmpty {
                    Text("No desk conversations yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(entries.reversed())) { entry in
                        VStack(alignment: .leading, spacing: 10) {
                            if !entry.transcript.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("You said")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(entry.transcript)
                                        .font(.footnote)
                                }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Hermes replied")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Text(entry.response)
                                    .font(.footnote)
                            }
                            Text(entry.timestamp, style: .time)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("Desk Conversation")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
