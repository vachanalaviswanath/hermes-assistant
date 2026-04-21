import XCTest
@testable import HermesAssistant

@MainActor
final class DeskAssistantViewModelTests: XCTestCase {
    func testCompletedEventMarksViewModelDoneAndStoresSummary() {
        let viewModel = DeskAssistantViewModel()

        viewModel.handle(.completed(summary: "Smoke test passed", sessionID: "sess-main"))

        XCTAssertEqual(viewModel.statusLabel, "Done")
        XCTAssertEqual(viewModel.completionCardText, "Smoke test passed")
    }

    func testTranscriptEventStoresRecognizedSpeechForDeskMode() {
        let viewModel = DeskAssistantViewModel()

        viewModel.handle(.transcript(text: "run the smoke test", sessionID: "sess-main"))

        XCTAssertEqual(viewModel.transcriptPreviewText, "run the smoke test")
        XCTAssertEqual(viewModel.statusLabel, "Working")
    }

    func testProgressEventKeepsDeskModeSparseButLegible() {
        let viewModel = DeskAssistantViewModel()

        viewModel.handle(.progress(summary: "Checking the repo and running validation", sessionID: "sess-main"))

        XCTAssertEqual(viewModel.statusLabel, "Working")
        XCTAssertEqual(viewModel.liveSummaryText, "Checking the repo and running validation")
        XCTAssertNil(viewModel.transcriptPreviewText)
    }

    func testFinishVoiceTurnUsesBridgeStreamingPath() async {
        let bridgeClient = StubBridgeVoiceClient()
        let voiceAssistant = StubVoiceAssistant(chunks: [
            .init(audioBase64: "AAAA", sequence: 1, sampleRateHz: 16_000, isSilent: false)
        ])
        let viewModel = DeskAssistantViewModel(
            bridgeVoiceClient: bridgeClient,
            voiceAssistant: voiceAssistant
        )
        let baseURL = URL(string: "http://127.0.0.1:8766")!

        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")
        await viewModel.finishVoiceTurn()

        XCTAssertEqual(bridgeClient.startedSessionIDs, ["sess-main"])
        XCTAssertEqual(bridgeClient.sentAudioSequences, [1])
        XCTAssertEqual(bridgeClient.committedSessionIDs, ["sess-main"])
        XCTAssertEqual(viewModel.statusLabel, "Working")
    }

    func testFinishVoiceTurnWaitsForQueuedAudioChunksBeforeCommit() async {
        let bridgeClient = StubBridgeVoiceClient(
            delayNanosecondsPerChunk: [1: 80_000_000]
        )
        let voiceAssistant = StubVoiceAssistant(chunks: [
            .init(audioBase64: "AAAA", sequence: 1, sampleRateHz: 16_000, isSilent: false)
        ])
        let viewModel = DeskAssistantViewModel(
            bridgeVoiceClient: bridgeClient,
            voiceAssistant: voiceAssistant
        )
        let baseURL = URL(string: "http://127.0.0.1:8756")!

        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")
        await viewModel.finishVoiceTurn()
        try? await Task.sleep(nanoseconds: 120_000_000)

        XCTAssertEqual(
            bridgeClient.callOrder,
            ["start:sess-main", "chunk:1", "commit:sess-main"]
        )
    }

    func testFinishVoiceTurnShowsNeedsAttentionWhenBridgeNeverAcknowledgesTurn() async {
        let bridgeClient = StubBridgeVoiceClient()
        let voiceAssistant = StubVoiceAssistant(chunks: [
            .init(audioBase64: "AAAA", sequence: 1, sampleRateHz: 16_000, isSilent: false)
        ])
        let viewModel = DeskAssistantViewModel(
            bridgeVoiceClient: bridgeClient,
            voiceAssistant: voiceAssistant,
            serverAckTimeoutNanoseconds: 20_000_000
        )
        let baseURL = URL(string: "http://127.0.0.1:8756")!

        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")
        await viewModel.finishVoiceTurn()
        try? await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(viewModel.statusLabel, "Needs Attention")
        XCTAssertEqual(viewModel.liveSummaryText, "Hermes did not acknowledge the voice turn. Try again.")
        XCTAssertEqual(bridgeClient.endVoiceStreamCallCount, 1)
    }

    func testFinishVoiceTurnIgnoresLateVoiceAssistantStopErrors() async {
        let bridgeClient = StubBridgeVoiceClient()
        let voiceAssistant = StubVoiceAssistant(
            chunks: [.init(audioBase64: "AAAA", sequence: 1, sampleRateHz: 16_000, isSilent: false)],
            stopListeningError: TestVoiceError.cancelledAfterRelease
        )
        let viewModel = DeskAssistantViewModel(
            bridgeVoiceClient: bridgeClient,
            voiceAssistant: voiceAssistant
        )
        let baseURL = URL(string: "http://127.0.0.1:8756")!

        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")
        await viewModel.finishVoiceTurn()
        try? await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(viewModel.statusLabel, "Working")
        XCTAssertEqual(viewModel.liveSummaryText, "Sending your request to Hermes")
        XCTAssertEqual(bridgeClient.endVoiceStreamCallCount, 0)
    }

    func testReconcileConfigurationStateClearsMissingConfigurationError() {
        let viewModel = DeskAssistantViewModel()
        viewModel.showMissingConfiguration()

        viewModel.reconcileConfigurationState(
            pinnedSessionID: "sess-main",
            bridgeBaseURLText: "http://MacBook-Pro.local:8756"
        )

        XCTAssertEqual(viewModel.statusLabel, "Ready")
        XCTAssertNil(viewModel.liveSummaryText)
    }

    func testNeedsAttentionEventReplacesPreviousCompletionCard() {
        let viewModel = DeskAssistantViewModel()
        viewModel.handle(.completed(summary: "Build finished", sessionID: "sess-main"))

        viewModel.handle(.needsAttention(summary: "Pinned session unavailable", sessionID: "sess-main"))

        XCTAssertEqual(viewModel.statusLabel, "Needs Attention")
        XCTAssertEqual(viewModel.liveSummaryText, "Pinned session unavailable")
        XCTAssertNil(viewModel.completionCardText)
    }

    func testCompletedEventPreservesTranscriptPreview() {
        let viewModel = DeskAssistantViewModel()
        viewModel.handle(.transcript(text: "what is running on openplot", sessionID: "sess-main"))

        viewModel.handle(.completed(summary: "Here is what is running...", sessionID: "sess-main"))

        XCTAssertEqual(viewModel.statusLabel, "Done")
        XCTAssertEqual(viewModel.transcriptPreviewText, "what is running on openplot")
    }

    func testCompletedEventSpeaksReplyAndRecordsDeskTurnHistory() async {
        let bridgeClient = StubBridgeVoiceClient()
        let voiceAssistant = StubVoiceAssistant(chunks: [])
        let viewModel = DeskAssistantViewModel(
            bridgeVoiceClient: bridgeClient,
            voiceAssistant: voiceAssistant
        )

        viewModel.handle(.transcript(text: "what is running on openplot", sessionID: "sess-main"))
        viewModel.handle(.completed(summary: "OpenPlot currently has one active worker.", sessionID: "sess-main"))
        try? await Task.sleep(nanoseconds: 20_000_000)

        XCTAssertEqual(voiceAssistant.spokenTexts, ["OpenPlot currently has one active worker."])
        XCTAssertEqual(viewModel.turnHistory.count, 1)
        XCTAssertEqual(viewModel.turnHistory.first?.transcript, "what is running on openplot")
        XCTAssertEqual(viewModel.turnHistory.first?.response, "OpenPlot currently has one active worker.")
    }

    func testStartVoiceTurnWhileAwaitingReplyKeepsCurrentTurnAndShowsStatus() async {
        let bridgeClient = StubBridgeVoiceClient()
        let voiceAssistant = StubVoiceAssistant(chunks: [
            .init(audioBase64: "AAAA", sequence: 1, sampleRateHz: 16_000, isSilent: false)
        ])
        let viewModel = DeskAssistantViewModel(
            bridgeVoiceClient: bridgeClient,
            voiceAssistant: voiceAssistant
        )
        let baseURL = URL(string: "http://127.0.0.1:8756")!

        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")
        await viewModel.finishVoiceTurn()
        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")

        XCTAssertEqual(bridgeClient.startedSessionIDs, ["sess-main"])
        XCTAssertEqual(viewModel.statusLabel, "Working")
        XCTAssertEqual(viewModel.liveSummaryText, "Hermes is still replying to the previous turn.")
    }

    func testCompletedEventUnlocksDeskModeForNextTurn() async {
        let bridgeClient = StubBridgeVoiceClient()
        let voiceAssistant = StubVoiceAssistant(chunks: [
            .init(audioBase64: "AAAA", sequence: 1, sampleRateHz: 16_000, isSilent: false)
        ])
        let viewModel = DeskAssistantViewModel(
            bridgeVoiceClient: bridgeClient,
            voiceAssistant: voiceAssistant
        )
        let baseURL = URL(string: "http://127.0.0.1:8756")!

        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")
        await viewModel.finishVoiceTurn()
        viewModel.handle(.completed(summary: "Done", sessionID: "sess-main"))
        await viewModel.startVoiceTurn(baseURL: baseURL, sessionID: "sess-main")

        XCTAssertEqual(bridgeClient.startedSessionIDs, ["sess-main", "sess-main"])
    }
}

private final class StubBridgeVoiceClient: BridgeVoiceServing {
    private(set) var startedSessionIDs: [String] = []
    private(set) var sentAudioSequences: [Int] = []
    private(set) var committedSessionIDs: [String] = []
    private(set) var callOrder: [String] = []
    private(set) var endVoiceStreamCallCount = 0
    private let delayNanosecondsPerChunk: [Int: UInt64]

    init(delayNanosecondsPerChunk: [Int: UInt64] = [:]) {
        self.delayNanosecondsPerChunk = delayNanosecondsPerChunk
    }

    func startVoiceStream(
        sessionID: String,
        baseURL: URL,
        onEvent: @escaping @MainActor (BridgeAssistantEvent) -> Void
    ) async throws {
        startedSessionIDs.append(sessionID)
        callOrder.append("start:\(sessionID)")
    }

    func sendAudioChunk(_ chunk: VoiceAudioChunkUpdate, sessionID: String, baseURL: URL) async throws {
        if let delayNanoseconds = delayNanosecondsPerChunk[chunk.sequence] {
            try? await Task.sleep(nanoseconds: delayNanoseconds)
        }
        sentAudioSequences.append(chunk.sequence)
        callOrder.append("chunk:\(chunk.sequence)")
    }

    func commitAudio(sessionID: String, baseURL: URL) async throws {
        committedSessionIDs.append(sessionID)
        callOrder.append("commit:\(sessionID)")
    }

    func endVoiceStream() async {
        endVoiceStreamCallCount += 1
    }
}

private final class StubVoiceAssistant: VoiceAssistantHandling {
    let chunks: [VoiceAudioChunkUpdate]
    let stopListeningError: Error?
    private var errorHandler: (@MainActor (Error) -> Void)?
    private(set) var spokenTexts: [String] = []

    init(chunks: [VoiceAudioChunkUpdate], stopListeningError: Error? = nil) {
        self.chunks = chunks
        self.stopListeningError = stopListeningError
    }

    func startListening(
        eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void,
        audioChunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?,
        errorHandler: (@MainActor (Error) -> Void)?
    ) async throws {
        self.errorHandler = errorHandler
        for chunk in chunks {
            await audioChunkHandler?(chunk)
        }
    }

    func stopListening() async {
        if let stopListeningError, let errorHandler {
            await errorHandler(stopListeningError)
        }
    }
    func speak(_ text: String) async {
        spokenTexts.append(text)
    }
    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async {
        spokenTexts.append(text)
        await playbackObserver(.finished)
    }
    func stopSpeaking() async {}
}

private enum TestVoiceError: LocalizedError {
    case cancelledAfterRelease

    var errorDescription: String? {
        switch self {
        case .cancelledAfterRelease:
            return "Recognition stopped after release."
        }
    }
}
