import AVFoundation
import Foundation

enum UnifiedSpeechGatewayPhase: String, Equatable {
    case idle
    case connecting
    case ready
    case listening
    case capturing
    case processing
    case refining
    case thinking
    case speaking
    case interrupted
    case debug
    case recovering
    case degraded
}

struct UnifiedSpeechGatewayAudioFormat: Equatable {
    let codec: String
    let sampleRateHz: Int
    let channels: Int
    let frameMS: Int

    static let voiceConversationDefault = UnifiedSpeechGatewayAudioFormat(
        codec: "pcm16",
        sampleRateHz: 16_000,
        channels: 1,
        frameMS: 20
    )
}

struct UnifiedSpeechGatewaySessionRequest: Equatable {
    let conversationID: String
    let deviceID: String?
    let appVersion: String?
    let route: VoiceSessionRoute
    let holdToTalkEnabled: Bool
    let debugVAD: Bool
    let audioFormat: UnifiedSpeechGatewayAudioFormat
}

struct UnifiedSpeechGatewaySession: Equatable {
    let route: VoiceSessionRoute
    let phase: UnifiedSpeechGatewayPhase
    let voiceSessionID: String?
    let conversationID: String
    let gatewayBaseURL: String
    let usingLocalFallbackCapture: Bool
}

struct UnifiedSpeechGatewayTTSStart: Equatable {
    let turnID: String?
    let voiceProfile: String
    let audioFormat: UnifiedSpeechGatewayAudioFormat
    let container: String?
    let mimeType: String?
    let placeholder: Bool
}

struct UnifiedSpeechGatewayTTSChunk: Equatable {
    let turnID: String?
    let sequence: Int
    let audioData: Data
    let container: String?
    let mimeType: String?
    let durationMS: Int?
    let placeholder: Bool

    var placeholderText: String? {
        guard placeholder else { return nil }
        return String(data: audioData, encoding: .utf8)
    }
}

struct UnifiedSpeechGatewayTTSEnd: Equatable {
    let turnID: String?
    let durationMS: Int
    let placeholder: Bool
}

enum UnifiedSpeechGatewayEvent: Equatable {
    case sessionStarted(UnifiedSpeechGatewaySession)
    case status(phase: UnifiedSpeechGatewayPhase, message: String)
    case partialTranscript(String)
    case finalTranscript(text: String, source: VoiceTranscriptSource, turnID: String?)
    case turnReady(turnID: String, finalText: String, vadTiming: VoiceVADTiming?)
    case ttsStarted(UnifiedSpeechGatewayTTSStart)
    case ttsChunk(UnifiedSpeechGatewayTTSChunk)
    case ttsEnded(UnifiedSpeechGatewayTTSEnd)
    case interrupted(turnID: String?)
    case stopped(reason: String)
    case error(code: String, message: String, recoverable: Bool)
}

@MainActor
protocol UnifiedSpeechGatewayAudioPlaybackHandling: AnyObject {
    func beginPlayback(_ start: UnifiedSpeechGatewayTTSStart, observer: @escaping VoicePlaybackObserver)
    func consumeChunk(_ chunk: UnifiedSpeechGatewayTTSChunk)
    func finishPlayback(_ end: UnifiedSpeechGatewayTTSEnd)
    func stopPlayback()
}

@MainActor
final class UnifiedSpeechGatewayAudioPlaybackController: NSObject, UnifiedSpeechGatewayAudioPlaybackHandling {
    private var activeStart: UnifiedSpeechGatewayTTSStart?
    private var playbackObserver: VoicePlaybackObserver?
    private var bufferedAudioData = Data()
    private var lastPlaceholderText: String?
    private var audioPlayer: AVAudioPlayer?
    private let speechSynthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        speechSynthesizer.delegate = self
    }

    func beginPlayback(_ start: UnifiedSpeechGatewayTTSStart, observer: @escaping VoicePlaybackObserver) {
        if activeStart != nil {
            stopCurrentPlayback()
            notifyObserver(.cancelled)
        }
        activeStart = start
        playbackObserver = observer
        bufferedAudioData = Data()
        lastPlaceholderText = nil
    }

    func consumeChunk(_ chunk: UnifiedSpeechGatewayTTSChunk) {
        guard matchesActiveTurn(chunk.turnID) else { return }
        bufferedAudioData.append(chunk.audioData)
        if let placeholderText = chunk.placeholderText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !placeholderText.isEmpty {
            lastPlaceholderText = placeholderText
        }
    }

    func finishPlayback(_ end: UnifiedSpeechGatewayTTSEnd) {
        guard matchesActiveTurn(end.turnID) else { return }
        if let playableData = playableAudioData() {
            do {
                let audioPlayer = try AVAudioPlayer(data: playableData)
                audioPlayer.delegate = self
                audioPlayer.prepareToPlay()
                self.audioPlayer = audioPlayer
                guard audioPlayer.play() else {
                    throw UnifiedSpeechGatewayClientError.invalidMessage
                }
            } catch {
                playPlaceholderSpeechIfPossible()
            }
            return
        }

        if playPlaceholderSpeechIfPossible() {
            return
        }

        clearPlaybackState()
        notifyObserver(.cancelled)
    }

    func stopPlayback() {
        guard activeStart != nil || playbackObserver != nil else { return }
        stopCurrentPlayback()
        clearPlaybackState()
        notifyObserver(.cancelled)
    }

    private func matchesActiveTurn(_ turnID: String?) -> Bool {
        guard let activeStart else { return false }
        guard let activeTurnID = activeStart.turnID, !activeTurnID.isEmpty else {
            return turnID?.isEmpty != false
        }
        guard let turnID, !turnID.isEmpty else { return false }
        return activeTurnID == turnID
    }

    private func playableAudioData() -> Data? {
        guard !bufferedAudioData.isEmpty, let activeStart else { return nil }
        if Self.isWaveData(bufferedAudioData) {
            return bufferedAudioData
        }

        guard activeStart.audioFormat.codec.lowercased() == "pcm16" else { return nil }
        return Self.wrapPCM16AsWave(
            bufferedAudioData,
            sampleRateHz: activeStart.audioFormat.sampleRateHz,
            channels: activeStart.audioFormat.channels
        )
    }

    @discardableResult
    private func playPlaceholderSpeechIfPossible() -> Bool {
        guard let placeholderText = lastPlaceholderText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !placeholderText.isEmpty else {
            return false
        }
        speechSynthesizer.stopSpeaking(at: .immediate)
        speechSynthesizer.speak(AVSpeechUtterance(string: placeholderText))
        return true
    }

    private func stopCurrentPlayback() {
        audioPlayer?.stop()
        audioPlayer = nil
        speechSynthesizer.stopSpeaking(at: .immediate)
    }

    private func clearPlaybackState() {
        activeStart = nil
        bufferedAudioData = Data()
        lastPlaceholderText = nil
        audioPlayer = nil
    }

    private static func isWaveData(_ data: Data) -> Bool {
        data.count >= 12
            && String(data: data.prefix(4), encoding: .ascii) == "RIFF"
            && String(data: data.dropFirst(8).prefix(4), encoding: .ascii) == "WAVE"
    }

    private static func wrapPCM16AsWave(_ pcmData: Data, sampleRateHz: Int, channels: Int) -> Data {
        let bytesPerSample = MemoryLayout<Int16>.size
        let byteRate = sampleRateHz * channels * bytesPerSample
        let blockAlign = channels * bytesPerSample
        let chunkSize = 36 + pcmData.count
        var data = Data()
        data.append("RIFF".data(using: .ascii)!)
        data.append(UInt32(chunkSize).littleEndianData)
        data.append("WAVE".data(using: .ascii)!)
        data.append("fmt ".data(using: .ascii)!)
        data.append(UInt32(16).littleEndianData)
        data.append(UInt16(1).littleEndianData)
        data.append(UInt16(channels).littleEndianData)
        data.append(UInt32(sampleRateHz).littleEndianData)
        data.append(UInt32(byteRate).littleEndianData)
        data.append(UInt16(blockAlign).littleEndianData)
        data.append(UInt16(bytesPerSample * 8).littleEndianData)
        data.append("data".data(using: .ascii)!)
        data.append(UInt32(pcmData.count).littleEndianData)
        data.append(pcmData)
        return data
    }

    private func notifyObserver(_ result: VoicePlaybackResult) {
        guard let playbackObserver else { return }
        self.playbackObserver = nil
        playbackObserver(result)
    }
}

extension UnifiedSpeechGatewayAudioPlaybackController: @preconcurrency AVAudioPlayerDelegate, @preconcurrency AVSpeechSynthesizerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        clearPlaybackState()
        notifyObserver(flag ? .finished : .cancelled)
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let didStartPlaceholderPlayback = playPlaceholderSpeechIfPossible()
        if didStartPlaceholderPlayback {
            return
        }
        clearPlaybackState()
        notifyObserver(.cancelled)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        clearPlaybackState()
        notifyObserver(.finished)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        clearPlaybackState()
        notifyObserver(.cancelled)
    }
}

private extension FixedWidthInteger {
    var littleEndianData: Data {
        var value = self.littleEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
}

protocol UnifiedSpeechGatewayServing: AnyObject {
    func startSession(
        _ request: UnifiedSpeechGatewaySessionRequest,
        settings: UnifiedSpeechGatewaySettings,
        onEvent: @escaping @Sendable (UnifiedSpeechGatewayEvent) -> Void
    ) async throws -> UnifiedSpeechGatewaySession
    func stopSession(reason: String) async
    func interrupt() async
    func sendAudioChunk(audioBase64: String, sequence: Int, sampleRateHz: Int, isSilent: Bool) async throws
    func requestTTS(text: String, turnID: String?, voiceProfile: String) async throws
}

enum UnifiedSpeechGatewayClientError: LocalizedError, Equatable {
    case invalidBaseURL
    case invalidMessage
    case disconnected
    case sessionStartTimedOut
    case sessionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "Unified Speech Gateway URL is invalid."
        case .invalidMessage:
            return "Unified Speech Gateway returned an unreadable message."
        case .disconnected:
            return "Unified Speech Gateway disconnected."
        case .sessionStartTimedOut:
            return "Unified Speech Gateway did not acknowledge session start."
        case .sessionFailed(let message):
            return message
        }
    }
}

private enum UnifiedSpeechGatewayJSONValue: Decodable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: UnifiedSpeechGatewayJSONValue])
    case array([UnifiedSpeechGatewayJSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: UnifiedSpeechGatewayJSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([UnifiedSpeechGatewayJSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    var stringValue: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    var intValue: Int? {
        guard case .number(let value) = self else { return nil }
        return Int(value)
    }

    var boolValue: Bool? {
        guard case .bool(let value) = self else { return nil }
        return value
    }

    var objectValue: [String: UnifiedSpeechGatewayJSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }
}

private struct UnifiedSpeechGatewayEnvelope: Decodable, Equatable {
    let type: String
    let timestampMS: Int
    let voiceSessionID: String?
    let turnID: String?
    let payload: [String: UnifiedSpeechGatewayJSONValue]

    enum CodingKeys: String, CodingKey {
        case type
        case timestampMS = "timestamp_ms"
        case voiceSessionID = "voice_session_id"
        case turnID = "turn_id"
        case payload
    }
}

final class UnifiedSpeechGatewayClient: UnifiedSpeechGatewayServing {
    private let session: URLSession
    private let sessionStartTimeoutNanoseconds: UInt64

    private var socketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var currentSession: UnifiedSpeechGatewaySession?
    private var eventHandler: (@Sendable (UnifiedSpeechGatewayEvent) -> Void)?

    init(
        session: URLSession = .shared,
        sessionStartTimeoutNanoseconds: UInt64 = 5_000_000_000
    ) {
        self.session = session
        self.sessionStartTimeoutNanoseconds = sessionStartTimeoutNanoseconds
    }

    func startSession(
        _ request: UnifiedSpeechGatewaySessionRequest,
        settings: UnifiedSpeechGatewaySettings,
        onEvent: @escaping @Sendable (UnifiedSpeechGatewayEvent) -> Void
    ) async throws -> UnifiedSpeechGatewaySession {
        await shutdown()

        let wsURL = try Self.makeWebSocketURL(from: settings.baseURL)
        var urlRequest = URLRequest(url: wsURL)
        if !settings.bearerToken.isEmpty {
            urlRequest.setValue("Bearer \(settings.bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let task = session.webSocketTask(with: urlRequest)
        socketTask = task
        eventHandler = onEvent
        task.resume()

        try await send(
            envelope: Self.makeEnvelope(
                type: "session.start",
                payload: Self.makeStartPayload(from: request)
            ),
            over: task
        )

        let startedSession = try await waitForSessionStart(
            task: task,
            route: request.route,
            gatewayBaseURL: settings.baseURL
        )

        currentSession = startedSession
        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task, route: request.route, gatewayBaseURL: settings.baseURL)
        }
        return startedSession
    }

    func stopSession(reason: String) async {
        guard let task = socketTask else { return }
        try? await send(
            envelope: Self.makeEnvelope(
                type: "session.stop",
                payload: ["reason": reason]
            ),
            over: task
        )
        task.cancel(with: .normalClosure, reason: nil)
        await shutdown(clearEventHandler: false)
    }

    func interrupt() async {
        guard let task = socketTask else { return }
        try? await send(envelope: Self.makeEnvelope(type: "interrupt", payload: [:]), over: task)
    }

    func sendAudioChunk(audioBase64: String, sequence: Int, sampleRateHz: Int = 16_000, isSilent: Bool = false) async throws {
        guard let task = socketTask else { throw UnifiedSpeechGatewayClientError.disconnected }
        try await send(
            envelope: Self.makeEnvelope(
                type: "audio.chunk",
                payload: [
                    "seq": sequence,
                    "codec": "pcm16",
                    "sample_rate_hz": sampleRateHz,
                    "audio_b64": isSilent ? "" : audioBase64,
                ]
            ),
            over: task
        )
    }

    func requestTTS(text: String, turnID: String?, voiceProfile: String = "default") async throws {
        guard let task = socketTask else { throw UnifiedSpeechGatewayClientError.disconnected }
        var payload: [String: Any] = [
            "text": text,
            "voice_profile": voiceProfile,
        ]
        if let turnID, !turnID.isEmpty {
            payload["turn_id"] = turnID
        }
        try await send(
            envelope: Self.makeEnvelope(type: "tts.request", payload: payload),
            over: task
        )
    }

    private func waitForSessionStart(
        task: URLSessionWebSocketTask,
        route: VoiceSessionRoute,
        gatewayBaseURL: String
    ) async throws -> UnifiedSpeechGatewaySession {
        try await withThrowingTaskGroup(of: UnifiedSpeechGatewaySession.self) { group in
            group.addTask { [weak self] in
                guard let self else { throw UnifiedSpeechGatewayClientError.disconnected }
                while true {
                    let message = try await task.receive()
                    guard let event = try self.parseEvent(message: message, route: route, gatewayBaseURL: gatewayBaseURL) else {
                        continue
                    }
                    self.eventHandler?(event)
                    switch event {
                    case .sessionStarted(let session):
                        return session
                    case .error(_, let message, _):
                        throw UnifiedSpeechGatewayClientError.sessionFailed(message)
                    default:
                        continue
                    }
                }
            }
            group.addTask { [sessionStartTimeoutNanoseconds] in
                try await Task.sleep(nanoseconds: sessionStartTimeoutNanoseconds)
                throw UnifiedSpeechGatewayClientError.sessionStartTimedOut
            }

            guard let result = try await group.next() else {
                throw UnifiedSpeechGatewayClientError.sessionStartTimedOut
            }
            group.cancelAll()
            return result
        }
    }

    private func receiveLoop(task: URLSessionWebSocketTask, route: VoiceSessionRoute, gatewayBaseURL: String) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                guard let event = try parseEvent(message: message, route: route, gatewayBaseURL: gatewayBaseURL) else {
                    continue
                }
                handle(event)
            } catch {
                if !Task.isCancelled {
                    handle(.error(code: "transport_disconnected", message: error.localizedDescription, recoverable: true))
                }
                break
            }
        }
    }

    private func handle(_ event: UnifiedSpeechGatewayEvent) {
        switch event {
        case .sessionStarted(let session):
            currentSession = session
        case .stopped:
            currentSession = nil
        default:
            break
        }
        eventHandler?(event)
    }

    private func parseEvent(
        message: URLSessionWebSocketTask.Message,
        route: VoiceSessionRoute,
        gatewayBaseURL: String
    ) throws -> UnifiedSpeechGatewayEvent? {
        switch message {
        case .string(let text):
            return try Self.decodeEvent(from: text, route: route, gatewayBaseURL: gatewayBaseURL)
        case .data(let data):
            guard let text = String(data: data, encoding: .utf8) else {
                throw UnifiedSpeechGatewayClientError.invalidMessage
            }
            return try Self.decodeEvent(from: text, route: route, gatewayBaseURL: gatewayBaseURL)
        @unknown default:
            return nil
        }
    }

    private func send(envelope: [String: Any], over task: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: envelope)
        guard let text = String(data: data, encoding: .utf8) else {
            throw UnifiedSpeechGatewayClientError.invalidMessage
        }
        try await task.send(.string(text))
    }

    private func shutdown(clearEventHandler: Bool = true) async {
        receiveTask?.cancel()
        receiveTask = nil
        socketTask?.cancel(with: .goingAway, reason: nil)
        socketTask = nil
        currentSession = nil
        if clearEventHandler {
            eventHandler = nil
        }
    }

    static func decodeEvent(
        from text: String,
        route: VoiceSessionRoute,
        gatewayBaseURL: String
    ) throws -> UnifiedSpeechGatewayEvent? {
        let data = Data(text.utf8)
        let envelope = try JSONDecoder().decode(UnifiedSpeechGatewayEnvelope.self, from: data)
        let payload = envelope.payload

        switch envelope.type {
        case "session.started":
            let session = UnifiedSpeechGatewaySession(
                route: route,
                phase: Self.phase(from: payload["phase"]?.stringValue) ?? .listening,
                voiceSessionID: envelope.voiceSessionID ?? payload["voice_session_id"]?.stringValue,
                conversationID: payload["conversation_id"]?.stringValue ?? "ios-app-hermes",
                gatewayBaseURL: gatewayBaseURL,
                usingLocalFallbackCapture: payload["using_local_fallback_capture"]?.boolValue
                    ?? payload["local_fallback_capture"]?.boolValue
                    ?? true
            )
            return .sessionStarted(session)
        case "gateway.status":
            return .status(
                phase: Self.phase(from: payload["phase"]?.stringValue) ?? .idle,
                message: payload["message"]?.stringValue ?? ""
            )
        case "transcript.partial":
            return .partialTranscript(payload["text"]?.stringValue ?? "")
        case "transcript.final_fast":
            return .finalTranscript(
                text: payload["text"]?.stringValue ?? "",
                source: .gatewayFast,
                turnID: envelope.turnID ?? payload["turn_id"]?.stringValue
            )
        case "transcript.final_refined":
            return .finalTranscript(
                text: payload["text"]?.stringValue ?? "",
                source: .gatewayRefined,
                turnID: envelope.turnID ?? payload["turn_id"]?.stringValue
            )
        case "turn.ready":
            return .turnReady(
                turnID: envelope.turnID ?? payload["turn_id"]?.stringValue ?? "",
                finalText: payload["final_text"]?.stringValue ?? "",
                vadTiming: Self.vadTiming(from: payload["vad_timing"]?.objectValue)
            )
        case "tts.start":
            return .ttsStarted(
                UnifiedSpeechGatewayTTSStart(
                    turnID: envelope.turnID ?? payload["turn_id"]?.stringValue,
                    voiceProfile: payload["voice_profile"]?.stringValue ?? "default",
                    audioFormat: UnifiedSpeechGatewayAudioFormat(
                        codec: payload["codec"]?.stringValue ?? "pcm16",
                        sampleRateHz: payload["sample_rate_hz"]?.intValue ?? 24_000,
                        channels: payload["channels"]?.intValue ?? 1,
                        frameMS: payload["frame_ms"]?.intValue ?? 20
                    ),
                    container: payload["container"]?.stringValue,
                    mimeType: payload["mime_type"]?.stringValue,
                    placeholder: payload["placeholder"]?.boolValue ?? false
                )
            )
        case "tts.chunk":
            let audioBase64 = payload["audio_b64"]?.stringValue ?? ""
            return .ttsChunk(
                UnifiedSpeechGatewayTTSChunk(
                    turnID: envelope.turnID ?? payload["turn_id"]?.stringValue,
                    sequence: payload["seq"]?.intValue ?? 0,
                    audioData: Data(base64Encoded: audioBase64) ?? Data(),
                    container: payload["container"]?.stringValue,
                    mimeType: payload["mime_type"]?.stringValue,
                    durationMS: payload["duration_ms"]?.intValue,
                    placeholder: payload["placeholder"]?.boolValue ?? false
                )
            )
        case "tts.end":
            return .ttsEnded(
                UnifiedSpeechGatewayTTSEnd(
                    turnID: envelope.turnID ?? payload["turn_id"]?.stringValue,
                    durationMS: payload["duration_ms"]?.intValue ?? 0,
                    placeholder: payload["placeholder"]?.boolValue ?? false
                )
            )
        case "interrupt.ack":
            return .interrupted(turnID: envelope.turnID ?? payload["turn_id"]?.stringValue)
        case "session.stopped":
            return .stopped(reason: payload["reason"]?.stringValue ?? "stopped")
        case "error":
            return .error(
                code: payload["code"]?.stringValue ?? "gateway_error",
                message: payload["message"]?.stringValue ?? "Unified Speech Gateway error",
                recoverable: payload["recoverable"]?.boolValue ?? true
            )
        default:
            return nil
        }
    }

    private static func makeWebSocketURL(from baseURL: String) throws -> URL {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var components = URLComponents(string: trimmed) else {
            throw UnifiedSpeechGatewayClientError.invalidBaseURL
        }

        switch components.scheme?.lowercased() {
        case "https":
            components.scheme = "wss"
        case "http":
            components.scheme = "ws"
        case "wss", "ws":
            break
        default:
            throw UnifiedSpeechGatewayClientError.invalidBaseURL
        }

        let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.isEmpty {
            components.path = "/speech/session/ws"
        } else if path.hasSuffix("speech/session/ws") {
            components.path = "/\(path)"
        } else {
            components.path = "/speech/session/ws"
        }

        guard let url = components.url else {
            throw UnifiedSpeechGatewayClientError.invalidBaseURL
        }
        return url
    }

    private static func makeStartPayload(from request: UnifiedSpeechGatewaySessionRequest) -> [String: Any] {
        [
            "conversation_id": request.conversationID,
            "device_id": request.deviceID ?? "ios-device",
            "app_version": request.appVersion ?? "unknown",
            "requested_modes": [
                "route": request.route.label,
                "hold_to_talk_enabled": request.holdToTalkEnabled,
                "debug_vad": request.debugVAD,
            ],
            "audio": [
                "codec": request.audioFormat.codec,
                "sample_rate_hz": request.audioFormat.sampleRateHz,
                "channels": request.audioFormat.channels,
                "frame_ms": request.audioFormat.frameMS,
            ],
        ]
    }

    private static func makeEnvelope(type: String, payload: [String: Any]) -> [String: Any] {
        [
            "type": type,
            "timestamp_ms": Int(Date().timeIntervalSince1970 * 1000),
            "payload": payload,
        ]
    }

    private static func phase(from rawValue: String?) -> UnifiedSpeechGatewayPhase? {
        guard let rawValue else { return nil }
        switch rawValue {
        case UnifiedSpeechGatewayPhase.processing.rawValue:
            return .processing
        case UnifiedSpeechGatewayPhase.capturing.rawValue:
            return .capturing
        case UnifiedSpeechGatewayPhase.ready.rawValue:
            return .ready
        case UnifiedSpeechGatewayPhase.interrupted.rawValue:
            return .interrupted
        case UnifiedSpeechGatewayPhase.debug.rawValue:
            return .debug
        case "processing_turn":
            return .processing
        default:
            return UnifiedSpeechGatewayPhase(rawValue: rawValue)
        }
    }

    private static func vadTiming(from payload: [String: UnifiedSpeechGatewayJSONValue]?) -> VoiceVADTiming? {
        guard let payload else { return nil }
        return VoiceVADTiming(
            speechStartedMS: payload["speech_started_ms"]?.intValue,
            speechEndedMS: payload["speech_ended_ms"]?.intValue,
            commitMS: payload["commit_ms"]?.intValue
        )
    }
}

struct VoiceVADTiming: Equatable {
    let speechStartedMS: Int?
    let speechEndedMS: Int?
    let commitMS: Int?

    func asPayload() -> [String: Any] {
        var payload: [String: Any] = [:]
        if let speechStartedMS {
            payload["speech_started_ms"] = speechStartedMS
        }
        if let speechEndedMS {
            payload["speech_ended_ms"] = speechEndedMS
        }
        if let commitMS {
            payload["commit_ms"] = commitMS
        }
        return payload
    }
}

struct HermesSpeechHandoff: Equatable {
    let speechMode: String
    let voiceSessionID: String?
    let turnID: String?
    let transcriptSource: VoiceTranscriptSource
    let fastTranscript: String?
    let vadTiming: VoiceVADTiming?
    let interruptedPreviousReply: Bool
    let inputLatencyMS: Int?
    let sttModelFast: String?
    let sttModelRefined: String?

    func asPayload() -> [String: Any] {
        var payload: [String: Any] = [
            "speech_mode": speechMode,
            "transcript_source": transcriptSource.rawValue,
            "interrupted_previous_reply": interruptedPreviousReply,
        ]

        if let voiceSessionID, !voiceSessionID.isEmpty {
            payload["voice_session_id"] = voiceSessionID
        }
        if let turnID, !turnID.isEmpty {
            payload["turn_id"] = turnID
        }
        if let fastTranscript, !fastTranscript.isEmpty {
            payload["fast_transcript"] = fastTranscript
        }
        if let vadTiming {
            let vadPayload = vadTiming.asPayload()
            if !vadPayload.isEmpty {
                payload["vad_timing"] = vadPayload
            }
        }
        if let inputLatencyMS {
            payload["input_latency_ms"] = inputLatencyMS
        }
        if let sttModelFast, !sttModelFast.isEmpty {
            payload["stt_model_fast"] = sttModelFast
        }
        if let sttModelRefined, !sttModelRefined.isEmpty {
            payload["stt_model_refined"] = sttModelRefined
        }

        return payload
    }
}

struct RelayRunRequest: Equatable {
    let input: String
    let speechHandoff: HermesSpeechHandoff?

    init(input: String, speechHandoff: HermesSpeechHandoff? = nil) {
        self.input = input
        self.speechHandoff = speechHandoff
    }
}

struct VoiceTurnCapture: Equatable {
    let transcript: String
    let fastTranscript: String?
    let transcriptSource: VoiceTranscriptSource
    let route: VoiceSessionRoute
    let interactionMode: VoiceInteractionMode
    let speechMode: String
    let voiceSessionID: String?
    let turnID: String?
    let vadTiming: VoiceVADTiming?
    let interruptedPreviousReply: Bool
    let inputLatencyMS: Int?
    let sttModelFast: String?
    let sttModelRefined: String?

    func hermesSpeechHandoff() -> HermesSpeechHandoff {
        HermesSpeechHandoff(
            speechMode: speechMode,
            voiceSessionID: voiceSessionID,
            turnID: turnID,
            transcriptSource: transcriptSource,
            fastTranscript: fastTranscript,
            vadTiming: vadTiming,
            interruptedPreviousReply: interruptedPreviousReply,
            inputLatencyMS: inputLatencyMS,
            sttModelFast: sttModelFast,
            sttModelRefined: sttModelRefined
        )
    }
}

protocol RelayServing {
    func send(request: RelayRunRequest, settings: RelaySettings) async throws -> RelayReply
    func streamReply(
        request: RelayRunRequest,
        settings: RelaySettings,
        onEvent: @escaping @Sendable (RelayRunEvent) async -> Void
    ) async throws -> RelayReply
    func healthCheck(settings: RelaySettings) async throws -> RelayHealth
    func conversationStatus(settings: RelaySettings) async throws -> RelayReply
    func runStatus(settings: RelaySettings, runID: String) async throws -> RelayReply
    func cancelRun(settings: RelaySettings, runID: String) async throws -> RelayReply
    func dashboardSummary(settings: RelaySettings) async throws -> HermesDashboardSummary
    func recentSessions(settings: RelaySettings, limit: Int, source: String?, query: String?) async throws -> HermesRemoteSessionsResponse
    func sessionDetail(settings: RelaySettings, sessionID: String) async throws -> HermesRemoteSessionDetail
    func memoryPayload(settings: RelaySettings) async throws -> HermesMemoryPayload
    func jobsPayload(settings: RelaySettings) async throws -> HermesJobsPayload
}

extension RelayServing {
    func send(text: String, settings: RelaySettings) async throws -> RelayReply {
        try await send(request: RelayRunRequest(input: text), settings: settings)
    }

    func streamReply(
        text: String,
        settings: RelaySettings,
        onEvent: @escaping @Sendable (RelayRunEvent) async -> Void
    ) async throws -> RelayReply {
        let reply = try await send(request: RelayRunRequest(input: text), settings: settings)
        let body = reply.replyText ?? reply.fullText ?? ""
        if reply.status == "accepted" {
            await onEvent(.accepted(body))
        } else if !body.isEmpty {
            await onEvent(.completed(body))
        }
        return reply
    }

    func streamReply(
        request: RelayRunRequest,
        settings: RelaySettings,
        onEvent: @escaping @Sendable (RelayRunEvent) async -> Void
    ) async throws -> RelayReply {
        let reply = try await send(request: request, settings: settings)
        let body = reply.replyText ?? reply.fullText ?? ""
        if reply.status == "accepted" {
            await onEvent(.accepted(body))
        } else if !body.isEmpty {
            await onEvent(.completed(body))
        }
        return reply
    }
}

enum RelayError: LocalizedError {
    case invalidURL
    case invalidResponse
    case serverError(String)
    case emptyReply
    case timedOut

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid Hermes URL."
        case .invalidResponse:
            return "Hermes returned an invalid response."
        case .serverError(let message):
            return message
        case .emptyReply:
            return "No reply text came back from Hermes."
        case .timedOut:
            return "The request timed out. Check that the Hermes URL is reachable from the phone, then try again."
        }
    }
}

struct RelayReply: Decodable {
    let status: String
    let replyText: String?
    let fullText: String?
    let conversation: String?
    let mirroredToTelegram: Bool?
    let runID: String?

    init(
        status: String,
        replyText: String?,
        fullText: String?,
        conversation: String?,
        mirroredToTelegram: Bool?,
        runID: String? = nil
    ) {
        self.status = status
        self.replyText = replyText
        self.fullText = fullText
        self.conversation = conversation
        self.mirroredToTelegram = mirroredToTelegram
        self.runID = runID
    }

    enum CodingKeys: String, CodingKey {
        case status
        case replyText = "reply_text"
        case fullText = "full_text"
        case conversation
        case mirroredToTelegram = "mirrored_to_telegram"
        case runID = "run_id"
    }
}

struct RelayHealth: Decodable {
    let status: String
    let service: String?
}

enum RelayRunEvent: Equatable {
    case started
    case accepted(String)
    case status(String)
    case commentary(String)
    case toolStarted(name: String, preview: String?)
    case messageDelta(String)
    case completed(String)
}

struct RelayConfig {
    let relayBaseURL: String
    let relayBearerToken: String
    let responseMode: String
    let conversationName: String
    let syncTimeoutSeconds: Double
}

private struct NativeHermesResponse: Decodable {
    struct OutputItem: Decodable {
        struct ContentItem: Decodable {
            let type: String
            let text: String?
        }

        let type: String
        let content: [ContentItem]?
    }

    let id: String
    let status: String
    let output: [OutputItem]
}

private struct NativeHermesJobsResponse: Decodable {
    let jobs: [HermesJobSummary]
}

private struct MobileGatewayRunStart: Decodable {
    let runID: String
    let status: String
    let conversation: String?

    enum CodingKeys: String, CodingKey {
        case runID = "run_id"
        case status
        case conversation
    }
}

private struct MobileGatewayRunEvent: Decodable {
    let event: String
    let message: String?
    let text: String?
    let tool: String?
    let preview: String?
    let delta: String?
    let output: String?
    let error: String?
}

struct RelayClient: RelayServing {
    // Gateway-backed mobile runs can take longer because Hermes may stream
    // tool-heavy work over a single long-lived session.
    static let synchronousReplyBudgetSeconds = 180.0
    private static let standardRequestTimeoutSeconds = 185.0
    private static let standardResourceTimeoutSeconds = 195.0
    private static let streamTimeoutGraceSeconds = 15.0
    static let pendingReplyPlaceholderText = "Hermes is still working. This reply will complete in the background if it runs long."

    func send(request: RelayRunRequest, settings: RelaySettings) async throws -> RelayReply {
        try await streamReply(request: request, settings: settings) { _ in }
    }

    func streamReply(
        request: RelayRunRequest,
        settings: RelaySettings,
        onEvent: @escaping @Sendable (RelayRunEvent) async -> Void
    ) async throws -> RelayReply {
        let config = await settingsSnapshot(settings)
        guard let url = URL(string: config.relayBaseURL + "/gateway/mobile/runs") else {
            throw RelayError.invalidURL
        }

        let payload: [String: Any] = [
            "input": request.input,
            "conversation": config.conversationName,
            "instructions": mobileInstructions(for: config.responseMode),
        ].merging(request.speechHandoff?.asPayload() ?? [:]) { _, new in new }

        let startData = try await performJSONRequest(url: url, bearerToken: config.relayBearerToken, payload: payload)
        let start = try JSONDecoder().decode(MobileGatewayRunStart.self, from: startData)
        await onEvent(.started)

        guard let eventsURL = URL(string: config.relayBaseURL + "/gateway/mobile/runs/\(start.runID)/events") else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: eventsURL)
        request.httpMethod = "GET"
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = config.syncTimeoutSeconds + Self.streamTimeoutGraceSeconds
        configuration.timeoutIntervalForResource = config.syncTimeoutSeconds + Self.streamTimeoutGraceSeconds
        let session = URLSession(configuration: configuration)
        var streamedText = ""

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw RelayError.invalidResponse
            }
            guard (200...299).contains(http.statusCode) else {
                throw RelayError.serverError("Hermes event stream failed with status \(http.statusCode).")
            }

            let decoder = JSONDecoder()

            for try await rawLine in bytes.lines {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { continue }
                guard !line.hasPrefix(":") else { continue }
                guard line.hasPrefix("data: ") else { continue }

                let payloadText = String(line.dropFirst(6))
                guard let payloadData = payloadText.data(using: .utf8) else { continue }
                let event = try decoder.decode(MobileGatewayRunEvent.self, from: payloadData)

                switch event.event {
                case "status":
                    if let message = event.message, !message.isEmpty {
                        await onEvent(.status(message))
                    }
                case "commentary":
                    if let text = event.text, !text.isEmpty {
                        await onEvent(.commentary(text))
                    }
                case "tool.started":
                    await onEvent(.toolStarted(name: event.tool ?? "tool", preview: event.preview))
                case "message.delta":
                    let delta = event.delta ?? ""
                    if !delta.isEmpty {
                        streamedText += delta
                        await onEvent(.messageDelta(delta))
                    }
                case "run.completed":
                    let output = (event.output?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                        ? event.output!
                        : streamedText
                    guard !output.isEmpty else {
                        throw RelayError.emptyReply
                    }
                    await onEvent(.completed(output))
                    return RelayReply(
                        status: "completed",
                        replyText: output,
                        fullText: output,
                        conversation: start.conversation ?? config.conversationName,
                        mirroredToTelegram: nil,
                        runID: start.runID
                    )
                case "run.failed":
                    throw RelayError.serverError(event.error ?? "Hermes run failed.")
                default:
                    continue
                }
            }

            if !streamedText.isEmpty {
                await onEvent(.completed(streamedText))
                return RelayReply(
                    status: "completed",
                    replyText: streamedText,
                    fullText: streamedText,
                    conversation: start.conversation ?? config.conversationName,
                    mirroredToTelegram: nil,
                    runID: start.runID
                )
            }

            throw RelayError.emptyReply
        } catch let error as URLError where error.code == .timedOut {
            return Self.acceptedReplyAfterStreamTimeout(
                partialText: streamedText,
                conversation: start.conversation ?? config.conversationName,
                runID: start.runID
            )
        }
    }

    func healthCheck(settings: RelaySettings) async throws -> RelayHealth {
        let config = await settingsSnapshot(settings)
        guard let url = URL(string: config.relayBaseURL + "/health") else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let data = try await perform(request)
        return try JSONDecoder().decode(RelayHealth.self, from: data)
    }

    func conversationStatus(settings: RelaySettings) async throws -> RelayReply {
        let config = await settingsSnapshot(settings)
        guard var components = URLComponents(string: config.relayBaseURL + "/shortcut/status") else {
            throw RelayError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "conversation", value: config.conversationName)
        ]
        guard let url = components.url else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data = try await perform(request)
        return try JSONDecoder().decode(RelayReply.self, from: data)
    }

    func runStatus(settings: RelaySettings, runID: String) async throws -> RelayReply {
        let config = await settingsSnapshot(settings)
        guard let url = URL(string: config.relayBaseURL + "/gateway/mobile/runs/\(runID)/status") else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data = try await perform(request)
        return try JSONDecoder().decode(RelayReply.self, from: data)
    }

    func cancelRun(settings: RelaySettings, runID: String) async throws -> RelayReply {
        let config = await settingsSnapshot(settings)
        guard let url = URL(string: config.relayBaseURL + "/gateway/mobile/runs/\(runID)/cancel") else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data = try await perform(request)
        return try JSONDecoder().decode(RelayReply.self, from: data)
    }

    func dashboardSummary(settings: RelaySettings) async throws -> HermesDashboardSummary {
        let config = await settingsSnapshot(settings)
        guard let url = URL(string: config.relayBaseURL + "/dashboard/summary") else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data = try await perform(request)
        return try dashboardDecoder().decode(HermesDashboardSummary.self, from: data)
    }

    func recentSessions(settings: RelaySettings, limit: Int, source: String?, query: String?) async throws -> HermesRemoteSessionsResponse {
        let config = await settingsSnapshot(settings)
        guard var components = URLComponents(string: config.relayBaseURL + "/dashboard/sessions") else {
            throw RelayError.invalidURL
        }

        var queryItems: [URLQueryItem] = [URLQueryItem(name: "limit", value: String(limit))]
        if let source, !source.isEmpty {
            queryItems.append(URLQueryItem(name: "source", value: source))
        }
        if let query, !query.isEmpty {
            queryItems.append(URLQueryItem(name: "q", value: query))
        }
        components.queryItems = queryItems

        guard let url = components.url else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data = try await perform(request)
        return try dashboardDecoder().decode(HermesRemoteSessionsResponse.self, from: data)
    }

    func sessionDetail(settings: RelaySettings, sessionID: String) async throws -> HermesRemoteSessionDetail {
        let config = await settingsSnapshot(settings)
        let encodedSessionID = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        guard let url = URL(string: config.relayBaseURL + "/dashboard/session/\(encodedSessionID)") else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data = try await perform(request)
        return try dashboardDecoder().decode(HermesRemoteSessionDetail.self, from: data)
    }

    func memoryPayload(settings: RelaySettings) async throws -> HermesMemoryPayload {
        let config = await settingsSnapshot(settings)
        guard let url = URL(string: config.relayBaseURL + "/dashboard/memory") else {
            throw RelayError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }

        let data = try await perform(request)
        return try dashboardDecoder().decode(HermesMemoryPayload.self, from: data)
    }

    func jobsPayload(settings: RelaySettings) async throws -> HermesJobsPayload {
        let config = await settingsSnapshot(settings)
        guard let url = URL(string: config.relayBaseURL + "/api/jobs") else {
            throw RelayError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !config.relayBearerToken.isEmpty {
            request.setValue("Bearer \(config.relayBearerToken)", forHTTPHeaderField: "Authorization")
        }
        let data = try await perform(request)
        return try dashboardDecoder().decode(HermesJobsPayload.self, from: data)
    }

    private func settingsSnapshot(_ settings: RelaySettings) async -> RelayConfig {
        await MainActor.run {
            RelayConfig(
                relayBaseURL: settings.relayBaseURL,
                relayBearerToken: settings.relayBearerToken,
                responseMode: settings.responseMode,
                conversationName: settings.conversationName,
                // The mobile gateway keeps Hermes session state server-side
                // while streaming long-running replies back to iOS.
                syncTimeoutSeconds: Self.synchronousReplyBudgetSeconds
            )
        }
    }

    private func dashboardDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    private func performJSONRequest(url: URL, bearerToken: String, payload: [String: Any]) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return try await perform(request)
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = Self.standardRequestTimeoutSeconds
        configuration.timeoutIntervalForResource = Self.standardResourceTimeoutSeconds
        let session = URLSession(configuration: configuration)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw RelayError.invalidResponse
            }

            if !(200...299).contains(http.statusCode) {
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let error = json["error"] {
                    if let errorString = error as? String {
                        throw RelayError.serverError(errorString)
                    }
                    if let errorObject = error as? [String: Any],
                       let message = errorObject["message"] as? String {
                        throw RelayError.serverError(message)
                    }
                }
                throw RelayError.serverError("Hermes request failed with status \(http.statusCode).")
            }

            return data
        } catch let error as URLError where error.code == .timedOut {
            throw RelayError.timedOut
        }
    }

    private func extractOutputText(from response: NativeHermesResponse) -> String {
        var chunks: [String] = []

        for item in response.output where item.type == "message" {
            guard let content = item.content else { continue }
            for entry in content where entry.type == "output_text" {
                guard let text = entry.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else {
                    continue
                }
                chunks.append(text)
            }
        }

        return chunks.joined(separator: "\n\n")
    }

    private func mobileInstructions(for responseMode: String) -> String {
        let base = "You are replying inside the Hermes iPhone app through the mobile gateway. Keep formatting mobile-friendly, lead with the answer, and avoid unnecessary preamble."

        switch responseMode {
        case "short":
            return base + " Be concise and direct."
        case "hybrid", "async":
            return base + " Start concise, then include the most useful follow-up detail."
        case "full":
            return base + " Give a complete answer when the task needs it."
        default:
            return base + " Prefer concise but complete answers."
        }
    }

    private func formattedReplyText(fullText: String, responseMode: String) -> String {
        switch responseMode {
        case "short", "hybrid", "auto", "async":
            return shortenedReply(from: fullText)
        case "full":
            return fullText
        default:
            return fullText
        }
    }

    private func shortenedReply(from text: String, maxCharacters: Int = 280) -> String {
        let normalized = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return text }

        let sentences = normalized.components(separatedBy: .punctuationCharacters)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let candidate = sentences.prefix(2).joined(separator: ". ")
        let best = candidate.isEmpty ? normalized : candidate + (candidate.hasSuffix(".") ? "" : ".")

        if best.count <= maxCharacters {
            return best
        }

        let endIndex = best.index(best.startIndex, offsetBy: maxCharacters - 1)
        return String(best[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static func acceptedReplyAfterStreamTimeout(partialText: String, conversation: String, runID: String? = nil) -> RelayReply {
        let trimmedPartialText = partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = trimmedPartialText.isEmpty ? pendingReplyPlaceholderText : trimmedPartialText

        return RelayReply(
            status: "accepted",
            replyText: body,
            fullText: trimmedPartialText.isEmpty ? nil : trimmedPartialText,
            conversation: conversation,
            mirroredToTelegram: nil,
            runID: runID
        )
    }
}
