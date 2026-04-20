import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class ChatViewModel: ObservableObject {
    struct AssistantContextChip: Identifiable, Equatable {
        let id: String
        let title: String
        let systemImage: String
    }

    struct AssistantPresentationSnapshot: Equatable {
        let presenceState: AssistantPresenceState
        let statusLabel: String
        let statusSymbol: String
        let headline: String
        let subtitle: String
        let contextChips: [AssistantContextChip]
        let accentRole: AssistantAccentRole
        let animationProfile: AssistantAnimationProfile
        let primaryAction: AssistantPrimaryAction
    }

    struct AssistantPrimaryAction: Equatable {
        enum Kind: Equatable {
            case startListening
            case stopListening
            case stopSpeaking
            case working
        }

        let kind: Kind
        let title: String
        let systemImage: String
        let isEnabled: Bool
    }

    enum AssistantAccentRole: Equatable {
        case calm
        case attentive
        case focused
        case vocal
        case warning
    }

    enum AssistantAnimationProfile: Equatable {
        case resting
        case alert
        case focused
        case rhythmic
        case subdued
    }

    enum AssistantPresenceState: Equatable {
        case idle
        case listening
        case thinking
        case speaking
        case degraded
    }

    struct ConversationSummary: Identifiable, Equatable {
        let id: String
        let name: String
        let previewText: String
        let lastUpdated: Date
        let messageCount: Int
        let hasPendingReply: Bool
    }

    enum VoiceState: Equatable {
        case idle
        case listening
        case processing
        case autoSendPending
        case speaking
    }

    enum VoiceSessionState: Equatable {
        case inactive
        case listening
        case processing
        case speaking
        case awaitingNextTurn
        case degraded
    }

    struct ShellBanner: Identifiable, Equatable {
        enum Tone: Equatable {
            case status
            case error
        }

        let id: String
        let tone: Tone
        let text: String
        let systemImage: String
    }

    struct VoiceStatusSnapshot: Equatable {
        let voiceState: VoiceState
        let voiceSessionState: VoiceSessionState
        let voiceSessionRoute: VoiceSessionRoute
        let autoSendStatusText: String?
        let showsCancelAction: Bool
        let primaryAction: AssistantPrimaryAction?
        let showsStopSessionAction: Bool
    }

    struct VoiceDebugEvent: Identifiable, Equatable {
        let id: UUID
        let timestamp: Date
        let phase: String
        let detail: String

        init(id: UUID = UUID(), timestamp: Date = Date(), phase: String, detail: String) {
            self.id = id
            self.timestamp = timestamp
            self.phase = phase
            self.detail = detail
        }
    }

    struct VoiceHistoryEntry: Identifiable, Equatable {
        enum Outcome: Equatable {
            case conversationTurn
            case dictatedTurn
            case draftReady
            case commandDraft
            case failed

            var title: String {
                switch self {
                case .conversationTurn: return "Conversation turn"
                case .dictatedTurn: return "Quick dictate"
                case .draftReady: return "Draft ready"
                case .commandDraft: return "Command draft"
                case .failed: return "Capture failed"
                }
            }

            var systemImage: String {
                switch self {
                case .conversationTurn: return "waveform"
                case .dictatedTurn: return "mic.fill"
                case .draftReady: return "doc.badge.plus"
                case .commandDraft: return "square.and.pencil"
                case .failed: return "exclamationmark.triangle.fill"
                }
            }
        }

        let id: UUID
        let timestamp: Date
        let transcript: String
        let interactionMode: VoiceInteractionMode
        let outcome: Outcome

        init(
            id: UUID = UUID(),
            timestamp: Date = Date(),
            transcript: String,
            interactionMode: VoiceInteractionMode,
            outcome: Outcome
        ) {
            self.id = id
            self.timestamp = timestamp
            self.transcript = transcript
            self.interactionMode = interactionMode
            self.outcome = outcome
        }
    }

    private struct PendingGatewayPlaybackRequest {
        let text: String
        let turnID: String?
        let resumeListeningSettings: RelaySettings?
    }

    struct CompactConversationPreviewSnapshot: Equatable {
        let title: String
        let messages: [ChatMessage]
        let metadataText: String
        let showsPendingBadge: Bool
        let primaryActionTitle: String
    }

    struct ComposerAccessoryChip: Identifiable, Equatable {
        let id: String
        let title: String
        let systemImage: String
    }

    struct ShellComposerSnapshot: Equatable {
        let draft: String
        let canSend: Bool
        let isSending: Bool
        let voiceState: VoiceState
        let isVoiceSessionActive: Bool
        let voiceSessionRoute: VoiceSessionRoute
        let voiceInteractionMode: VoiceInteractionMode
        let helperText: String
        let autoSendStatusText: String?
        let accessoryChips: [ComposerAccessoryChip]
        let primaryVoiceAction: AssistantPrimaryAction
    }

    struct ShellSnapshot: Equatable {
        let assistant: AssistantPresentationSnapshot
        let suggestionPrompts: [String]
        let banners: [ShellBanner]
        let needsSetup: Bool
        let voiceStatus: VoiceStatusSnapshot?
        let compactConversationPreview: CompactConversationPreviewSnapshot?
        let composer: ShellComposerSnapshot
    }

    struct OperatorHubSnapshot: Equatable {
        let localSessions: [ConversationSummary]
        let remoteSummary: HermesDashboardSummary?
        let remoteSessions: [HermesRemoteSessionSummary]
        let remoteMemoryPayload: HermesMemoryPayload?
        let remoteJobsPayload: HermesJobsPayload?
        let remoteErrorText: String?
        let lastUpdatedAt: Date?
        let isLoadingRemoteDashboard: Bool
        let selectedRemoteSourceFilter: String?
        let remoteSessionSearchText: String
        let favoriteRemoteSessionIDs: [String]
        let selectedRemoteSession: HermesRemoteSessionDetail?
        let isLoadingRemoteSessionDetail: Bool
    }

    @Published var messages: [ChatMessage] = []
    @Published var draft: String = ""
    @Published var isSending = false
    @Published var isTestingRelay = false
    @Published var isRunningSmokeTest = false
    @Published var errorText: String?
    @Published var statusText: String?
    @Published var voiceState: VoiceState = .idle
    @Published private(set) var voiceSessionState: VoiceSessionState = .inactive
    @Published private(set) var voiceSessionRoute: VoiceSessionRoute = .localDevice(.native)
    @Published private(set) var voiceDebugEvents: [VoiceDebugEvent] = []
    @Published private(set) var voiceHistoryEntries: [VoiceHistoryEntry] = []
    @Published var autoSendStatusText: String?
    @Published var remoteDashboardSummary: HermesDashboardSummary?
    @Published var remoteSessions: [HermesRemoteSessionSummary] = []
    @Published var remoteMemoryPayload: HermesMemoryPayload?
    @Published var remoteJobsPayload: HermesJobsPayload?
    @Published var selectedRemoteSession: HermesRemoteSessionDetail?
    @Published var isLoadingRemoteDashboard = false
    @Published var isLoadingRemoteSessionDetail = false
    @Published var remoteDashboardErrorText: String?
    @Published var remoteDashboardLastUpdatedAt: Date?
    @Published var selectedRemoteSourceFilter: String?
    @Published var remoteSessionSearchText: String = ""
    @Published var favoriteRemoteSessionIDs: [String] = []
    @Published private(set) var preferredVoiceInteractionMode: VoiceInteractionMode = .conversation
    @Published private(set) var conversationSummaries: [ConversationSummary] = []

    var isListening: Bool {
        voiceState == .listening
    }

    var isVoiceSessionActive: Bool {
        voiceSessionState != .inactive
    }

    var assistantPresentation: AssistantPresentationSnapshot {
        let currentPresence = assistantPresenceState
        return AssistantPresentationSnapshot(
            presenceState: currentPresence,
            statusLabel: statusLabel(for: currentPresence),
            statusSymbol: statusSymbol(for: currentPresence),
            headline: headline(for: currentPresence),
            subtitle: subtitle(for: currentPresence),
            contextChips: assistantContextChips,
            accentRole: accentRole(for: currentPresence),
            animationProfile: animationProfile(for: currentPresence),
            primaryAction: assistantPrimaryAction()
        )
    }

    var assistantStatusLabel: String {
        assistantPresentation.statusLabel
    }

    var assistantStatusSymbol: String {
        assistantPresentation.statusSymbol
    }

    var assistantPresenceState: AssistantPresenceState {
        switch voiceState {
        case .listening:
            return .listening
        case .speaking:
            return .speaking
        case .processing, .autoSendPending:
            return .thinking
        case .idle:
            break
        }

        if isSending || hasPendingAssistantReply {
            return .thinking
        }

        if voiceSessionState == .degraded {
            return .degraded
        }

        if errorText != nil || remoteDashboardErrorText != nil {
            return .degraded
        }

        return .idle
    }

    var assistantPresenceHeadline: String {
        assistantPresentation.headline
    }

    var assistantPresenceSubtitle: String {
        assistantPresentation.subtitle
    }

    var assistantContextChips: [AssistantContextChip] {
        var chips: [AssistantContextChip] = []

        if let summary = remoteDashboardSummary {
            chips.append(.init(id: "remote-sessions", title: "\(summary.totalSessions) remote sessions", systemImage: "sparkles.tv"))
        }

        if let jobsPayload = remoteJobsPayload, jobsPayload.activeJobCount > 0 {
            chips.append(.init(id: "jobs", title: "\(jobsPayload.activeJobCount) active job\(jobsPayload.activeJobCount == 1 ? "" : "s")", systemImage: "clock.badge"))
        }

        if hasPendingAssistantReply {
            chips.append(.init(id: "pending", title: "Background reply pending", systemImage: "hourglass.badge.plus"))
        }

        if remoteDashboardSummary == nil && !conversationSummaries.isEmpty {
            chips.append(.init(id: "phone-sessions", title: "\(conversationSummaries.count) phone session\(conversationSummaries.count == 1 ? "" : "s")", systemImage: "iphone"))
        }

        return Array(chips.prefix(3))
    }

    var assistantPrimaryActionTitle: String {
        assistantPresentation.primaryAction.title
    }

    var assistantPrimaryActionSymbol: String {
        assistantPresentation.primaryAction.systemImage
    }

    var transcriptMessages: [ChatMessage] {
        if shouldSuppressSeedWelcomeBubble {
            return messages.filter { !$0.isWelcomeSeedMessage }
        }

        return messages
    }

    var assistantSuggestedPrompts: [String] {
        if messages.isEmpty || shouldSuppressSeedWelcomeBubble {
            return Self.assistantStarterPrompts
        }

        return []
    }

    var shellBanners: [ShellBanner] {
        var banners: [ShellBanner] = []

        if let statusText, !statusText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            banners.append(
                ShellBanner(
                    id: "status",
                    tone: .status,
                    text: statusText,
                    systemImage: "checkmark.circle.fill"
                )
            )
        }

        if let errorText, !errorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            banners.append(
                ShellBanner(
                    id: "error",
                    tone: .error,
                    text: errorText,
                    systemImage: "exclamationmark.triangle.fill"
                )
            )
        }

        return banners
    }

    var compactConversationPreview: CompactConversationPreviewSnapshot? {
        let visibleMessages = transcriptMessages
        guard !visibleMessages.isEmpty else { return nil }

        let previewMessages = Array(visibleMessages.suffix(3))
        let metadataText: String

        if hasPendingAssistantReply {
            metadataText = "Background reply pending"
        } else {
            metadataText = "\(visibleMessages.count) message\(visibleMessages.count == 1 ? "" : "s") in this session"
        }

        return CompactConversationPreviewSnapshot(
            title: "Recent conversation",
            messages: previewMessages,
            metadataText: metadataText,
            showsPendingBadge: hasPendingAssistantReply,
            primaryActionTitle: "Open full conversation"
        )
    }

    var shellComposerSnapshot: ShellComposerSnapshot {
        ShellComposerSnapshot(
            draft: draft,
            canSend: !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending,
            isSending: isSending,
            voiceState: voiceState,
            isVoiceSessionActive: isVoiceSessionActive,
            voiceSessionRoute: voiceSessionRoute,
            voiceInteractionMode: preferredVoiceInteractionMode,
            helperText: shellComposerHelperText,
            autoSendStatusText: autoSendStatusText,
            accessoryChips: shellComposerAccessoryChips,
            primaryVoiceAction: assistantPrimaryAction()
        )
    }

    var operatorHubSnapshot: OperatorHubSnapshot {
        OperatorHubSnapshot(
            localSessions: conversationSummaries,
            remoteSummary: remoteDashboardSummary,
            remoteSessions: remoteSessions,
            remoteMemoryPayload: remoteMemoryPayload,
            remoteJobsPayload: remoteJobsPayload,
            remoteErrorText: remoteDashboardErrorText,
            lastUpdatedAt: remoteDashboardLastUpdatedAt,
            isLoadingRemoteDashboard: isLoadingRemoteDashboard,
            selectedRemoteSourceFilter: selectedRemoteSourceFilter,
            remoteSessionSearchText: remoteSessionSearchText,
            favoriteRemoteSessionIDs: favoriteRemoteSessionIDs,
            selectedRemoteSession: selectedRemoteSession,
            isLoadingRemoteSessionDetail: isLoadingRemoteSessionDetail
        )
    }

    func shellSnapshot(settings: RelaySettings) -> ShellSnapshot {
        return ShellSnapshot(
            assistant: assistantPresentation,
            suggestionPrompts: assistantSuggestedPrompts,
            banners: shellBanners,
            needsSetup: settings.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            voiceStatus: (voiceState != .idle || autoSendStatusText != nil || isVoiceSessionActive)
                ? VoiceStatusSnapshot(
                    voiceState: voiceState,
                    voiceSessionState: voiceSessionState,
                    voiceSessionRoute: voiceSessionRoute,
                    autoSendStatusText: autoSendStatusText,
                    showsCancelAction: autoSendStatusText != nil,
                    primaryAction: voiceStatusPrimaryAction,
                    showsStopSessionAction: isVoiceSessionActive && voiceState == .idle
                )
                : nil,
            compactConversationPreview: compactConversationPreview,
            composer: shellComposerSnapshot
        )
    }

    func syncVoiceInteractionMode(from settings: RelaySettings) {
        let selectedMode = settings.selectedVoiceInteractionMode
        if preferredVoiceInteractionMode != selectedMode {
            preferredVoiceInteractionMode = selectedMode
            recordVoiceDebug("voice.mode.changed", detail: selectedMode.rawValue)
        }

        let selectedRoute = settings.selectedVoiceSessionRoute
        if voiceSessionRoute != selectedRoute {
            voiceSessionRoute = selectedRoute
            recordVoiceDebug("voice.route.changed", detail: selectedRoute.label)
        }
    }

    private var voiceStatusPrimaryAction: AssistantPrimaryAction? {
        guard voiceState == .idle else { return nil }
        switch voiceSessionState {
        case .awaitingNextTurn, .degraded:
            return assistantPrimaryAction()
        case .inactive, .listening, .processing, .speaking:
            return nil
        }
    }

    private var hasPendingAssistantReply: Bool {
        messages.contains(where: { $0.role == .assistant && $0.status == .pending })
            || conversationSummaries.contains(where: \.hasPendingReply)
    }

    private var shellComposerAccessoryChips: [ComposerAccessoryChip] {
        var chips: [ComposerAccessoryChip] = [
            ComposerAccessoryChip(
                id: "conversation",
                title: activeConversationName ?? "Hermes session",
                systemImage: "bubble.left.and.bubble.right.fill"
            ),
            ComposerAccessoryChip(
                id: "voice-route",
                title: voiceSessionRoute.label,
                systemImage: voiceSessionRoute.isUnifiedGateway ? "antenna.radiowaves.left.and.right" : "iphone"
            ),
            ComposerAccessoryChip(
                id: "voice-mode",
                title: preferredVoiceInteractionMode.title,
                systemImage: preferredVoiceInteractionMode.systemImage
            )
        ]

        if isVoiceSessionActive {
            chips.append(.init(id: "voice-session", title: "Voice session active", systemImage: "waveform"))
        }

        if isSending {
            chips.append(.init(id: "thinking", title: "Thinking", systemImage: "ellipsis.message"))
        } else if messages.last?.status == .pending {
            chips.append(.init(id: "pending", title: "Working in background", systemImage: "hourglass.badge.plus"))
        } else if voiceState == .speaking {
            chips.append(.init(id: "speaking", title: "Speaking", systemImage: "speaker.wave.2.fill"))
        } else if voiceState == .listening {
            chips.append(.init(id: "listening", title: "Listening", systemImage: "mic.fill"))
        } else if voiceState == .processing {
            chips.append(.init(id: "processing", title: "Processing", systemImage: "hourglass"))
        }

        return chips
    }

    private var shellComposerHelperText: String {
        if let autoSendStatusText {
            return autoSendStatusText
        }

        if preferredVoiceInteractionMode == .dictate {
            return "Quick dictate captures one turn fast. Switch to Conversation mode for a persistent hands-free loop."
        }

        if preferredVoiceInteractionMode == .command {
            return "Command Draft captures one turn and keeps it in the composer so you can edit before sending Hermes."
        }

        if voiceSessionRoute.isUnifiedGateway && voiceState == .idle && !isVoiceSessionActive {
            return "Unified gateway is the primary speech route for the next voice session. Text chat and the current local voice backend stay available as fallback during rollout."
        }

        if voiceState == .idle {
            switch voiceSessionState {
            case .awaitingNextTurn:
                return voiceSessionRoute.isUnifiedGateway
                    ? "Unified gateway session is paused between turns. Tap resume when you want Hermes to keep listening, or keep typing if you want text fallback."
                    : "Voice session is paused between turns. Tap resume when you want Hermes to keep listening."
            case .degraded:
                return voiceSessionRoute.isUnifiedGateway
                    ? "Unified gateway primary path needs recovery. Local text fallback still works while the live transport is unfinished."
                    : "Voice session needs recovery. Tap recover or stop the session to reset it."
            case .inactive, .listening, .processing, .speaking:
                break
            }
        }

        switch voiceState {
        case .listening:
            return voiceSessionRoute.isUnifiedGateway
                ? "Unified gateway is the primary route for this session. The current iOS slice still uses local capture fallback while storing gateway-oriented session metadata."
                : "Listening live — speak naturally and Hermes will capture the turn."
        case .processing:
            return "Hermes is shaping your voice turn into the next action."
        case .autoSendPending:
            return "Your transcript is ready. Edit quickly or let Hermes send it."
        case .speaking:
            return "Hermes is replying out loud. Tap stop if you want to interrupt."
        case .idle:
            return "Talk, type, or open the operator hub for sessions, memory, and jobs."
        }
    }

    private var shouldSuppressSeedWelcomeBubble: Bool {
        messages.count <= 1 && messages.first?.isWelcomeSeedMessage == true
    }

    private func statusLabel(for presenceState: AssistantPresenceState) -> String {
        switch presenceState {
        case .idle:
            return "Present"
        case .listening:
            return "Listening"
        case .thinking:
            return "Thinking"
        case .speaking:
            return "Speaking"
        case .degraded:
            return "Attention needed"
        }
    }

    private func statusSymbol(for presenceState: AssistantPresenceState) -> String {
        switch presenceState {
        case .idle:
            return "sparkles"
        case .listening:
            return "waveform"
        case .thinking:
            return "brain"
        case .speaking:
            return "speaker.wave.2.fill"
        case .degraded:
            return "exclamationmark.triangle.fill"
        }
    }

    private func headline(for presenceState: AssistantPresenceState) -> String {
        switch presenceState {
        case .idle:
            if voiceSessionState == .awaitingNextTurn {
                return "Hermes is ready"
            }
            return "Hermes is here"
        case .listening:
            return "Hermes is listening"
        case .thinking:
            return "Hermes is thinking"
        case .speaking:
            return "Hermes is speaking"
        case .degraded:
            if voiceSessionState == .degraded {
                return "Hermes needs voice recovery"
            }
            return "Hermes needs attention"
        }
    }

    private func accentRole(for presenceState: AssistantPresenceState) -> AssistantAccentRole {
        switch presenceState {
        case .idle:
            return .calm
        case .listening:
            return .attentive
        case .thinking:
            return .focused
        case .speaking:
            return .vocal
        case .degraded:
            return .warning
        }
    }

    private func animationProfile(for presenceState: AssistantPresenceState) -> AssistantAnimationProfile {
        switch presenceState {
        case .idle:
            return .resting
        case .listening:
            return .alert
        case .thinking:
            return .focused
        case .speaking:
            return .rhythmic
        case .degraded:
            return .subdued
        }
    }

    private func subtitle(for presenceState: AssistantPresenceState) -> String {
        switch presenceState {
        case .listening:
            return "Speak naturally — I’ll turn your voice into the next action."
        case .thinking:
            return autoSendStatusText ?? "Working through your request with your current context."
        case .speaking:
            return "Replying out loud with the latest Hermes response."
        case .degraded:
            if voiceSessionState == .degraded {
                return errorText ?? "The voice session hit a problem. Recover to keep the conversation going."
            }
            return remoteDashboardErrorText ?? errorText ?? "Something needs reconnecting."
        case .idle:
            if voiceSessionState == .awaitingNextTurn {
                return "Voice session still active — ready for your next turn whenever you are."
            }
            if let summary = remoteDashboardSummary {
                if let leadSource = summary.topSources.first?.source, !leadSource.isEmpty {
                    return "Holding context from \(summary.totalSessions) Hermes sessions, with \(leadSource) most active lately."
                }
                return "Holding context from \(summary.totalSessions) Hermes sessions and ready for the next turn."
            }
            let localSessions = conversationSummaries.count
            return localSessions == 0
                ? "Voice-first, context-rich, and ready when you are."
                : "Remembering \(localSessions) phone session\(localSessions == 1 ? "" : "s") and ready for the next turn."
        }
    }

    private func speakTextWithPlaybackObserver(_ text: String, resumeListeningWith settings: RelaySettings? = nil) async {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            if voiceState == .speaking {
                voiceState = .idle
            }
            return
        }

        voiceState = .speaking
        if isVoiceSessionActive {
            voiceSessionState = .speaking
        }
        recordVoiceDebug("speaking.started", detail: body)
        VoiceHaptics.replyStarted()
        if activeUnifiedSpeechGatewaySession != nil {
            await requestGatewaySpeechPlayback(body, resumeListeningWith: settings)
            return
        }
        await startLocalSpeechPlayback(body, resumeListeningWith: settings)
    }

    private func assistantPrimaryAction() -> AssistantPrimaryAction {
        if preferredVoiceInteractionMode != .conversation && !isVoiceSessionActive {
            switch voiceState {
            case .listening:
                return AssistantPrimaryAction(
                    kind: .stopListening,
                    title: preferredVoiceInteractionMode == .dictate ? "Stop dictation" : "Stop command capture",
                    systemImage: "stop.circle.fill",
                    isEnabled: true
                )
            case .speaking:
                return AssistantPrimaryAction(
                    kind: .stopSpeaking,
                    title: "Stop speaking",
                    systemImage: "speaker.slash.fill",
                    isEnabled: true
                )
            case .processing, .autoSendPending:
                return AssistantPrimaryAction(
                    kind: .working,
                    title: "Working…",
                    systemImage: "hourglass.circle.fill",
                    isEnabled: false
                )
            case .idle:
                return AssistantPrimaryAction(
                    kind: .startListening,
                    title: preferredVoiceInteractionMode == .dictate ? "Quick dictate" : "Command draft",
                    systemImage: preferredVoiceInteractionMode == .dictate ? "mic.circle.fill" : "square.and.pencil",
                    isEnabled: true
                )
            }
        }

        switch voiceState {
        case .listening:
            return AssistantPrimaryAction(
                kind: .stopListening,
                title: isVoiceSessionActive ? "Stop voice session" : "Stop listening",
                systemImage: "stop.circle.fill",
                isEnabled: true
            )
        case .speaking:
            return AssistantPrimaryAction(
                kind: .stopSpeaking,
                title: isVoiceSessionActive ? "Interrupt / stop session" : "Stop speaking",
                systemImage: "speaker.slash.fill",
                isEnabled: true
            )
        case .processing, .autoSendPending:
            return AssistantPrimaryAction(
                kind: .working,
                title: "Working…",
                systemImage: "hourglass.circle.fill",
                isEnabled: false
            )
        case .idle:
            return AssistantPrimaryAction(
                kind: .startListening,
                title: voiceSessionResumeTitle,
                systemImage: "waveform.circle.fill",
                isEnabled: true
            )
        }
    }

    private var voiceSessionResumeTitle: String {
        guard isVoiceSessionActive else { return "Start voice session" }
        switch voiceSessionState {
        case .awaitingNextTurn:
            return "Resume voice session"
        case .degraded:
            return "Recover voice session"
        default:
            return "Start voice session"
        }
    }

    private let client: RelayServing
    private let voiceAssistant: VoiceAssistantHandling
    private let unifiedSpeechGatewayClient: UnifiedSpeechGatewayServing
    private let gatewayAudioPlayback: UnifiedSpeechGatewayAudioPlaybackHandling
    private let baseStorageKey = "HermesAssistant.chatMessages"
    private let favoriteRemoteSessionsKey = "HermesAssistant.favoriteRemoteSessions"
    private static let assistantStarterPrompts: [String] = [
        "Focus me for today",
        "Summarize recent work",
        "Plan the next app tranche",
        "Search recent iOS sessions",
    ]
    private let autoSendDelayNanoseconds: UInt64
    private let pendingPollDelayNanoseconds: UInt64
    private let voiceSessionInactivityTimeoutNanoseconds: UInt64
    private let gatewayPlaybackStartTimeoutNanoseconds: UInt64
    private let gatewayPlaybackCompletionTimeoutNanoseconds: UInt64
    private let gatewayTurnReadyGraceTimeoutNanoseconds: UInt64
    private let maxPendingPollAttempts: Int
    private let delay: @Sendable (UInt64) async -> Void
    private var autoSendTask: Task<Void, Never>?
    private var pendingPollTask: Task<Void, Never>?
    private var voiceSessionTimeoutTask: Task<Void, Never>?
    private var pendingGatewayPlaybackFallbackTask: Task<Void, Never>?
    private var gatewayAudioSendTask: Task<Void, Never>?
    private var activeConversationName: String?
    private var pendingDraftSpeechHandoff: HermesSpeechHandoff?
    private var pendingDraftSpeechTranscript: String?
    private var activeVoiceTurnCapture: VoiceTurnCapture?
    private var activeUnifiedSpeechGatewaySession: UnifiedSpeechGatewaySession?
    private var activeVoiceSessionSettings: RelaySettings?
    private var lastRelaySettings: RelaySettings?
    private var pendingGatewayPlaybackRequest: PendingGatewayPlaybackRequest?
    private var pendingGatewayPlaybackHasStarted = false
    private var pendingGatewayPlaybackReceivedChunk = false
    private var suppressGatewayPlaybackFallback = false
    private var interruptedPreviousReplyForNextTurn = false
    private var gatewayAudioChunkSequence = 0
    private var pendingAssistantRunIDs: [UUID: String] = [:]

    private var activeGatewayUsesLocalFallbackCapture: Bool {
        activeUnifiedSpeechGatewaySession?.usingLocalFallbackCapture ?? false
    }

    init() {
        self.client = RelayClient()
        self.voiceAssistant = AppVoiceAssistant()
        self.unifiedSpeechGatewayClient = UnifiedSpeechGatewayClient()
        self.gatewayAudioPlayback = UnifiedSpeechGatewayAudioPlaybackController()
        self.autoSendDelayNanoseconds = 1_000_000_000
        self.pendingPollDelayNanoseconds = 3_000_000_000
        self.voiceSessionInactivityTimeoutNanoseconds = 20_000_000_000
        self.gatewayPlaybackStartTimeoutNanoseconds = 1_500_000_000
        self.gatewayPlaybackCompletionTimeoutNanoseconds = 8_000_000_000
        self.gatewayTurnReadyGraceTimeoutNanoseconds = 350_000_000
        self.maxPendingPollAttempts = 64
        self.delay = { nanoseconds in
            try? await Task.sleep(nanoseconds: nanoseconds)
        }
        self.favoriteRemoteSessionIDs = UserDefaults.standard.stringArray(forKey: favoriteRemoteSessionsKey) ?? []
    }

    init(
        client: RelayServing,
        voiceAssistant: VoiceAssistantHandling,
        unifiedSpeechGatewayClient: UnifiedSpeechGatewayServing = UnifiedSpeechGatewayClient(),
        gatewayAudioPlayback: UnifiedSpeechGatewayAudioPlaybackHandling? = nil,
        autoSendDelayNanoseconds: UInt64,
        delay: @escaping @Sendable (UInt64) async -> Void,
        pendingPollDelayNanoseconds: UInt64 = 3_000_000_000,
        voiceSessionInactivityTimeoutNanoseconds: UInt64 = 20_000_000_000,
        gatewayPlaybackStartTimeoutNanoseconds: UInt64 = 1_500_000_000,
        gatewayPlaybackCompletionTimeoutNanoseconds: UInt64 = 8_000_000_000,
        gatewayTurnReadyGraceTimeoutNanoseconds: UInt64 = 350_000_000,
        maxPendingPollAttempts: Int = 20
    ) {
        self.client = client
        self.voiceAssistant = voiceAssistant
        self.unifiedSpeechGatewayClient = unifiedSpeechGatewayClient
        self.gatewayAudioPlayback = gatewayAudioPlayback ?? UnifiedSpeechGatewayAudioPlaybackController()
        self.autoSendDelayNanoseconds = autoSendDelayNanoseconds
        self.pendingPollDelayNanoseconds = pendingPollDelayNanoseconds
        self.voiceSessionInactivityTimeoutNanoseconds = voiceSessionInactivityTimeoutNanoseconds
        self.gatewayPlaybackStartTimeoutNanoseconds = gatewayPlaybackStartTimeoutNanoseconds
        self.gatewayPlaybackCompletionTimeoutNanoseconds = gatewayPlaybackCompletionTimeoutNanoseconds
        self.gatewayTurnReadyGraceTimeoutNanoseconds = gatewayTurnReadyGraceTimeoutNanoseconds
        self.maxPendingPollAttempts = maxPendingPollAttempts
        self.delay = delay
        self.favoriteRemoteSessionIDs = UserDefaults.standard.stringArray(forKey: favoriteRemoteSessionsKey) ?? []
    }

    private func resetVoiceLoopState() {
        cancelPendingAutoSend(resetStatus: false)
        pendingPollTask?.cancel()
        pendingPollTask = nil
        voiceSessionTimeoutTask?.cancel()
        voiceSessionTimeoutTask = nil
        gatewayAudioSendTask?.cancel()
        gatewayAudioSendTask = nil
        pendingGatewayPlaybackFallbackTask?.cancel()
        pendingGatewayPlaybackFallbackTask = nil
        stopGatewayAudioPlayback(suppressFallback: true)
        clearPendingDraftSpeechHandoff()
        activeVoiceTurnCapture = nil
        activeVoiceSessionSettings = nil
        interruptedPreviousReplyForNextTurn = false
        gatewayAudioChunkSequence = 0
        pendingAssistantRunIDs.removeAll()
        autoSendStatusText = nil
        voiceState = .idle
        voiceSessionState = .inactive
    }

    private func detachLiveVoiceWork(reason: String) {
        let hadGatewaySession = activeUnifiedSpeechGatewaySession != nil
        let hadVoiceSession = isVoiceSessionActive
        let shouldStopLocalAudio = hadVoiceSession || voiceState != .idle || autoSendTask != nil || pendingPollTask != nil
        resetVoiceLoopState()
        activeUnifiedSpeechGatewaySession = nil

        if hadGatewaySession || shouldStopLocalAudio {
            Task { @MainActor [weak self] in
                guard let self else { return }
                if hadGatewaySession {
                    await self.unifiedSpeechGatewayClient.stopSession(reason: reason)
                }
                await self.voiceAssistant.stopListening()
                await self.voiceAssistant.stopSpeaking()
            }
        }

        if hadGatewaySession || shouldStopLocalAudio {
            recordVoiceDebug("session.detached", detail: reason)
        }
    }

    private func enqueueGatewayAudioChunk(
        audioBase64: String,
        sequence: Int,
        sampleRateHz: Int,
        isSilent: Bool
    ) {
        let previousSendTask = gatewayAudioSendTask
        gatewayAudioSendTask = Task { [weak self] in
            if let previousSendTask {
                await previousSendTask.value
            }
            guard let self else { return }
            do {
                try await self.unifiedSpeechGatewayClient.sendAudioChunk(
                    audioBase64: audioBase64,
                    sequence: sequence,
                    sampleRateHz: sampleRateHz,
                    isSilent: isSilent
                )
            } catch {
                await MainActor.run {
                    self.recordVoiceDebug("gateway.audio.chunk.failed", detail: error.localizedDescription)
                }
            }
        }
        recordVoiceDebug("gateway.audio.chunk.sent", detail: "seq=\(sequence)\(isSilent ? ":silent" : "")")
    }

    func activateConversation(_ conversationName: String) {
        let normalized = normalizedConversationName(conversationName)
        guard activeConversationName != normalized else { return }

        persistCurrentConversationIfNeeded()
        detachLiveVoiceWork(reason: "conversation_switch")
        activeConversationName = normalized
        draft = ""
        messages = loadMessages(for: normalized)
        statusText = "Active session: \(normalized)"
        errorText = nil
        seedWelcomeIfNeeded()
        refreshConversationSummaries()
    }

    func startNewConversation(settings: RelaySettings) {
        syncVoiceInteractionMode(from: settings)
        persistCurrentConversationIfNeeded()
        let next = "ios-app-hermes-\(UUID().uuidString.prefix(8).lowercased())"
        settings.conversationName = next
        activateConversation(next)
        statusText = "Started a fresh app session."
    }

    func persistCurrentConversationForTests() {
        persistCurrentConversationIfNeeded()
    }

    func seedWelcomeIfNeeded() {
        guard messages.isEmpty else { return }
        messages = [
            ChatMessage(role: .assistant, text: "Hermes voice shell is ready. Point it at your Hermes API, tap the mic, or start chatting.")
        ]
        saveMessages()
    }

    func send(settings: RelaySettings) async {
        syncVoiceInteractionMode(from: settings)
        let pendingDraft = draft
        activateConversation(settings.conversationName)
        let text = pendingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }

        if settings.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errorText = "Set the Hermes gateway URL in Settings before sending chat messages."
            statusText = nil
            return
        }

        let request = RelayRunRequest(
            input: text,
            speechHandoff: pendingSpeechHandoff(forDraftText: text)
        )
        clearPendingDraftSpeechHandoff()
        activeVoiceTurnCapture = nil
        await sendPreparedRequest(request, settings: settings)
    }

    private func sendPreparedRequest(_ request: RelayRunRequest, settings: RelaySettings) async {
        let text = request.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isSending else { return }
        lastRelaySettings = settings

        cancelPendingAutoSend(resetStatus: false)
        await voiceAssistant.stopListening()
        draft = ""
        clearPendingDraftSpeechHandoff()
        errorText = nil
        autoSendStatusText = nil
        statusText = nil
        isSending = true
        statusText = "Waiting for Hermes…"
        if voiceState != .speaking {
            voiceState = .processing
        }
        if isVoiceSessionActive {
            voiceSessionState = .processing
        }
        messages.append(ChatMessage(role: .user, text: text, status: .sending))
        let assistantMessageID = UUID()
        messages.append(ChatMessage(id: assistantMessageID, role: .assistant, text: "", status: .pending))
        saveMessages()
        if let speechHandoff = request.speechHandoff {
            recordVoiceDebug(
                "hermes.send",
                detail: "\(speechHandoff.transcriptSource.rawValue):\(speechHandoff.turnID ?? "no-turn-id")"
            )
        } else {
            recordVoiceDebug("hermes.send", detail: "text_only")
        }

        do {
            var receivedAcceptedReply = false
            var streamedAssistantText = false

            let reply = try await client.streamReply(request: request, settings: settings) { [weak self] event in
                guard let self else { return }
                await MainActor.run {
                    guard let assistantIndex = self.messages.lastIndex(where: { $0.id == assistantMessageID }) else { return }

                    switch event {
                    case .started:
                        self.statusText = "Hermes is working…"
                    case .accepted(let body):
                        receivedAcceptedReply = true
                        self.messages[assistantIndex].text = body
                        self.messages[assistantIndex].status = .pending
                        self.statusText = "Hermes is still working. This reply will complete in the background if it runs long."
                        self.voiceState = .processing
                        if self.isVoiceSessionActive {
                            self.voiceSessionState = .processing
                        }
                    case .status(let message):
                        self.statusText = message
                    case .commentary(let text):
                        if !streamedAssistantText {
                            self.statusText = text
                        }
                    case .toolStarted(let name, let preview):
                        if let preview, !preview.isEmpty {
                            self.statusText = "Hermes is using \(name): \(preview)"
                        } else {
                            self.statusText = "Hermes is using \(name)…"
                        }
                    case .messageDelta(let delta):
                        if !streamedAssistantText {
                            self.messages[assistantIndex].text = delta
                        } else {
                            self.messages[assistantIndex].text += delta
                        }
                        streamedAssistantText = true
                        self.messages[assistantIndex].status = .pending
                        self.voiceState = .processing
                        if self.isVoiceSessionActive {
                            self.voiceSessionState = .processing
                        }
                    case .completed(let body):
                        self.messages[assistantIndex].text = body
                        self.messages[assistantIndex].status = .sent
                        self.statusText = "Reply received from Hermes."
                    }
                    self.saveMessages()
                }
            }
            if let lastUserIndex = messages.lastIndex(where: { $0.role == .user && $0.text == text && $0.status == .sending }) {
                messages[lastUserIndex].status = .sent
            }
            let body = reply.replyText ?? reply.fullText ?? ""
            let finalAssistantBody = messages.last(where: { $0.id == assistantMessageID })?.text ?? body
            if let runID = reply.runID, !runID.isEmpty {
                pendingAssistantRunIDs[assistantMessageID] = runID
            }

            if let assistantIndex = messages.lastIndex(where: { $0.id == assistantMessageID }) {
                if messages[assistantIndex].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !body.isEmpty {
                    messages[assistantIndex].text = body
                }
                if reply.status == "accepted" || receivedAcceptedReply {
                    messages[assistantIndex].status = .pending
                } else {
                    messages[assistantIndex].status = .sent
                    pendingAssistantRunIDs.removeValue(forKey: assistantMessageID)
                }
            }

            if reply.status == "accepted" || receivedAcceptedReply {
                statusText = "Hermes is still working. This reply will complete in the background if it runs long."
                voiceState = .processing
                if isVoiceSessionActive {
                    voiceSessionState = .processing
                    voiceSessionTimeoutTask?.cancel()
                    voiceSessionTimeoutTask = nil
                }
                await startPendingReplyPolling(settings: settings)
            } else {
                statusText = "Reply received from Hermes."
                if settings.autoSpeakReplies, !finalAssistantBody.isEmpty {
                    await speakTextWithPlaybackObserver(finalAssistantBody, resumeListeningWith: isVoiceSessionActive ? settings : nil)
                } else {
                    if isVoiceSessionActive {
                        voiceSessionState = .awaitingNextTurn
                        await beginListeningPass(settings: settings, sessionDriven: true)
                    } else {
                        voiceState = .idle
                    }
                }
            }
            saveMessages()
        } catch {
            errorText = error.localizedDescription
            recordVoiceDebug("hermes.send.failed", detail: error.localizedDescription)
            pendingAssistantRunIDs.removeValue(forKey: assistantMessageID)
            if let lastUserIndex = messages.lastIndex(where: { $0.role == .user && $0.text == text && $0.status == .sending }) {
                messages[lastUserIndex].status = .failed
                messages[lastUserIndex].errorDetail = error.localizedDescription
            } else {
                messages.append(ChatMessage(role: .system, text: "Error: \(error.localizedDescription)"))
            }
            if let assistantIndex = messages.lastIndex(where: { $0.id == assistantMessageID }) {
                let existingText = messages[assistantIndex].text.trimmingCharacters(in: .whitespacesAndNewlines)
                if existingText.isEmpty {
                    messages.remove(at: assistantIndex)
                } else {
                    messages[assistantIndex].status = .failed
                    messages[assistantIndex].errorDetail = error.localizedDescription
                }
            }
            voiceState = .idle
            if isVoiceSessionActive {
                voiceSessionState = .degraded
            }
            saveMessages()
        }

        isSending = false
    }

    func executeAssistantPrimaryAction(settings: RelaySettings) async {
        switch assistantPresentation.primaryAction.kind {
        case .stopListening:
            if settings.selectedVoiceInteractionMode != .conversation && !isVoiceSessionActive {
                if isListening {
                    await toggleListening(settings: settings)
                }
            } else {
                await stopVoiceSession()
            }
        case .stopSpeaking:
            await stopVoicePlayback()
        case .startListening:
            if settings.selectedVoiceInteractionMode != .conversation {
                await toggleListening(settings: settings)
            } else if isVoiceSessionActive {
                await beginListeningPass(settings: settings, sessionDriven: true)
            } else {
                await startVoiceSession(settings: settings)
            }
        case .working:
            return
        }
    }

    func handleAssistantPrimaryAction(settings: RelaySettings) async {
        await executeAssistantPrimaryAction(settings: settings)
    }

    func testRelay(settings: RelaySettings) async {
        activateConversation(settings.conversationName)
        guard !isTestingRelay else { return }
        isTestingRelay = true
        errorText = nil
        statusText = "Testing Hermes connection…"

        do {
            let health = try await client.healthCheck(settings: settings)
            let service = health.service ?? "Hermes"
            statusText = "Connection OK: \(service) is reporting status=\(health.status)."
        } catch {
            errorText = error.localizedDescription
            statusText = nil
        }

        isTestingRelay = false
    }

    func refreshRemoteDashboard(settings: RelaySettings) async {
        guard !isLoadingRemoteDashboard else { return }
        isLoadingRemoteDashboard = true
        remoteDashboardErrorText = nil

        let query = remoteSessionSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        async let summaryTask = capture { try await client.dashboardSummary(settings: settings) }
        async let sessionsTask = capture {
            try await client.recentSessions(
                settings: settings,
                limit: 20,
                source: selectedRemoteSourceFilter,
                query: query.isEmpty ? nil : query
            )
        }
        async let memoryTask = capture { try await client.memoryPayload(settings: settings) }
        async let jobsTask = capture { try await client.jobsPayload(settings: settings) }

        let summaryResult = await summaryTask
        let sessionsResult = await sessionsTask
        let memoryResult = await memoryTask
        let jobsResult = await jobsTask

        var sectionFailures: [String] = []
        var hasAnySuccess = false
        var summaryFailure: String?

        switch summaryResult {
        case .success(let summary):
            remoteDashboardSummary = summary
            hasAnySuccess = true
        case .failure(let error):
            remoteDashboardSummary = nil
            summaryFailure = error.localizedDescription
            sectionFailures.append(error.localizedDescription)
        }

        switch sessionsResult {
        case .success(let sessionsResponse):
            remoteSessions = sessionsResponse.sessions
            hasAnySuccess = true
        case .failure(let error):
            remoteSessions = []
            sectionFailures.append("Recent Hermes Sessions: \(error.localizedDescription)")
        }

        switch memoryResult {
        case .success(let memoryPayload):
            remoteMemoryPayload = memoryPayload
            hasAnySuccess = true
        case .failure(let error):
            remoteMemoryPayload = nil
            sectionFailures.append("Memory Snapshot: \(error.localizedDescription)")
        }

        switch jobsResult {
        case .success(let jobsPayload):
            remoteJobsPayload = jobsPayload
            hasAnySuccess = true
        case .failure(let error):
            remoteJobsPayload = nil
            sectionFailures.append("Cron Jobs: \(error.localizedDescription)")
        }

        let uniqueFailures = sectionFailures.reduce(into: [String]()) { partial, failure in
            if !partial.contains(failure) {
                partial.append(failure)
            }
        }

        if uniqueFailures.isEmpty {
            remoteDashboardErrorText = nil
            remoteDashboardLastUpdatedAt = Date()
        } else if hasAnySuccess {
            remoteDashboardErrorText = "Some dashboard sections failed to load: \(uniqueFailures.joined(separator: " • "))"
            remoteDashboardLastUpdatedAt = Date()
        } else {
            remoteDashboardErrorText = summaryFailure ?? (uniqueFailures.count == 1 ? uniqueFailures[0] : uniqueFailures.joined(separator: " • "))
            remoteDashboardLastUpdatedAt = nil
        }

        isLoadingRemoteDashboard = false
    }

    @discardableResult
    func loadRemoteSessionDetail(id: String, settings: RelaySettings) async throws -> HermesRemoteSessionDetail {
        guard !isLoadingRemoteSessionDetail else {
            if let selectedRemoteSession, selectedRemoteSession.session.id == id {
                return selectedRemoteSession
            }
            throw RelayError.serverError("Remote session detail is already loading.")
        }
        isLoadingRemoteSessionDetail = true
        remoteDashboardErrorText = nil
        do {
            let detail = try await client.sessionDetail(settings: settings, sessionID: id)
            selectedRemoteSession = detail
            isLoadingRemoteSessionDetail = false
            return detail
        } catch {
            remoteDashboardErrorText = error.localizedDescription
            isLoadingRemoteSessionDetail = false
            throw error
        }
    }

    func clearSelectedRemoteSession() {
        selectedRemoteSession = nil
    }

    func toggleFavoriteRemoteSession(id: String) {
        if let index = favoriteRemoteSessionIDs.firstIndex(of: id) {
            favoriteRemoteSessionIDs.remove(at: index)
        } else {
            favoriteRemoteSessionIDs.insert(id, at: 0)
        }
        UserDefaults.standard.set(favoriteRemoteSessionIDs, forKey: favoriteRemoteSessionsKey)
    }

    func isFavoriteRemoteSession(id: String) -> Bool {
        favoriteRemoteSessionIDs.contains(id)
    }

    func favoriteRemoteSessions(from sessions: [HermesRemoteSessionSummary]) -> [HermesRemoteSessionSummary] {
        sessions.filter { favoriteRemoteSessionIDs.contains($0.id) }
    }

    func nonFavoriteRemoteSessions(from sessions: [HermesRemoteSessionSummary]) -> [HermesRemoteSessionSummary] {
        sessions.filter { !favoriteRemoteSessionIDs.contains($0.id) }
    }

    func runChatSmokeTest(settings: RelaySettings) async {
        syncVoiceInteractionMode(from: settings)
        activateConversation(settings.conversationName)
        guard !isRunningSmokeTest else { return }
        guard !settings.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = "Set the Hermes gateway URL in Settings before running the end-to-end chat smoke test."
            statusText = nil
            return
        }

        isRunningSmokeTest = true
        errorText = nil
        statusText = "Running end-to-end chat smoke test…"

        let smokePrompt = "Reply with exactly: chat path ok"
        messages.append(ChatMessage(role: .system, text: "Running end-to-end smoke test…"))
        saveMessages()

        do {
            let reply = try await client.send(text: smokePrompt, settings: settings)
            let body = reply.replyText ?? reply.fullText ?? ""
            let normalizedBody = body
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard normalizedBody == "chat path ok" else {
                throw RelayError.serverError("Smoke test expected 'chat path ok' but received '\(body)'.")
            }
            messages.append(ChatMessage(role: .assistant, text: body))
            statusText = "End-to-end chat smoke test succeeded."
            if settings.autoSpeakReplies {
                await speakTextWithPlaybackObserver(body)
            }
            saveMessages()
        } catch {
            errorText = error.localizedDescription
            messages.append(ChatMessage(role: .system, text: "Smoke test failed: \(error.localizedDescription)"))
            saveMessages()
        }

        isRunningSmokeTest = false
        if voiceState != .speaking {
            voiceState = .idle
        }
    }

    func startVoiceSession(settings: RelaySettings) async {
        syncVoiceInteractionMode(from: settings)
        activateConversation(settings.conversationName)
        guard !isVoiceSessionActive else { return }
        activeVoiceSessionSettings = settings

        if voiceSessionRoute.isUnifiedGateway {
            await startUnifiedSpeechGatewaySessionIfNeeded(settings: settings)
        }

        voiceSessionState = .awaitingNextTurn
        statusText = activeUnifiedSpeechGatewaySession != nil
            ? (activeGatewayUsesLocalFallbackCapture
                ? "Voice session started with Unified Gateway live. Local capture fallback stays available during rollout."
                : "Voice session started with Unified Gateway live. Hermes is favoring gateway-native turn handling for this session.")
            : (voiceSessionRoute.isUnifiedGateway
                ? "Voice session started with Unified Gateway selected. Continuing with local voice fallback while the live transport recovers."
                : "Voice session started. Hermes will keep listening for the next turn.")
        recordVoiceDebug("session.started", detail: voiceSessionRoute.isUnifiedGateway ? "Unified Gateway primary route activated" : "Conversation voice session activated")
        VoiceHaptics.sessionStarted()
        resetVoiceSessionTimeout()
        await beginListeningPass(settings: settings, sessionDriven: true)
    }

    func stopVoiceSession() async {
        let hadGatewaySession = activeUnifiedSpeechGatewaySession != nil
        resetVoiceLoopState()
        activeUnifiedSpeechGatewaySession = nil
        if hadGatewaySession {
            await unifiedSpeechGatewayClient.stopSession(reason: "user_stop")
        }
        await voiceAssistant.stopListening()
        await voiceAssistant.stopSpeaking()
        statusText = "Voice session ended."
        recordVoiceDebug("session.stopped", detail: "Conversation voice session ended")
        VoiceHaptics.sessionStopped()
    }

    func toggleListening(settings: RelaySettings) async {
        syncVoiceInteractionMode(from: settings)
        activateConversation(settings.conversationName)
        if isListening {
            await voiceAssistant.stopListening()
            if autoSendStatusText != nil || voiceState == .processing || voiceState == .autoSendPending {
                return
            }
            if isVoiceSessionActive {
                voiceState = .idle
                voiceSessionState = .awaitingNextTurn
                statusText = "Voice session is waiting for the next turn."
            } else {
                voiceState = .idle
                statusText = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Voice capture stopped."
                    : "Voice transcript ready to edit or send."
            }
            return
        }

        await beginListeningPass(settings: settings, sessionDriven: isVoiceSessionActive)
    }

    private func beginListeningPass(settings: RelaySettings, sessionDriven: Bool) async {
        activeVoiceSessionSettings = settings
        cancelPendingAutoSend(resetStatus: false)
        errorText = nil
        autoSendStatusText = nil
        statusText = sessionDriven
            ? "Listening for the next turn…"
            : "Listening… Speak your prompt."
        voiceState = .listening
        if sessionDriven {
            voiceSessionState = .listening
            resetVoiceSessionTimeout()
        }
        recordVoiceDebug("listening.started", detail: sessionDriven ? "Listening for next conversational turn" : "Listening for one-shot capture")

        let gatewaySessionActive = activeUnifiedSpeechGatewaySession != nil
        let captureHandler: @MainActor (VoiceCaptureUpdate) -> Void = { [weak self] update in
            guard let self else { return }
            self.handleVoiceUpdate(update, settings: settings)
        }
        let deferredErrorHandler: @MainActor (Error) -> Void = { [weak self] error in
            guard let self else { return }
            self.errorText = error.localizedDescription
            self.statusText = nil
            self.voiceState = .idle
            if sessionDriven {
                self.voiceSessionState = .degraded
            }
            self.recordVoiceDebug("listening.failed.deferred", detail: error.localizedDescription)
            self.appendVoiceHistory(transcript: error.localizedDescription, interactionMode: self.preferredVoiceInteractionMode, outcome: .failed)
            VoiceHaptics.error()
        }
        var chunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?
        if gatewaySessionActive {
            chunkHandler = { [weak self] chunk in
                guard let self else { return }
                self.gatewayAudioChunkSequence = max(self.gatewayAudioChunkSequence, chunk.sequence)
                self.enqueueGatewayAudioChunk(
                    audioBase64: chunk.audioBase64,
                    sequence: chunk.sequence,
                    sampleRateHz: chunk.sampleRateHz,
                    isSilent: chunk.isSilent
                )
            }
        }

        do {
            try await voiceAssistant.startListening(
                eventHandler: captureHandler,
                audioChunkHandler: chunkHandler,
                errorHandler: deferredErrorHandler
            )
            if autoSendDelayNanoseconds == 0 {
                await autoSendTask?.value
            }
        } catch {
            errorText = error.localizedDescription
            statusText = nil
            voiceState = .idle
            if sessionDriven {
                voiceSessionState = .degraded
            }
            recordVoiceDebug("listening.failed", detail: error.localizedDescription)
            appendVoiceHistory(transcript: error.localizedDescription, interactionMode: preferredVoiceInteractionMode, outcome: .failed)
            VoiceHaptics.error()
        }
    }

    private func startUnifiedSpeechGatewaySessionIfNeeded(settings: RelaySettings) async {
        guard activeUnifiedSpeechGatewaySession == nil else { return }

        let gatewaySettings = settings.unifiedSpeechGatewaySettings
        guard gatewaySettings.isConfigured else {
            recordVoiceDebug("gateway.session.skipped", detail: "Unified Gateway route selected without a configured base URL")
            return
        }

        do {
            let session = try await unifiedSpeechGatewayClient.startSession(
                makeUnifiedSpeechGatewaySessionRequest(settings: settings),
                settings: gatewaySettings,
                onEvent: { [weak self] event in
                    Task { @MainActor [weak self] in
                        self?.handleUnifiedSpeechGatewayEvent(event)
                    }
                }
            )
            activeUnifiedSpeechGatewaySession = session
            statusText = session.usingLocalFallbackCapture
                ? "Unified Gateway websocket connected. Local capture fallback stays active for this slice."
                : "Unified Gateway websocket connected. Hermes is favoring gateway-native turn handling for this session."
            recordVoiceDebug("gateway.session.started", detail: session.voiceSessionID ?? "gateway-connected")
        } catch {
            activeUnifiedSpeechGatewaySession = nil
            statusText = "Unified Gateway connection failed. Continuing with local voice fallback."
            recordVoiceDebug("gateway.session.failed", detail: error.localizedDescription)
        }
    }

    private func applyUnifiedSpeechGatewayPhase(_ phase: UnifiedSpeechGatewayPhase, message: String?) {
        guard isVoiceSessionActive || activeUnifiedSpeechGatewaySession != nil else { return }

        switch phase {
        case .idle:
            voiceState = .idle
            if voiceSessionState != .degraded {
                voiceSessionState = .awaitingNextTurn
            }
        case .connecting, .listening, .capturing:
            voiceState = .listening
            voiceSessionState = .listening
            errorText = nil
        case .processing, .refining, .thinking, .debug:
            voiceState = .processing
            voiceSessionState = .processing
            errorText = nil
        case .speaking:
            voiceState = .speaking
            voiceSessionState = .speaking
            errorText = nil
        case .ready, .interrupted:
            voiceState = .idle
            voiceSessionState = .awaitingNextTurn
            errorText = nil
        case .recovering, .degraded:
            voiceState = .idle
            voiceSessionState = .degraded
            if let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorText = message
            }
        }
    }

    private func handleUnifiedSpeechGatewayEvent(_ event: UnifiedSpeechGatewayEvent) {
        switch event {
        case .sessionStarted(let session):
            activeUnifiedSpeechGatewaySession = session
            applyUnifiedSpeechGatewayPhase(session.phase, message: nil)
            recordVoiceDebug("gateway.session.started", detail: session.voiceSessionID ?? "gateway-connected")
        case .status(let phase, let message):
            applyUnifiedSpeechGatewayPhase(phase, message: message)
            if !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                statusText = message
            }
            recordVoiceDebug("gateway.status", detail: "\(phase.rawValue): \(message)")
        case .partialTranscript(let text):
            recordVoiceDebug("gateway.transcript.partial", detail: text)
        case .finalTranscript(let text, let source, let turnID):
            let capture = makeVoiceTurnCapture(
                transcript: text,
                interactionMode: isVoiceSessionActive ? .conversation : preferredVoiceInteractionMode,
                transcriptSourceOverride: source,
                voiceSessionIDOverride: activeUnifiedSpeechGatewaySession?.voiceSessionID,
                turnIDOverride: turnID
            )
            if shouldReplaceActiveVoiceTurnCapture(with: capture) {
                activeVoiceTurnCapture = capture
                recordVoiceDebug("gateway.transcript.final", detail: text)
            } else {
                recordVoiceDebug("gateway.transcript.final.ignored", detail: text)
            }
        case .turnReady(let turnID, let finalText, let vadTiming):
            if !finalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let capture = makeVoiceTurnCapture(
                    transcript: finalText,
                    interactionMode: isVoiceSessionActive ? .conversation : preferredVoiceInteractionMode,
                    transcriptSourceOverride: .gatewayRefined,
                    voiceSessionIDOverride: activeUnifiedSpeechGatewaySession?.voiceSessionID,
                    turnIDOverride: turnID,
                    vadTimingOverride: vadTiming
                )
                if shouldReplaceActiveVoiceTurnCapture(with: capture) {
                    activeVoiceTurnCapture = capture
                    if isVoiceSessionActive,
                       !activeGatewayUsesLocalFallbackCapture,
                       let settings = activeVoiceSessionSettings,
                       settings.autoSendVoiceAfterDictation {
                        scheduleAutoSend(for: capture, settings: settings)
                    }
                } else {
                    recordVoiceDebug("gateway.turn.ready.ignored", detail: turnID)
                }
            }
            recordVoiceDebug("gateway.turn.ready", detail: turnID)
        case .ttsStarted(let start):
            recordVoiceDebug("gateway.tts.started", detail: start.turnID ?? "no-turn-id")
            guard let request = pendingGatewayPlaybackRequest,
                  pendingGatewayPlaybackMatches(turnID: start.turnID),
                  !pendingGatewayPlaybackHasStarted else { break }
            pendingGatewayPlaybackHasStarted = true
            scheduleGatewayPlaybackFallback(
                timeoutNanoseconds: gatewayPlaybackCompletionTimeoutNanoseconds,
                detail: "awaiting gateway playback completion"
            )
            gatewayAudioPlayback.beginPlayback(start, observer: makeGatewayPlaybackObserver(for: request))
        case .ttsChunk(let chunk):
            recordVoiceDebug("gateway.tts.chunk", detail: "seq=\(chunk.sequence)")
            guard pendingGatewayPlaybackMatches(turnID: chunk.turnID),
                  pendingGatewayPlaybackHasStarted else { break }
            pendingGatewayPlaybackReceivedChunk = true
            scheduleGatewayPlaybackFallback(
                timeoutNanoseconds: gatewayPlaybackCompletionTimeoutNanoseconds,
                detail: "awaiting gateway playback completion"
            )
            gatewayAudioPlayback.consumeChunk(chunk)
        case .ttsEnded(let end):
            recordVoiceDebug("gateway.tts.ended", detail: end.turnID ?? "no-turn-id")
            guard pendingGatewayPlaybackMatches(turnID: end.turnID),
                  pendingGatewayPlaybackHasStarted else { break }
            pendingGatewayPlaybackFallbackTask?.cancel()
            pendingGatewayPlaybackFallbackTask = nil
            gatewayAudioPlayback.finishPlayback(end)
        case .interrupted(let turnID):
            voiceState = .idle
            if isVoiceSessionActive, voiceSessionState != .degraded {
                voiceSessionState = .awaitingNextTurn
            }
            recordVoiceDebug("gateway.interrupt.ack", detail: turnID ?? "interrupted")
        case .stopped(let reason):
            stopGatewayAudioPlayback(suppressFallback: true)
            activeUnifiedSpeechGatewaySession = nil
            activeVoiceSessionSettings = nil
            interruptedPreviousReplyForNextTurn = false
            activeVoiceTurnCapture = nil
            autoSendTask?.cancel()
            autoSendTask = nil
            autoSendStatusText = nil
            voiceSessionTimeoutTask?.cancel()
            voiceSessionTimeoutTask = nil
            voiceState = .idle
            if voiceSessionState != .inactive {
                voiceSessionState = .degraded
                errorText = reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Unified Gateway session stopped unexpectedly."
                    : "Unified Gateway session stopped: \(reason)"
                statusText = "Unified Gateway session stopped. Recover to reconnect or keep typing."
            }
            Task { @MainActor [weak self] in
                await self?.voiceAssistant.stopListening()
            }
            recordVoiceDebug("gateway.session.stopped", detail: reason)
        case .error(let code, let message, let recoverable):
            let isTransportDisconnected = code == "transport_disconnected"
            if !recoverable || isTransportDisconnected {
                stopGatewayAudioPlayback(suppressFallback: true)
                activeUnifiedSpeechGatewaySession = nil
                activeVoiceSessionSettings = nil
                activeVoiceTurnCapture = nil
                autoSendTask?.cancel()
                autoSendTask = nil
                autoSendStatusText = nil
            }
            if isVoiceSessionActive {
                voiceState = .idle
            }
            if recoverable && isVoiceSessionActive {
                statusText = "Unified Gateway needs recovery. Local voice fallback remains available."
            }
            let trimmedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedMessage.isEmpty {
                errorText = trimmedMessage
            }
            if (!recoverable || isTransportDisconnected) && isVoiceSessionActive {
                voiceSessionState = .degraded
            }
            recordVoiceDebug("gateway.error", detail: "\(code): \(message)")
        }
    }

    private func makeUnifiedSpeechGatewaySessionRequest(settings: RelaySettings) -> UnifiedSpeechGatewaySessionRequest {
        UnifiedSpeechGatewaySessionRequest(
            conversationID: normalizedConversationName(settings.conversationName),
            deviceID: currentDeviceIdentifier(),
            appVersion: currentAppVersion(),
            route: voiceSessionRoute,
            holdToTalkEnabled: settings.unifiedSpeechGatewaySettings.holdToTalkEnabled,
            debugVAD: settings.unifiedSpeechGatewaySettings.debugVAD,
            audioFormat: .voiceConversationDefault
        )
    }

    private func currentDeviceIdentifier() -> String? {
#if canImport(UIKit)
        return UIDevice.current.identifierForVendor?.uuidString
#else
        return nil
#endif
    }

    private func currentAppVersion() -> String? {
        let shortVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let buildVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        switch (shortVersion, buildVersion) {
        case let (.some(short), .some(build)) where !short.isEmpty && !build.isEmpty:
            return "\(short) (\(build))"
        case let (.some(short), _):
            return short
        case let (_, .some(build)):
            return build
        default:
            return nil
        }
    }

    func cancelPendingAutoSend() {
        cancelPendingAutoSend(resetStatus: true)
    }

    func useMessageAsDraft(_ message: ChatMessage) {
        cancelPendingAutoSend(resetStatus: false)
        draft = message.text
        clearPendingDraftSpeechHandoff()
        statusText = "Loaded message into the composer."
        errorText = nil
    }

    func retryMessage(id: UUID, settings: RelaySettings) async {
        activateConversation(settings.conversationName)
        guard let index = messages.firstIndex(where: { $0.id == id && $0.role == .user }) else { return }
        let text = messages[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard !settings.relayBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = "Set the Hermes gateway URL in Settings before retrying messages."
            return
        }

        messages[index].status = .sending
        messages[index].errorDetail = nil
        statusText = "Retrying message…"
        saveMessages()

        do {
            let reply = try await client.send(text: text, settings: settings)
            messages[index].status = .sent
            let body = reply.replyText ?? reply.fullText ?? ""
            messages.append(ChatMessage(role: .assistant, text: body))
            statusText = "Reply received from Hermes."
            if settings.autoSpeakReplies {
                await speakTextWithPlaybackObserver(body, resumeListeningWith: isVoiceSessionActive ? settings : nil)
            } else {
                if isVoiceSessionActive {
                    voiceSessionState = .awaitingNextTurn
                    await beginListeningPass(settings: settings, sessionDriven: true)
                } else {
                    voiceState = .idle
                }
            }
            saveMessages()
        } catch {
            messages[index].status = .failed
            messages[index].errorDetail = error.localizedDescription
            errorText = error.localizedDescription
            statusText = "Retry failed."
            voiceState = .idle
            saveMessages()
        }
    }

    func regenerateLastAssistantResponse(settings: RelaySettings) async {
        activateConversation(settings.conversationName)
        guard let lastUser = messages.last(where: { $0.role == .user }) else {
            errorText = "There is no user prompt available to regenerate yet."
            return
        }
        draft = lastUser.text
        statusText = "Regenerating Hermes reply…"
        await send(settings: settings)
    }

    func deleteMessage(id: UUID) {
        messages.removeAll { $0.id == id }
        pendingAssistantRunIDs.removeValue(forKey: id)
        statusText = "Deleted message from local history."
        errorText = nil
        saveMessages()
    }

    func speakLastAssistantReply() async {
        guard let lastReply = messages.last(where: { $0.role == .assistant })?.text,
              !lastReply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorText = "No Hermes reply is available to speak yet."
            return
        }

        errorText = nil
        statusText = "Speaking latest Hermes reply…"
        await speakTextWithPlaybackObserver(lastReply)
    }

    func speakMessage(_ message: ChatMessage) async {
        let body = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        errorText = nil
        statusText = "Speaking selected message…"
        await speakTextWithPlaybackObserver(body)
    }

    private func latestPendingAssistantRunID() -> String? {
        for message in messages.reversed() where message.role == .assistant && message.status == .pending {
            if let runID = pendingAssistantRunIDs[message.id], !runID.isEmpty {
                return runID
            }
        }
        return nil
    }

    func stopVoicePlayback() async {
        let shouldRemainInVoiceSession = isVoiceSessionActive
        let pendingRunID = latestPendingAssistantRunID()
        voiceState = .idle
        stopGatewayAudioPlayback(suppressFallback: true)
        if activeUnifiedSpeechGatewaySession != nil {
            await unifiedSpeechGatewayClient.interrupt()
        }
        if let settings = activeVoiceSessionSettings ?? lastRelaySettings,
           let runID = pendingRunID {
            do {
                _ = try await client.cancelRun(settings: settings, runID: runID)
                recordVoiceDebug("hermes.run.cancelled", detail: runID)
            } catch {
                recordVoiceDebug("hermes.run.cancel.failed", detail: error.localizedDescription)
            }
        }
        await voiceAssistant.stopSpeaking()
        if shouldRemainInVoiceSession {
            interruptedPreviousReplyForNextTurn = true
            voiceSessionState = .awaitingNextTurn
            statusText = pendingRunID != nil
                ? "Cancelled the pending Hermes reply. Hermes is ready for the next turn."
                : "Stopped speaking. Hermes is ready for the next turn."
            recordVoiceDebug("speaking.interrupted", detail: "Speech interrupted while voice session remained active")
        } else {
            statusText = pendingRunID != nil ? "Cancelled the pending Hermes reply." : "Stopped voice playback."
            recordVoiceDebug("speaking.stopped", detail: "Speech playback stopped")
        }
    }

    func clearHistory() {
        detachLiveVoiceWork(reason: "clear_history")
        messages.removeAll()
        if let storageKey = conversationStorageKey {
            UserDefaults.standard.removeObject(forKey: storageKey)
        }
        statusText = "Local chat history cleared for this app session."
        errorText = nil
        seedWelcomeIfNeeded()
        refreshConversationSummaries()
    }

    func deleteConversation(named conversationName: String, settings: RelaySettings) {
        let normalized = normalizedConversationName(conversationName)
        UserDefaults.standard.removeObject(forKey: conversationStorageKey(for: normalized))
        if activeConversationName == normalized {
            detachLiveVoiceWork(reason: "delete_conversation")
            activeConversationName = nil
            messages = []
            let fallback = conversationSummaries.first(where: { $0.name != normalized })?.name ?? "ios-app-hermes"
            settings.conversationName = fallback
            activateConversation(fallback)
        } else {
            refreshConversationSummaries()
        }
    }

    private func requestGatewaySpeechPlayback(_ text: String, resumeListeningWith settings: RelaySettings?) async {
        let request = PendingGatewayPlaybackRequest(
            text: text,
            turnID: activeVoiceTurnCapture?.turnID,
            resumeListeningSettings: settings
        )
        pendingGatewayPlaybackRequest = request
        pendingGatewayPlaybackHasStarted = false
        pendingGatewayPlaybackReceivedChunk = false

        do {
            try await unifiedSpeechGatewayClient.requestTTS(
                text: text,
                turnID: request.turnID,
                voiceProfile: "default"
            )
            recordVoiceDebug("gateway.tts.requested", detail: request.turnID ?? "no-turn-id")
            scheduleGatewayPlaybackFallback(
                timeoutNanoseconds: gatewayPlaybackStartTimeoutNanoseconds,
                detail: "awaiting gateway playback start"
            )
        } catch {
            clearPendingGatewayPlaybackState()
            recordVoiceDebug("gateway.tts.request.failed", detail: error.localizedDescription)
            await startLocalSpeechPlayback(text, resumeListeningWith: settings)
        }
    }

    private func startLocalSpeechPlayback(_ text: String, resumeListeningWith settings: RelaySettings?) async {
        await voiceAssistant.speak(text, playbackObserver: makeLocalPlaybackObserver(resumeListeningWith: settings))
    }

    private func makeLocalPlaybackObserver(resumeListeningWith settings: RelaySettings?) -> VoicePlaybackObserver {
        { [weak self] result in
            guard let self else { return }
            self.completeSpeechPlayback(result, resumeListeningWith: settings)
        }
    }

    private func makeGatewayPlaybackObserver(for request: PendingGatewayPlaybackRequest) -> VoicePlaybackObserver {
        { [weak self] result in
            guard let self else { return }
            self.pendingGatewayPlaybackFallbackTask?.cancel()
            self.pendingGatewayPlaybackFallbackTask = nil

            switch result {
            case .finished:
                self.clearPendingGatewayPlaybackState()
                self.completeSpeechPlayback(.finished, resumeListeningWith: request.resumeListeningSettings)
            case .cancelled:
                let wasFallbackSuppressed = self.suppressGatewayPlaybackFallback
                let hadGatewayChunk = self.pendingGatewayPlaybackReceivedChunk
                let shouldFallback = !wasFallbackSuppressed && !hadGatewayChunk
                self.suppressGatewayPlaybackFallback = false
                self.clearPendingGatewayPlaybackState()
                guard self.voiceState == .speaking else { return }
                guard !wasFallbackSuppressed else { return }
                if shouldFallback {
                    self.recordVoiceDebug("gateway.tts.fallback", detail: request.turnID ?? "local-fallback")
                    Task { @MainActor [weak self] in
                        await self?.startLocalSpeechPlayback(request.text, resumeListeningWith: request.resumeListeningSettings)
                    }
                } else {
                    self.recordVoiceDebug("gateway.tts.cancelled", detail: hadGatewayChunk ? "gateway-media-received" : (request.turnID ?? "cancelled"))
                    self.completeSpeechPlayback(.cancelled, resumeListeningWith: request.resumeListeningSettings)
                }
            }
        }
    }

    private func completeSpeechPlayback(_ result: VoicePlaybackResult, resumeListeningWith settings: RelaySettings?) {
        clearPendingGatewayPlaybackState()
        guard voiceState == .speaking else { return }
        voiceState = .idle

        switch result {
        case .finished:
            if let settings, isVoiceSessionActive {
                voiceSessionState = .awaitingNextTurn
                recordVoiceDebug("speaking.completed", detail: "Speech completed; resuming listening")
                Task { @MainActor in
                    await beginListeningPass(settings: settings, sessionDriven: true)
                }
            } else {
                voiceState = .idle
                if isVoiceSessionActive {
                    voiceSessionState = .awaitingNextTurn
                }
                recordVoiceDebug("speaking.completed", detail: "Speech completed")
            }
            VoiceHaptics.replyFinished()
        case .cancelled:
            if isVoiceSessionActive {
                voiceSessionState = .awaitingNextTurn
            }
            recordVoiceDebug("speaking.cancelled", detail: "Speech playback cancelled")
        }
    }

    private func scheduleGatewayPlaybackFallback(timeoutNanoseconds: UInt64, detail: String) {
        pendingGatewayPlaybackFallbackTask?.cancel()
        pendingGatewayPlaybackFallbackTask = Task { [weak self] in
            guard let self else { return }
            await self.delay(timeoutNanoseconds)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let request = self.pendingGatewayPlaybackRequest,
                      self.voiceState == .speaking else { return }
                let hadGatewayChunk = self.pendingGatewayPlaybackReceivedChunk
                self.clearPendingGatewayPlaybackState()
                guard !hadGatewayChunk else {
                    self.recordVoiceDebug("gateway.tts.cancelled", detail: detail)
                    self.completeSpeechPlayback(.cancelled, resumeListeningWith: request.resumeListeningSettings)
                    return
                }
                self.recordVoiceDebug("gateway.tts.fallback", detail: detail)
                Task { @MainActor [weak self] in
                    await self?.startLocalSpeechPlayback(request.text, resumeListeningWith: request.resumeListeningSettings)
                }
            }
        }
    }

    private func pendingGatewayPlaybackMatches(turnID: String?) -> Bool {
        guard let pendingGatewayPlaybackRequest else { return false }
        guard let pendingTurnID = pendingGatewayPlaybackRequest.turnID, !pendingTurnID.isEmpty else {
            return turnID?.isEmpty != false
        }
        guard let turnID, !turnID.isEmpty else { return false }
        return pendingTurnID == turnID
    }

    private func clearPendingGatewayPlaybackState() {
        pendingGatewayPlaybackFallbackTask?.cancel()
        pendingGatewayPlaybackFallbackTask = nil
        pendingGatewayPlaybackRequest = nil
        pendingGatewayPlaybackHasStarted = false
        pendingGatewayPlaybackReceivedChunk = false
    }

    private func stopGatewayAudioPlayback(suppressFallback: Bool) {
        if suppressFallback {
            suppressGatewayPlaybackFallback = true
        }
        clearPendingGatewayPlaybackState()
        gatewayAudioPlayback.stopPlayback()
        if suppressGatewayPlaybackFallback {
            suppressGatewayPlaybackFallback = false
        }
    }

    func refreshPendingReplies(settings: RelaySettings) async {
        let conversationName = normalizedConversationName(settings.conversationName)
        await refreshPendingReplyIfNeeded(settings: settings, conversationName: conversationName)
    }

    func resumePendingReplyPolling(settings: RelaySettings) async {
        guard messages.contains(where: { $0.role == .assistant && $0.status == .pending }) else { return }
        await startPendingReplyPolling(settings: settings)
    }

    private func handleVoiceUpdate(_ update: VoiceCaptureUpdate, settings: RelaySettings) {
        let gatewaySessionActive = activeUnifiedSpeechGatewaySession != nil
        if gatewaySessionActive && update.isFinal {
            gatewayAudioChunkSequence += 1
            enqueueGatewayAudioChunk(
                audioBase64: "",
                sequence: gatewayAudioChunkSequence,
                sampleRateHz: 16_000,
                isSilent: true
            )
        }

        if gatewaySessionActive && !activeGatewayUsesLocalFallbackCapture {
            if update.isFinal {
                voiceState = .processing
                if isVoiceSessionActive {
                    voiceSessionState = .processing
                }
                statusText = "Waiting for Unified Gateway to finalize the turn…"
                recordVoiceDebug("transcript.local.ignored", detail: update.transcript)
            } else {
                voiceState = .listening
                if isVoiceSessionActive {
                    voiceSessionState = .listening
                }
                recordVoiceDebug("transcript.local.partial.ignored", detail: update.transcript)
            }
            return
        }

        if update.isFinal {
            let interactionMode = isVoiceSessionActive ? VoiceInteractionMode.conversation : preferredVoiceInteractionMode
            let capture = makeVoiceTurnCapture(transcript: update.transcript, interactionMode: interactionMode)
            if shouldReplaceActiveVoiceTurnCapture(with: capture) {
                activeVoiceTurnCapture = capture
            } else {
                recordVoiceDebug("transcript.final.ignored", detail: update.transcript)
                return
            }

            voiceState = .processing
            statusText = "Voice transcript captured."
            if isVoiceSessionActive {
                voiceSessionState = .processing
            }
            recordVoiceDebug("transcript.final", detail: update.transcript)
            VoiceHaptics.transcriptCaptured()

            if !isVoiceSessionActive && preferredVoiceInteractionMode == .command {
                stageVoiceDraft(update.transcript, handoff: capture.hermesSpeechHandoff())
                voiceState = .idle
                autoSendStatusText = nil
                statusText = "Command draft captured. Edit it or send it when ready."
                recordVoiceDebug("command.captured", detail: update.transcript)
                appendVoiceHistory(transcript: update.transcript, interactionMode: .command, outcome: .commandDraft)
            } else if settings.autoSendVoiceAfterDictation {
                scheduleAutoSend(for: capture, settings: settings)
            } else {
                if isVoiceSessionActive {
                    voiceSessionState = .awaitingNextTurn
                    resetVoiceSessionTimeout()
                    appendVoiceHistory(transcript: update.transcript, interactionMode: .conversation, outcome: .conversationTurn)
                } else {
                    stageVoiceDraft(update.transcript, handoff: capture.hermesSpeechHandoff())
                    voiceState = .idle
                    appendVoiceHistory(transcript: update.transcript, interactionMode: .dictate, outcome: .draftReady)
                }
                autoSendStatusText = nil
                statusText = "Voice transcript ready to edit or send."
            }
        } else {
            if shouldMirrorLiveTranscriptIntoDraft {
                draft = update.transcript
            }
            voiceState = .listening
            if isVoiceSessionActive {
                voiceSessionState = .listening
                resetVoiceSessionTimeout()
            }
            autoSendStatusText = nil
            if !isVoiceSessionActive && preferredVoiceInteractionMode == .command {
                statusText = "Listening for a command draft… Tap again to stop when you are done."
            } else {
                statusText = "Listening… Tap the mic again to stop or wait for auto-send."
            }
            recordVoiceDebug("transcript.partial", detail: update.transcript)
        }
    }

    private func scheduleAutoSend(for capture: VoiceTurnCapture, settings: RelaySettings) {
        let cleaned = capture.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            voiceState = .idle
            autoSendStatusText = nil
            return
        }

        cancelPendingAutoSend(resetStatus: false)
        voiceState = .autoSendPending
        if isVoiceSessionActive {
            voiceSessionState = .processing
        }
        autoSendStatusText = "Auto-sending your voice message in 1 second…"
        statusText = "Review quickly or cancel if you want to edit before sending."
        recordVoiceDebug("autosend.scheduled", detail: cleaned)

        autoSendTask = Task { [weak self] in
            guard let self else { return }
            await self.delay(self.autoSendDelayNanoseconds)
            guard !Task.isCancelled else { return }
            await self.commitPendingAutoSend(settings: settings)
        }
    }

    private func commitPendingAutoSend(settings: RelaySettings) async {
        autoSendTask = nil
        autoSendStatusText = nil

        if shouldAwaitUnifiedGatewayTurnFinalization(for: activeVoiceTurnCapture) {
            statusText = "Waiting for Unified Gateway to finalize the turn…"
            recordVoiceDebug("gateway.turn.awaiting", detail: activeVoiceTurnCapture?.transcript ?? "pending-turn")
            await delay(gatewayTurnReadyGraceTimeoutNanoseconds)
            guard !Task.isCancelled else { return }
        }

        let pendingCapture = activeVoiceTurnCapture
        let pendingTranscript = pendingCapture?.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? draft.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !pendingTranscript.isEmpty else {
            if isVoiceSessionActive {
                voiceSessionState = .awaitingNextTurn
            } else {
                voiceState = .idle
            }
            return
        }

        voiceState = .processing
        if isVoiceSessionActive {
            voiceSessionState = .processing
        }
        statusText = "Sending voice message…"
        let interactionMode = isVoiceSessionActive ? VoiceInteractionMode.conversation : preferredVoiceInteractionMode
        let outcome: VoiceHistoryEntry.Outcome = isVoiceSessionActive ? .conversationTurn : .dictatedTurn
        appendVoiceHistory(transcript: pendingTranscript, interactionMode: interactionMode, outcome: outcome)
        recordVoiceDebug("autosend.committed", detail: pendingTranscript)
        let request = RelayRunRequest(input: pendingTranscript, speechHandoff: pendingCapture?.hermesSpeechHandoff())
        activeVoiceTurnCapture = nil
        await sendPreparedRequest(request, settings: settings)
    }

    private func shouldAwaitUnifiedGatewayTurnFinalization(for capture: VoiceTurnCapture?) -> Bool {
        guard activeUnifiedSpeechGatewaySession != nil,
              gatewayTurnReadyGraceTimeoutNanoseconds > 0,
              let capture else {
            return false
        }

        switch capture.transcriptSource {
        case .gatewayFast, .gatewayRefined:
            return false
        case .localNative, .localWhisper:
            return true
        }
    }

    private func startPendingReplyPolling(settings: RelaySettings) async {
        pendingPollTask?.cancel()
        let conversationName = settings.conversationName

        if pendingPollDelayNanoseconds == 0 {
            await runPendingReplyPolling(settings: settings, conversationName: conversationName)
            pendingPollTask = nil
            return
        }

        pendingPollTask = Task { [weak self] in
            guard let self else { return }
            await self.runPendingReplyPolling(settings: settings, conversationName: conversationName)
            self.pendingPollTask = nil
        }
    }

    private func runPendingReplyPolling(settings: RelaySettings, conversationName: String) async {
        for attempt in 0..<maxPendingPollAttempts {
            await delay(pendingPollDelayForAttempt(attempt))
            guard !Task.isCancelled else { return }
            await refreshPendingReplyIfNeeded(settings: settings, conversationName: conversationName)
            if !hasPendingAssistantReply {
                return
            }
        }
        statusText = "Hermes is still working. The pending reply will stay here, and you can refresh it manually anytime."
    }

    func pendingPollDelayForAttempt(_ attempt: Int) -> UInt64 {
        if pendingPollDelayNanoseconds == 0 {
            return 0
        }
        switch attempt {
        case 0..<20:
            return 3_000_000_000
        case 20..<44:
            return 10_000_000_000
        default:
            return 30_000_000_000
        }
    }

    private func refreshPendingReplyIfNeeded(settings: RelaySettings, conversationName: String) async {
        guard activeConversationName == normalizedConversationName(conversationName) else { return }
        guard let pendingIndex = messages.lastIndex(where: { $0.role == .assistant && $0.status == .pending }) else { return }
        let pendingMessageID = messages[pendingIndex].id

        do {
            let reply: RelayReply
            if let runID = pendingAssistantRunIDs[pendingMessageID], !runID.isEmpty {
                reply = try await client.runStatus(settings: settings, runID: runID)
            } else {
                reply = try await client.conversationStatus(settings: settings)
            }
            let body = reply.replyText ?? reply.fullText ?? ""
            switch reply.status {
            case "completed":
                messages[pendingIndex].status = .sent
                pendingAssistantRunIDs.removeValue(forKey: pendingMessageID)
                if !body.isEmpty {
                    messages[pendingIndex].text = body
                }
                statusText = "Background reply finished and synced into the app."
                if isVoiceSessionActive {
                    voiceSessionState = .awaitingNextTurn
                    await beginListeningPass(settings: settings, sessionDriven: true)
                } else {
                    voiceState = .idle
                }
                saveMessages()
            case "failed":
                messages[pendingIndex].status = .failed
                pendingAssistantRunIDs.removeValue(forKey: pendingMessageID)
                messages[pendingIndex].errorDetail = body.isEmpty ? "Background reply failed." : body
                statusText = "Background reply failed."
                voiceState = .idle
                if isVoiceSessionActive {
                    voiceSessionState = .degraded
                }
                saveMessages()
            default:
                break
            }
        } catch {
            // Keep the pending message visible; polling can retry on the next interval.
        }
    }

    private func cancelPendingAutoSend(resetStatus: Bool) {
        autoSendTask?.cancel()
        autoSendTask = nil
        autoSendStatusText = nil
        recordVoiceDebug("autosend.cancelled", detail: resetStatus ? "Cancelled and kept draft for editing" : "Cancelled pending auto-send")
        if resetStatus {
            statusText = "Voice draft kept in the composer for editing."
            if isVoiceSessionActive {
                voiceSessionState = .awaitingNextTurn
                resetVoiceSessionTimeout()
            } else {
                voiceState = .idle
            }
        }
    }

    private var shouldMirrorLiveTranscriptIntoDraft: Bool {
        !isVoiceSessionActive && !voiceSessionRoute.isUnifiedGateway
    }

    private func stageVoiceDraft(_ transcript: String, handoff: HermesSpeechHandoff?) {
        draft = transcript
        pendingDraftSpeechTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        pendingDraftSpeechHandoff = handoff
    }

    private func clearPendingDraftSpeechHandoff() {
        pendingDraftSpeechTranscript = nil
        pendingDraftSpeechHandoff = nil
    }

    private func pendingSpeechHandoff(forDraftText draftText: String) -> HermesSpeechHandoff? {
        let cleanedDraft = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedDraft.isEmpty else { return nil }
        guard let pendingDraftSpeechTranscript,
              pendingDraftSpeechTranscript == cleanedDraft else {
            return nil
        }
        return pendingDraftSpeechHandoff
    }

    private func makeVoiceTurnCapture(
        transcript: String,
        interactionMode: VoiceInteractionMode,
        transcriptSourceOverride: VoiceTranscriptSource? = nil,
        voiceSessionIDOverride: String? = nil,
        turnIDOverride: String? = nil,
        vadTimingOverride: VoiceVADTiming? = nil,
        sttModelFast: String? = nil,
        sttModelRefined: String? = nil
    ) -> VoiceTurnCapture {
        let cleanedTranscript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let transcriptSource = transcriptSourceOverride ?? currentTranscriptSource()
        let turnID = turnIDOverride ?? "ios-turn-\(UUID().uuidString.lowercased())"
        let speechMode: String

        switch interactionMode {
        case .conversation:
            speechMode = "voice_conversation"
        case .dictate:
            speechMode = "voice_dictation"
        case .command:
            speechMode = "voice_command"
        }

        let capture = VoiceTurnCapture(
            transcript: cleanedTranscript,
            fastTranscript: cleanedTranscript,
            transcriptSource: transcriptSource,
            route: voiceSessionRoute,
            interactionMode: interactionMode,
            speechMode: speechMode,
            voiceSessionID: voiceSessionIDOverride ?? activeUnifiedSpeechGatewaySession?.voiceSessionID,
            turnID: turnID,
            vadTiming: vadTimingOverride,
            interruptedPreviousReply: interruptedPreviousReplyForNextTurn,
            inputLatencyMS: nil,
            sttModelFast: sttModelFast,
            sttModelRefined: sttModelRefined
        )
        interruptedPreviousReplyForNextTurn = false
        return capture
    }

    private func currentTranscriptSource() -> VoiceTranscriptSource {
        let backendRawValue = UserDefaults.standard.string(forKey: RelaySettings.voiceInputBackendKey) ?? VoiceInputBackend.native.rawValue
        let backend = VoiceInputBackend(rawValue: backendRawValue) ?? .native
        return backend.transcriptSource
    }

    private func transcriptPriority(_ source: VoiceTranscriptSource) -> Int {
        switch source {
        case .gatewayRefined:
            return 4
        case .gatewayFast:
            return 3
        case .localWhisper:
            return 2
        case .localNative:
            return 1
        }
    }

    private func shouldReplaceActiveVoiceTurnCapture(with candidate: VoiceTurnCapture) -> Bool {
        guard let existing = activeVoiceTurnCapture else { return true }

        if let existingTurnID = existing.turnID,
           let candidateTurnID = candidate.turnID,
           !existingTurnID.isEmpty,
           !candidateTurnID.isEmpty,
           existingTurnID == candidateTurnID {
            return transcriptPriority(candidate.transcriptSource) >= transcriptPriority(existing.transcriptSource)
        }

        return transcriptPriority(candidate.transcriptSource) >= transcriptPriority(existing.transcriptSource)
    }

    private var conversationStorageKey: String? {
        guard let activeConversationName else { return nil }
        return conversationStorageKey(for: activeConversationName)
    }

    private func conversationStorageKey(for conversationName: String) -> String {
        "\(baseStorageKey).\(conversationName)"
    }

    private func capture<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
        do {
            return .success(try await operation())
        } catch {
            return .failure(error)
        }
    }

    private func recordVoiceDebug(_ phase: String, detail: String) {
        let normalizedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        voiceDebugEvents.append(.init(phase: phase, detail: normalizedDetail.isEmpty ? phase : normalizedDetail))
        if voiceDebugEvents.count > 60 {
            voiceDebugEvents.removeFirst(voiceDebugEvents.count - 60)
        }
    }

    func loadVoiceHistoryEntryIntoDraft(_ entry: VoiceHistoryEntry) {
        cancelPendingAutoSend(resetStatus: false)
        draft = entry.transcript
        clearPendingDraftSpeechHandoff()
        statusText = "Loaded voice capture into the composer."
        errorText = nil
    }

    func clearVoiceHistory() {
        voiceHistoryEntries.removeAll()
        statusText = "Cleared voice capture history."
    }

    func speakVoiceHistoryEntry(_ entry: VoiceHistoryEntry) async {
        let body = entry.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        errorText = nil
        statusText = "Replaying captured voice text…"
        await speakTextWithPlaybackObserver(body)
    }

    private func appendVoiceHistory(transcript: String, interactionMode: VoiceInteractionMode, outcome: VoiceHistoryEntry.Outcome) {
        let cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        voiceHistoryEntries.append(.init(transcript: cleaned, interactionMode: interactionMode, outcome: outcome))
        if voiceHistoryEntries.count > 30 {
            voiceHistoryEntries.removeFirst(voiceHistoryEntries.count - 30)
        }
    }

    private func resetVoiceSessionTimeout() {
        guard isVoiceSessionActive, voiceSessionInactivityTimeoutNanoseconds > 0 else { return }
        voiceSessionTimeoutTask?.cancel()
        voiceSessionTimeoutTask = Task { [weak self] in
            guard let self else { return }
            await self.delay(self.voiceSessionInactivityTimeoutNanoseconds)
            guard !Task.isCancelled else { return }
            await self.pauseVoiceSessionDueToInactivity()
        }
    }

    private func pauseVoiceSessionDueToInactivity() async {
        guard isVoiceSessionActive else { return }
        guard voiceState == .listening || voiceState == .idle else { return }
        await voiceAssistant.stopListening()
        voiceState = .idle
        voiceSessionState = .awaitingNextTurn
        statusText = "Voice session paused after inactivity. Tap to resume or stop the session."
        recordVoiceDebug("session.paused", detail: "Voice session paused after inactivity timeout")
    }

    private func normalizedConversationName(_ conversationName: String) -> String {
        let trimmed = conversationName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "ios-app-hermes" : trimmed
    }

    private func persistCurrentConversationIfNeeded() {
        guard activeConversationName != nil else { return }
        saveMessages()
    }

    private func loadMessages(for conversationName: String) -> [ChatMessage] {
        let storageKey = conversationStorageKey(for: conversationName)
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return [] }
        do {
            return try JSONDecoder().decode([ChatMessage].self, from: data)
        } catch {
            UserDefaults.standard.removeObject(forKey: storageKey)
            return []
        }
    }

    private func saveMessages() {
        guard let storageKey = conversationStorageKey else { return }
        do {
            let data = try JSONEncoder().encode(messages)
            UserDefaults.standard.set(data, forKey: storageKey)
            refreshConversationSummaries()
        } catch {
            errorText = "Failed to save local chat history."
        }
    }

    private func refreshConversationSummaries() {
        let defaults = UserDefaults.standard
        let summaries = defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(baseStorageKey + ".") }
            .compactMap { key -> ConversationSummary? in
                guard let data = defaults.data(forKey: key),
                      let decoded = try? JSONDecoder().decode([ChatMessage].self, from: data),
                      !decoded.isEmpty else { return nil }
                let name = String(key.dropFirst((baseStorageKey + ".").count))
                let lastMessage = decoded.last
                return ConversationSummary(
                    id: name,
                    name: name,
                    previewText: lastMessage?.text ?? "",
                    lastUpdated: lastMessage?.createdAt ?? .distantPast,
                    messageCount: decoded.count,
                    hasPendingReply: decoded.contains(where: { $0.role == .assistant && $0.status == .pending })
                )
            }
            .sorted { $0.lastUpdated > $1.lastUpdated }
        conversationSummaries = summaries
    }
}

#if canImport(UIKit)
private enum VoiceHaptics {
    static func sessionStarted() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func transcriptCaptured() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func replyStarted() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func replyFinished() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func sessionStopped() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
    }

    static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}
#else
private enum VoiceHaptics {
    static func sessionStarted() {}
    static func transcriptCaptured() {}
    static func replyStarted() {}
    static func replyFinished() {}
    static func sessionStopped() {}
    static func error() {}
}
#endif

private extension ChatMessage {
    var isWelcomeSeedMessage: Bool {
        role == .assistant && text.hasPrefix("Hermes voice shell is ready.")
    }
}
