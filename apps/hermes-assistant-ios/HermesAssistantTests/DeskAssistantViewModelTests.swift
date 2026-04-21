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

    func testNeedsAttentionEventReplacesPreviousCompletionCard() {
        let viewModel = DeskAssistantViewModel()
        viewModel.handle(.completed(summary: "Build finished", sessionID: "sess-main"))

        viewModel.handle(.needsAttention(summary: "Pinned session unavailable", sessionID: "sess-main"))

        XCTAssertEqual(viewModel.statusLabel, "Needs Attention")
        XCTAssertEqual(viewModel.liveSummaryText, "Pinned session unavailable")
        XCTAssertNil(viewModel.completionCardText)
    }
}

private final class StubBridgeVoiceClient: BridgeVoiceServing {
    private(set) var startedSessionIDs: [String] = []
    private(set) var sentAudioSequences: [Int] = []
    private(set) var committedSessionIDs: [String] = []

    func startVoiceStream(
        sessionID: String,
        baseURL: URL,
        onEvent: @escaping @MainActor (BridgeAssistantEvent) -> Void
    ) async throws {
        startedSessionIDs.append(sessionID)
    }

    func sendAudioChunk(_ chunk: VoiceAudioChunkUpdate, sessionID: String, baseURL: URL) async throws {
        sentAudioSequences.append(chunk.sequence)
    }

    func commitAudio(sessionID: String, baseURL: URL) async throws {
        committedSessionIDs.append(sessionID)
    }

    func endVoiceStream() async {}
}

private final class StubVoiceAssistant: VoiceAssistantHandling {
    let chunks: [VoiceAudioChunkUpdate]

    init(chunks: [VoiceAudioChunkUpdate]) {
        self.chunks = chunks
    }

    func startListening(
        eventHandler: @escaping @MainActor (VoiceCaptureUpdate) -> Void,
        audioChunkHandler: (@MainActor (VoiceAudioChunkUpdate) -> Void)?,
        errorHandler: (@MainActor (Error) -> Void)?
    ) async throws {
        for chunk in chunks {
            await audioChunkHandler?(chunk)
        }
    }

    func stopListening() async {}
    func speak(_ text: String) async {}
    func speak(_ text: String, playbackObserver: @escaping VoicePlaybackObserver) async {
        await playbackObserver(.finished)
    }
    func stopSpeaking() async {}
}
