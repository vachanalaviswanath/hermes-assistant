import SwiftUI

struct CompactConversationPreview: View {
    let state: ChatViewModel.CompactConversationPreviewSnapshot
    let useMessageAsDraft: (ChatMessage) -> Void
    let refreshPending: () -> Void
    let speakMessage: (ChatMessage) -> Void
    let regenerateLastAssistantResponse: () -> Void
    let retryMessage: (UUID) -> Void
    let deleteMessage: (UUID) -> Void
    let openConversation: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.title)
                        .font(.headline)
                    Text(state.metadataText)
                        .font(.caption)
                        .foregroundStyle(state.showsPendingBadge ? .orange : .secondary)
                }

                Spacer(minLength: 0)

                if state.showsPendingBadge {
                    Label("Pending", systemImage: "hourglass.badge.plus")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(state.messages.enumerated()), id: \.element.id) { index, message in
                    if DateSeparator.needsDateSeparator(current: message, previous: index > 0 ? state.messages[index - 1] : nil) {
                        DateSeparator(date: message.createdAt)
                    }

                    MessageBubble(
                        message: message,
                        isGroupedWithPrevious: isGroupedWithPrevious(index: index)
                    )
                    .contextMenu {
                        Button {
                            useMessageAsDraft(message)
                        } label: {
                            Label("Use as Draft", systemImage: "square.and.pencil")
                        }

                        if message.role == .assistant && message.status == .pending {
                            Button(action: refreshPending) {
                                Label("Refresh", systemImage: "arrow.clockwise.circle")
                            }
                        }

                        if message.role == .assistant && message.status != .pending {
                            Button {
                                speakMessage(message)
                            } label: {
                                Label("Speak", systemImage: "speaker.wave.2.fill")
                            }

                            Button(action: regenerateLastAssistantResponse) {
                                Label("Regenerate", systemImage: "arrow.clockwise")
                            }
                        }

                        if message.role == .user && message.status == .failed {
                            Button {
                                retryMessage(message.id)
                            } label: {
                                Label("Retry", systemImage: "arrow.clockwise.circle")
                            }
                        }

                        Button(role: .destructive) {
                            deleteMessage(message.id)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }

            Button(state.primaryActionTitle, action: openConversation)
                .buttonStyle(.bordered)
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func isGroupedWithPrevious(index: Int) -> Bool {
        guard index > 0 else { return false }
        let current = state.messages[index]
        let previous = state.messages[index - 1]
        return current.role == previous.role && current.createdAt.timeIntervalSince(previous.createdAt) < 240
    }
}

struct ConversationTranscriptView: View {
    let title: String
    let messages: [ChatMessage]
    let useMessageAsDraft: (ChatMessage) -> Void
    let refreshPending: () -> Void
    let speakMessage: (ChatMessage) -> Void
    let regenerateLastAssistantResponse: () -> Void
    let retryMessage: (UUID) -> Void
    let deleteMessage: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                            if DateSeparator.needsDateSeparator(current: message, previous: index > 0 ? messages[index - 1] : nil) {
                                DateSeparator(date: message.createdAt)
                            }

                            MessageBubble(
                                message: message,
                                isGroupedWithPrevious: isGroupedWithPrevious(index: index)
                            )
                            .id(message.id)
                            .contextMenu {
                                Button {
                                    useMessageAsDraft(message)
                                } label: {
                                    Label("Use as Draft", systemImage: "square.and.pencil")
                                }

                                if message.role == .assistant && message.status == .pending {
                                    Button(action: refreshPending) {
                                        Label("Refresh", systemImage: "arrow.clockwise.circle")
                                    }
                                }

                                if message.role == .assistant && message.status != .pending {
                                    Button {
                                        speakMessage(message)
                                    } label: {
                                        Label("Speak", systemImage: "speaker.wave.2.fill")
                                    }

                                    Button(action: regenerateLastAssistantResponse) {
                                        Label("Regenerate", systemImage: "arrow.clockwise")
                                    }
                                }

                                if message.role == .user && message.status == .failed {
                                    Button {
                                        retryMessage(message.id)
                                    } label: {
                                        Label("Retry", systemImage: "arrow.clockwise.circle")
                                    }
                                }

                                Button(role: .destructive) {
                                    deleteMessage(message.id)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding()
                }
                .background(Color(uiColor: .systemGroupedBackground))
                .onAppear {
                    if let id = messages.last?.id {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func isGroupedWithPrevious(index: Int) -> Bool {
        guard index > 0 else { return false }
        let current = messages[index]
        let previous = messages[index - 1]
        return current.role == previous.role && current.createdAt.timeIntervalSince(previous.createdAt) < 240
    }
}

private struct DateSeparator: View {
    let date: Date

    var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(.secondary.opacity(0.18))
                .frame(height: 1)
            Text(date.formatted(date: .abbreviated, time: .omitted))
                .font(.caption)
                .foregroundStyle(.secondary)
            Rectangle()
                .fill(.secondary.opacity(0.18))
                .frame(height: 1)
        }
        .padding(.vertical, 8)
    }

    static func needsDateSeparator(current: ChatMessage, previous: ChatMessage?) -> Bool {
        ChatMessage.needsDateSeparator(current: current, previous: previous)
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    let isGroupedWithPrevious: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            if message.role == .assistant || message.role == .system {
                if !isGroupedWithPrevious {
                    avatar
                } else {
                    Color.clear.frame(width: 30, height: 30)
                }
                bubble
                Spacer(minLength: 46)
            } else {
                Spacer(minLength: 46)
                bubble
            }
        }
    }

    private var bubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isGroupedWithPrevious {
                HStack {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(message.createdAt, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(message.text)
                .textSelection(.enabled)
                .font(.body)

            if message.status == .sending {
                Label("Sending…", systemImage: "clock")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if message.status == .pending {
                Label("Background reply pending", systemImage: "hourglass.badge.plus")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            } else if message.status == .failed {
                Label(message.errorDetail ?? "Failed to send", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(borderColor, lineWidth: message.role == .assistant ? 1 : 0)
        )
        .shadow(color: .black.opacity(message.role == .assistant ? 0.02 : 0), radius: 8, y: 3)
    }

    private var avatar: some View {
        ZStack {
            Circle()
                .fill(message.role == .system ? Color.orange.opacity(0.2) : Color.blue.opacity(0.15))
                .frame(width: 30, height: 30)
            Image(systemName: message.role == .system ? "gearshape.fill" : "sparkles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(message.role == .system ? .orange : .blue)
        }
    }

    private var title: String {
        switch message.role {
        case .assistant: return "Hermes"
        case .user: return "You"
        case .system: return "System"
        }
    }

    private var background: some ShapeStyle {
        if message.status == .pending {
            return AnyShapeStyle(.orange.opacity(0.14))
        }

        switch message.role {
        case .assistant: return AnyShapeStyle(Color(uiColor: .secondarySystemBackground))
        case .user: return AnyShapeStyle(.blue)
        case .system: return AnyShapeStyle(.orange.opacity(0.12))
        }
    }

    private var borderColor: Color {
        switch message.role {
        case .assistant:
            return .secondary.opacity(0.12)
        case .user, .system:
            return .clear
        }
    }
}
