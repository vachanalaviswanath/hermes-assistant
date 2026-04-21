import Combine
import Foundation

@MainActor
final class DeskAssistantViewModel: ObservableObject {
    private let bridgeVoiceClient: BridgeVoiceServing
    private let voiceAssistant: VoiceAssistantHandling

    @Published private(set) var statusLabel = "Ready"
    @Published private(set) var liveSummaryText: String?
    @Published private(set) var completionCardText: String?
    @Published private(set) var transcriptPreviewText: String?

    private var activeBridgeBaseURL: URL?
    private var activeBridgeSessionID: String?
    private var capturedAudioDuringTurn = false
    private var isVoiceTurnActive = false

    init(bridgeVoiceClient: BridgeVoiceServing, voiceAssistant: VoiceAssistantHandling) {
        self.bridgeVoiceClient = bridgeVoiceClient
        self.voiceAssistant = voiceAssistant
    }

    convenience init() {
        self.init(
            bridgeVoiceClient: BridgeClient(),
            voiceAssistant: NativeSpeechVoiceAssistant()
        )
    }

    func handle(_ event: BridgeAssistantEvent) {
        switch event {
        case let .progress(summary, _):
            statusLabel = "Working"
            liveSummaryText = summary
            completionCardText = nil
            transcriptPreviewText = nil
        case let .completed(summary, _):
            statusLabel = "Done"
            liveSummaryText = nil
            completionCardText = summary
            transcriptPreviewText = nil
        case let .needsAttention(summary, _):
            statusLabel = "Needs Attention"
            liveSummaryText = summary
            completionCardText = nil
            transcriptPreviewText = nil
        }
    }

    func startVoiceTurn(baseURL: URL, sessionID: String) async {
        guard !isVoiceTurnActive else { return }

        statusLabel = "Listening"
        liveSummaryText = nil
        completionCardText = nil
        transcriptPreviewText = nil
        capturedAudioDuringTurn = false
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
                    Task {
                        try? await self.bridgeVoiceClient.sendAudioChunk(chunk, sessionID: sessionID, baseURL: baseURL)
                    }
                },
                errorHandler: { [weak self] error in
                    self?.showNeedsAttention(error.localizedDescription)
                }
            )
        } catch {
            await bridgeVoiceClient.endVoiceStream()
            showNeedsAttention(error.localizedDescription)
        }
    }

    func finishVoiceTurn() async {
        guard isVoiceTurnActive else { return }
        isVoiceTurnActive = false

        await voiceAssistant.stopListening()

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
            statusLabel = "Ready"
            liveSummaryText = nil
            transcriptPreviewText = nil
            await bridgeVoiceClient.endVoiceStream()
            return
        }

        do {
            try await bridgeVoiceClient.commitAudio(sessionID: activeBridgeSessionID, baseURL: activeBridgeBaseURL)
            statusLabel = "Working"
            liveSummaryText = "Sending your request to Hermes"
            transcriptPreviewText = nil
        } catch {
            await bridgeVoiceClient.endVoiceStream()
            showNeedsAttention(error.localizedDescription)
        }
    }

    func showNeedsAttention(_ message: String) {
        statusLabel = "Needs Attention"
        liveSummaryText = message
        completionCardText = nil
        transcriptPreviewText = nil
        isVoiceTurnActive = false
        capturedAudioDuringTurn = false
        activeBridgeBaseURL = nil
        activeBridgeSessionID = nil
    }
}
