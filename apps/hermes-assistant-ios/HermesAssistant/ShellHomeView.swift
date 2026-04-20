import SwiftUI

struct ShellHomeView: View {
    @ObservedObject var viewModel: ChatViewModel
    @EnvironmentObject private var settings: RelaySettings
    let draftFieldFocused: FocusState<Bool>.Binding
    let openSettings: () -> Void
    let openOperatorHub: () -> Void

    @State private var showingConversation = false

    private var shell: ChatViewModel.ShellSnapshot {
        viewModel.shellSnapshot(settings: settings)
    }

    var body: some View {
        VStack(spacing: 0) {
            AssistantPresenceView(
                surface: shell.assistant,
                suggestionPrompts: shell.suggestionPrompts,
                useSuggestion: { prompt in
                    viewModel.draft = prompt
                    draftFieldFocused.wrappedValue = true
                },
                primaryAction: {
                    await viewModel.handleAssistantPrimaryAction(settings: settings)
                }
            )
            .padding(.horizontal)
            .padding(.top, 12)
            .padding(.bottom, 14)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ShellGlanceStrip(
                        hasConversationPreview: shell.compactConversationPreview != nil,
                        openConversation: {
                            draftFieldFocused.wrappedValue = false
                            showingConversation = true
                        },
                        openOperatorHub: openOperatorHub
                    )

                    ForEach(shell.banners) { banner in
                        StatusBanner(banner: banner)
                    }

                    if shell.needsSetup {
                        SetupCard(
                            title: "Finish shell setup",
                            message: "Pick the Tailscale or Wi-Fi Hermes gateway URL in Settings, add a bearer token if your server requires one, then run the end-to-end smoke test.",
                            actionTitle: "Open Settings",
                            action: openSettings
                        )
                    }

                    if let voiceStatus = shell.voiceStatus {
                        VoiceStatusCard(
                            voiceState: voiceStatus.voiceState,
                            voiceSessionState: voiceStatus.voiceSessionState,
                            autoSendStatusText: voiceStatus.autoSendStatusText,
                            cancelAction: voiceStatus.showsCancelAction ? {
                                viewModel.cancelPendingAutoSend()
                            } : nil,
                            primaryAction: voiceStatus.primaryAction.map { action in
                                VoiceStatusAction(
                                    title: action.title,
                                    systemImage: action.systemImage,
                                    role: .primary,
                                    action: {
                                        Task { await viewModel.handleAssistantPrimaryAction(settings: settings) }
                                    }
                                )
                            },
                            secondaryAction: voiceStatus.showsStopSessionAction ? VoiceStatusAction(
                                title: "Stop voice session",
                                systemImage: "stop.circle",
                                role: .secondary,
                                action: {
                                    Task { await viewModel.stopVoiceSession() }
                                }
                            ) : nil
                        )
                    }

                    if let preview = shell.compactConversationPreview {
                        CompactConversationPreview(
                            state: preview,
                            useMessageAsDraft: { message in
                                viewModel.useMessageAsDraft(message)
                                draftFieldFocused.wrappedValue = true
                            },
                            refreshPending: {
                                Task { await viewModel.refreshPendingReplies(settings: settings) }
                            },
                            speakMessage: { message in
                                Task { await viewModel.speakMessage(message) }
                            },
                            regenerateLastAssistantResponse: {
                                Task { await viewModel.regenerateLastAssistantResponse(settings: settings) }
                            },
                            retryMessage: { id in
                                Task { await viewModel.retryMessage(id: id, settings: settings) }
                            },
                            deleteMessage: { id in
                                viewModel.deleteMessage(id: id)
                            },
                            openConversation: {
                                draftFieldFocused.wrappedValue = false
                                showingConversation = true
                            }
                        )
                    }

                    SecondarySurfaceCard(
                        title: "Need more detail?",
                        message: "The shell stays focused on Hermes. Open the operator hub when you want sessions, dashboard metrics, memory, jobs, or detailed history.",
                        actionTitle: "Open Operator Hub",
                        action: openOperatorHub
                    )
                }
                .padding(.horizontal)
                .padding(.top, 4)
                .padding(.bottom, 18)
            }
            .contentShape(Rectangle())
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture {
                draftFieldFocused.wrappedValue = false
            }
            .background(Color(uiColor: .systemGroupedBackground))

        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()

                ShellComposerView(
                    state: shell.composer,
                    selectedVoiceInteractionMode: Binding(
                        get: { settings.selectedVoiceInteractionMode },
                        set: { newMode in
                            settings.selectedVoiceInteractionMode = newMode
                            viewModel.syncVoiceInteractionMode(from: settings)
                        }
                    ),
                    draft: $viewModel.draft,
                    draftFieldFocused: draftFieldFocused,
                    sendAction: {
                        Task { await viewModel.send(settings: settings) }
                    },
                    primaryVoiceAction: {
                        Task { await viewModel.handleAssistantPrimaryAction(settings: settings) }
                    }
                )
                .padding(.horizontal)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .background(.ultraThinMaterial)
            }
        }
        .sheet(isPresented: $showingConversation) {
            ConversationTranscriptView(
                title: settings.conversationName,
                messages: viewModel.transcriptMessages,
                useMessageAsDraft: { message in
                    viewModel.useMessageAsDraft(message)
                    draftFieldFocused.wrappedValue = true
                },
                refreshPending: {
                    Task { await viewModel.refreshPendingReplies(settings: settings) }
                },
                speakMessage: { message in
                    Task { await viewModel.speakMessage(message) }
                },
                regenerateLastAssistantResponse: {
                    Task { await viewModel.regenerateLastAssistantResponse(settings: settings) }
                },
                retryMessage: { id in
                    Task { await viewModel.retryMessage(id: id, settings: settings) }
                },
                deleteMessage: { id in
                    viewModel.deleteMessage(id: id)
                }
            )
        }
    }
}

private struct ShellGlanceStrip: View {
    let hasConversationPreview: Bool
    let openConversation: () -> Void
    let openOperatorHub: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            if hasConversationPreview {
                glanceButton(
                    title: "Recent thread",
                    systemImage: "text.bubble",
                    action: openConversation
                )
            }

            glanceButton(
                title: "Operator hub",
                systemImage: "slider.horizontal.3",
                action: openOperatorHub
            )
        }
    }

    private func glanceButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color(uiColor: .secondarySystemGroupedBackground))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct StatusBanner: View {
    let banner: ChatViewModel.ShellBanner

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: banner.systemImage)
                .foregroundStyle(tint)
            Text(banner.text)
                .font(.footnote)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(tint.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var tint: Color {
        switch banner.tone {
        case .status:
            return .green
        case .error:
            return .red
        }
    }
}

private struct SetupCard: View {
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: "sparkles.rectangle.stack")
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(.blue.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

private struct VoiceStatusAction {
    enum Role {
        case primary
        case secondary
    }

    let title: String
    let systemImage: String
    let role: Role
    let action: () -> Void
}

private struct VoiceStatusCard: View {
    let voiceState: ChatViewModel.VoiceState
    let voiceSessionState: ChatViewModel.VoiceSessionState
    let autoSendStatusText: String?
    let cancelAction: (() -> Void)?
    let primaryAction: VoiceStatusAction?
    let secondaryAction: VoiceStatusAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)

            if let cancelAction {
                HStack(spacing: 10) {
                    Button("Edit Before Sending") {
                        cancelAction()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Cancel Auto-Send") {
                        cancelAction()
                    }
                    .buttonStyle(.bordered)
                }
            } else if primaryAction != nil || secondaryAction != nil {
                HStack(spacing: 10) {
                    if let primaryAction {
                        actionButton(primaryAction)
                    }
                    if let secondaryAction {
                        actionButton(secondaryAction)
                    }
                }
            }
        }
        .padding(14)
        .background(tint.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private func actionButton(_ action: VoiceStatusAction) -> some View {
        if action.role == .primary {
            Button(action: action.action) {
                Label(action.title, systemImage: action.systemImage)
            }
            .buttonStyle(.borderedProminent)
        } else {
            Button(action: action.action) {
                Label(action.title, systemImage: action.systemImage)
            }
            .buttonStyle(.bordered)
        }
    }

    private var title: String {
        if voiceState == .idle {
            switch voiceSessionState {
            case .awaitingNextTurn:
                return "Voice session ready"
            case .degraded:
                return "Voice session needs attention"
            case .inactive, .listening, .processing, .speaking:
                break
            }
        }

        switch voiceState {
        case .idle:
            return "Voice ready"
        case .listening:
            return "Listening now"
        case .processing:
            return "Processing voice input"
        case .autoSendPending:
            return "Voice auto-send pending"
        case .speaking:
            return "Speaking reply"
        }
    }

    private var message: String {
        if let autoSendStatusText {
            return autoSendStatusText
        }

        if voiceState == .idle {
            switch voiceSessionState {
            case .awaitingNextTurn:
                return "Hermes is still with you and ready for the next turn. Tap resume when you want to continue."
            case .degraded:
                return "The voice session hit a problem. Tap recover to start listening again or stop the session."
            case .inactive, .listening, .processing, .speaking:
                break
            }
        }

        switch voiceState {
        case .idle:
            return "Tap the mic to dictate or type into the composer."
        case .listening:
            return "Hermes is transcribing your speech live into the composer."
        case .processing:
            return "Hermes is finalizing the transcript or sending the voice message now."
        case .autoSendPending:
            return "Your voice transcript is ready and waiting for the auto-send grace period."
        case .speaking:
            return "Hermes is reading the latest response aloud. Tap the speaker-slash button to interrupt it."
        }
    }

    private var symbol: String {
        if voiceState == .idle {
            switch voiceSessionState {
            case .awaitingNextTurn:
                return "pause.circle"
            case .degraded:
                return "exclamationmark.triangle.fill"
            case .inactive, .listening, .processing, .speaking:
                break
            }
        }

        switch voiceState {
        case .idle:
            return "mic"
        case .listening:
            return "waveform.badge.mic"
        case .processing:
            return "hourglass"
        case .autoSendPending:
            return "paperplane.circle"
        case .speaking:
            return "speaker.wave.2.fill"
        }
    }

    private var tint: Color {
        if voiceState == .idle {
            switch voiceSessionState {
            case .awaitingNextTurn:
                return .teal
            case .degraded:
                return .red
            case .inactive, .listening, .processing, .speaking:
                break
            }
        }

        switch voiceState {
        case .idle:
            return .secondary
        case .listening:
            return .blue
        case .processing, .autoSendPending:
            return .orange
        case .speaking:
            return .green
        }
    }
}

private struct SecondarySurfaceCard: View {
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
        }
        .padding(14)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
