import Combine
import Foundation
import OSLog

@MainActor
final class DeskAssistantViewModel: ObservableObject {
    struct DebugEvent: Identifiable, Equatable {
        let id = UUID()
        let phase: String
        let detail: String
        let timestamp: Date
    }

    struct TurnHistoryEntry: Identifiable, Equatable {
        let id = UUID()
        let transcript: String
        let response: String
        let timestamp: Date
    }

    static let missingConfigurationMessage = "Pin a desk session and set a valid bridge URL first."
    static let awaitingReplyMessage = "Hermes is still replying to the previous turn."

    private let logger = Logger(subsystem: "ai.hermes.assistant", category: "desk-assistant")
    private let bridgeVoiceClient: BridgeVoiceServing
    private let voiceAssistant: VoiceAssistantHandling
    private let serverAckTimeoutNanoseconds: UInt64

    @Published private(set) var statusLabel = "Ready"
    @Published private(set) var liveSummaryText: String?
    @Published private(set) var completionCardText: String?
    @Published private(set) var transcriptPreviewText: String?
    @Published private(set) var debugEvents: [DebugEvent] = []
    @Published private(set) var turnHistory: [TurnHistoryEntry] = []
    @Published private(set) var isAwaitingReply = false

    private var activeBridgeBaseURL: URL?
    private var activeBridgeSessionID: String?
    private var capturedAudioDuringTurn = false
    private var isVoiceTurnActive = false
    private var pendingAudioChunkTask: Task<Void, Never>?
    private var serverAckTimeoutTask: Task<Void, Never>?
    private var waitingForServerAck = false
    private var pendingTranscriptText: String?

    init(
        bridgeVoiceClient: BridgeVoiceServing,
        voiceAssistant: VoiceAssistantHandling,
        serverAckTimeoutNanoseconds: UInt64 = 12_000_000_000
    ) {
        self.bridgeVoiceClient = bridgeVoiceClient
        self.voiceAssistant = voiceAssistant
        self.serverAckTimeoutNanoseconds = serverAckTimeoutNanoseconds
    }

    deinit {
        pendingAudioChunkTask?.cancel()
        serverAckTimeoutTask?.cancel()
    }

    convenience init() {
        self.init(
            bridgeVoiceClient: BridgeClient(),
            voiceAssistant: NativeSpeechVoiceAssistant()
        )
    }

    func handle(_ event: BridgeAssistantEvent) {
        cancelServerAckTimeout()
        switch event {
        case let .progress(summary, _):
            recordDebug("bridge.progress", detail: summary)
            statusLabel = "Working"
            liveSummaryText = summary
            completionCardText = nil
        case let .transcript(text, _):
            recordDebug("bridge.transcript", detail: text)
            statusLabel = "Working"
            liveSummaryText = "Sending your request to Hermes"
            completionCardText = nil
            transcriptPreviewText = text
            pendingTranscriptText = text
        case let .completed(summary, _):
            recordDebug("bridge.completed", detail: summary)
            isAwaitingReply = false
            statusLabel = "Done"
            liveSummaryText = nil
            completionCardText = summary
            appendTurnHistoryIfPossible(response: summary)
            Task { [weak self] in
                guard let self else { return }
                await self.voiceAssistant.speak(summary)
            }
        case let .needsAttention(summary, _):
            recordDebug("bridge.needs_attention", detail: summary)
            isAwaitingReply = false
            statusLabel = "Needs Attention"
            liveSummaryText = summary
            completionCardText = nil
            Task { [weak self] in
                await self?.bridgeVoiceClient.endVoiceStream()
            }
        }
    }

    func startVoiceTurn(baseURL: URL, sessionID: String) async {
        guard !isVoiceTurnActive else { return }
        guard !isAwaitingReply else {
            recordDebug("turn.rejected.awaiting_reply", detail: Self.awaitingReplyMessage)
            statusLabel = "Working"
            liveSummaryText = Self.awaitingReplyMessage
            return
        }

        recordDebug("turn.start", detail: "\(sessionID) @ \(baseURL.absoluteString)")
        logger.info("Starting voice turn for session \(sessionID, privacy: .public) against \(baseURL.absoluteString, privacy: .public)")
        cancelServerAckTimeout()
        pendingAudioChunkTask = nil
        statusLabel = "Listening"
        liveSummaryText = nil
        completionCardText = nil
        transcriptPreviewText = nil
        capturedAudioDuringTurn = false
        pendingTranscriptText = nil
        isVoiceTurnActive = true
        activeBridgeBaseURL = baseURL
        activeBridgeSessionID = sessionID

        do {
            try await bridgeVoiceClient.startVoiceStream(
                sessionID: sessionID,
                baseURL: baseURL,
                onEvent: { [weak self] event in
                    self?.handle(event)
                }
            )

            try await voiceAssistant.startListening(
                eventHandler: { _ in },
                audioChunkHandler: { [weak self] chunk in
                    guard let self else { return }
                    self.capturedAudioDuringTurn = true
                    self.enqueueAudioChunkSend(chunk, sessionID: sessionID, baseURL: baseURL)
                },
                errorHandler: { [weak self] error in
                    guard let self else { return }
                    guard self.isVoiceTurnActive else {
                        self.recordDebug("voice.error.ignored", detail: error.localizedDescription)
                        self.logger.info("Ignoring late voice assistant error after release: \(error.localizedDescription, privacy: .public)")
                        return
                    }
                    self.showNeedsAttention(error.localizedDescription)
                }
            )
        } catch {
            recordDebug("turn.setup_failed", detail: error.localizedDescription)
            logger.error("Voice turn setup failed: \(error.localizedDescription, privacy: .public)")
            await bridgeVoiceClient.endVoiceStream()
            showNeedsAttention(error.localizedDescription)
        }
    }

    func finishVoiceTurn() async {
        guard isVoiceTurnActive else { return }
        isVoiceTurnActive = false

        recordDebug("turn.finish_requested", detail: capturedAudioDuringTurn ? "captured-audio" : "no-audio")
        await voiceAssistant.stopListening()
        await pendingAudioChunkTask?.value
        pendingAudioChunkTask = nil

        guard let activeBridgeBaseURL, let activeBridgeSessionID else {
            showNeedsAttention("Bridge voice session is not configured.")
            return
        }

        defer {
            self.activeBridgeBaseURL = nil
            self.activeBridgeSessionID = nil
            self.capturedAudioDuringTurn = false
        }

        guard capturedAudioDuringTurn else {
            recordDebug("turn.cancelled", detail: "No audio captured")
            statusLabel = "Ready"
            liveSummaryText = nil
            transcriptPreviewText = nil
            pendingTranscriptText = nil
            await bridgeVoiceClient.endVoiceStream()
            return
        }

        do {
            try await bridgeVoiceClient.commitAudio(sessionID: activeBridgeSessionID, baseURL: activeBridgeBaseURL)
            recordDebug("turn.committed", detail: activeBridgeSessionID)
            logger.info("Committed audio for session \(activeBridgeSessionID, privacy: .public)")
            isAwaitingReply = true
            statusLabel = "Working"
            liveSummaryText = "Sending your request to Hermes"
            transcriptPreviewText = nil
            scheduleServerAckTimeout()
        } catch {
            recordDebug("turn.commit_failed", detail: error.localizedDescription)
            logger.error("Audio commit failed: \(error.localizedDescription, privacy: .public)")
            await bridgeVoiceClient.endVoiceStream()
            showNeedsAttention(error.localizedDescription)
        }
    }

    func showMissingConfiguration() {
        showNeedsAttention(Self.missingConfigurationMessage)
    }

    func reconcileConfigurationState(pinnedSessionID: String?, bridgeBaseURLText: String) {
        let normalizedBridgeURL = bridgeBaseURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard pinnedSessionID != nil,
              !normalizedBridgeURL.isEmpty,
              URL(string: normalizedBridgeURL) != nil,
              statusLabel == "Needs Attention",
              liveSummaryText == Self.missingConfigurationMessage else {
            return
        }

        recordDebug("turn.recovered", detail: "Desk configuration became valid again")
        isAwaitingReply = false
        statusLabel = "Ready"
        liveSummaryText = nil
        completionCardText = nil
        transcriptPreviewText = nil
    }

    func showNeedsAttention(_ message: String) {
        recordDebug("turn.needs_attention", detail: message)
        logger.error("Desk assistant needs attention: \(message, privacy: .public)")
        cancelServerAckTimeout()
        statusLabel = "Needs Attention"
        liveSummaryText = message
        completionCardText = nil
        transcriptPreviewText = nil
        isVoiceTurnActive = false
        isAwaitingReply = false
        capturedAudioDuringTurn = false
        pendingTranscriptText = nil
        activeBridgeBaseURL = nil
        activeBridgeSessionID = nil
        pendingAudioChunkTask = nil
        Task { [weak self] in
            await self?.bridgeVoiceClient.endVoiceStream()
        }
    }

    private func enqueueAudioChunkSend(_ chunk: VoiceAudioChunkUpdate, sessionID: String, baseURL: URL) {
        let previousTask = pendingAudioChunkTask
        pendingAudioChunkTask = Task { @MainActor [weak self] in
            await previousTask?.value
            guard let self else { return }
            do {
                try await self.bridgeVoiceClient.sendAudioChunk(chunk, sessionID: sessionID, baseURL: baseURL)
            } catch {
                self.recordDebug("audio.chunk_failed", detail: "seq=\(chunk.sequence) \(error.localizedDescription)")
                self.logger.error("Audio chunk send failed for sequence \(chunk.sequence): \(error.localizedDescription, privacy: .public)")
                self.showNeedsAttention(error.localizedDescription)
            }
        }
    }

    private func scheduleServerAckTimeout() {
        cancelServerAckTimeout()
        waitingForServerAck = true
        serverAckTimeoutTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(nanoseconds: self.serverAckTimeoutNanoseconds)
            guard self.waitingForServerAck else { return }
            self.recordDebug("turn.timeout", detail: "Bridge ack timeout")
            self.logger.error("Timed out waiting for bridge acknowledgment")
            self.showNeedsAttention("Hermes did not acknowledge the voice turn. Try again.")
        }
    }

    private func cancelServerAckTimeout() {
        waitingForServerAck = false
        serverAckTimeoutTask?.cancel()
        serverAckTimeoutTask = nil
    }

    private func recordDebug(_ phase: String, detail: String) {
        let normalizedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        debugEvents.append(
            DebugEvent(
                phase: phase,
                detail: normalizedDetail.isEmpty ? phase : normalizedDetail,
                timestamp: Date()
            )
        )
        if debugEvents.count > 80 {
            debugEvents.removeFirst(debugEvents.count - 80)
        }
    }

    private func appendTurnHistoryIfPossible(response: String) {
        let transcript = pendingTranscriptText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalizedResponse = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedResponse.isEmpty else { return }

        turnHistory.append(
            TurnHistoryEntry(
                transcript: transcript,
                response: normalizedResponse,
                timestamp: Date()
            )
        )
        if turnHistory.count > 30 {
            turnHistory.removeFirst(turnHistory.count - 30)
        }
        pendingTranscriptText = nil
    }
}
