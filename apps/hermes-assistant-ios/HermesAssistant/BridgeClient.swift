import Foundation

protocol BridgeServing: AnyObject {
    func decodeEvent(from data: Data) throws -> BridgeAssistantEvent
}

protocol BridgeSessionServing: AnyObject {
    func listSessions(baseURL: URL) async throws -> [BridgeSessionSummary]
    func bindSession(sessionID: String, baseURL: URL) async throws
    func currentBinding(baseURL: URL) async throws -> String?
}

protocol BridgeVoiceServing: AnyObject {
    func startVoiceStream(
        sessionID: String,
        baseURL: URL,
        onEvent: @escaping @MainActor (BridgeAssistantEvent) -> Void
    ) async throws
    func sendAudioChunk(_ chunk: VoiceAudioChunkUpdate, sessionID: String, baseURL: URL) async throws
    func commitAudio(sessionID: String, baseURL: URL) async throws
    func endVoiceStream() async
}

enum BridgeClientError: Error, Equatable, LocalizedError, Sendable {
    case invalidResponse(path: String)
    case unsuccessfulStatusCode(path: String, statusCode: Int)
    case invalidMessage
    case disconnected
    case invalidBaseURL

    var errorDescription: String? {
        switch self {
        case .invalidResponse(let path):
            return "Bridge returned an invalid response for \(path)."
        case .unsuccessfulStatusCode(let path, let statusCode):
            return "Bridge request to \(path) failed with status \(statusCode)."
        case .invalidMessage:
            return "Bridge returned an unreadable message."
        case .disconnected:
            return "Bridge voice stream is disconnected."
        case .invalidBaseURL:
            return "Bridge base URL is invalid."
        }
    }
}

final class BridgeClient: BridgeServing, BridgeSessionServing, BridgeVoiceServing {
    private let session: URLSession
    private let decoder: JSONDecoder
    private var voiceSocketTask: URLSessionWebSocketTask?
    private var voiceReceiveTask: Task<Void, Never>?
    private var voiceEventHandler: (@MainActor (BridgeAssistantEvent) -> Void)?
    private var activeVoiceSessionID: String?
    private var activeVoiceBaseURL: URL?

    init(session: URLSession = .shared, decoder: JSONDecoder = JSONDecoder()) {
        self.session = session
        self.decoder = decoder
    }

    func decodeEvent(from data: Data) throws -> BridgeAssistantEvent {
        try decoder.decode(BridgeAssistantEvent.self, from: data)
    }

    func listSessions(baseURL: URL) async throws -> [BridgeSessionSummary] {
        let requestURL = endpointURL(baseURL: baseURL, pathComponents: ["assistant", "sessions"])
        let (data, response) = try await session.data(from: requestURL)
        try validate(response: response, url: requestURL)
        return try decoder.decode(SessionListResponse.self, from: data).sessions
    }

    func bindSession(sessionID: String, baseURL: URL) async throws {
        let requestURL = endpointURL(baseURL: baseURL, pathComponents: ["assistant", "session-binding"])
        var request = URLRequest(url: requestURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(SessionBindingRequest(sessionID: sessionID))

        let (_, response) = try await session.data(for: request)
        try validate(response: response, url: requestURL)
    }

    func currentBinding(baseURL: URL) async throws -> String? {
        let requestURL = endpointURL(baseURL: baseURL, pathComponents: ["assistant", "session-binding"])
        let (data, response) = try await session.data(from: requestURL)
        try validate(response: response, url: requestURL)
        return try decoder.decode(SessionBindingResponse.self, from: data).sessionID
    }

    func startVoiceStream(
        sessionID: String,
        baseURL: URL,
        onEvent: @escaping @MainActor (BridgeAssistantEvent) -> Void
    ) async throws {
        if let voiceSocketTask,
           activeVoiceSessionID == sessionID,
           activeVoiceBaseURL == baseURL {
            self.voiceEventHandler = onEvent
            _ = voiceSocketTask
            return
        }

        await endVoiceStream()

        let wsURL = try makeWebSocketURL(baseURL: baseURL, sessionID: sessionID)
        let task = session.webSocketTask(with: wsURL)
        voiceSocketTask = task
        voiceEventHandler = onEvent
        activeVoiceSessionID = sessionID
        activeVoiceBaseURL = baseURL
        task.resume()

        let firstMessage = try await task.receive()
        guard try parseMessageType(firstMessage) == "assistant.bound" else {
            await endVoiceStream()
            throw BridgeClientError.invalidResponse(path: wsURL.path)
        }

        voiceReceiveTask = Task { [weak self, weak task] in
            guard let self, let task else { return }
            await self.receiveVoiceEvents(task: task)
        }
    }

    func sendAudioChunk(_ chunk: VoiceAudioChunkUpdate, sessionID: String, baseURL: URL) async throws {
        guard sessionID == activeVoiceSessionID,
              baseURL == activeVoiceBaseURL,
              let task = voiceSocketTask else {
            throw BridgeClientError.disconnected
        }

        try await sendVoiceEnvelope(
            [
                "type": "audio.chunk",
                "payload": [
                    "audio_base64": chunk.audioBase64,
                    "sequence": chunk.sequence,
                    "sample_rate_hz": chunk.sampleRateHz,
                    "channel_count": chunk.channelCount,
                    "is_silent": chunk.isSilent,
                ],
            ],
            over: task
        )
    }

    func commitAudio(sessionID: String, baseURL: URL) async throws {
        guard sessionID == activeVoiceSessionID,
              baseURL == activeVoiceBaseURL,
              let task = voiceSocketTask else {
            throw BridgeClientError.disconnected
        }

        try await sendVoiceEnvelope(
            [
                "type": "audio.commit",
                "payload": [:],
            ],
            over: task
        )
    }

    func endVoiceStream() async {
        voiceReceiveTask?.cancel()
        voiceReceiveTask = nil
        voiceSocketTask?.cancel(with: .goingAway, reason: nil)
        voiceSocketTask = nil
        activeVoiceSessionID = nil
        activeVoiceBaseURL = nil
        voiceEventHandler = nil
    }

    private func endpointURL(baseURL: URL, pathComponents: [String]) -> URL {
        pathComponents.reduce(baseURL) { partialURL, component in
            partialURL.appendingPathComponent(component)
        }
    }

    private func validate(response: URLResponse, url: URL) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw BridgeClientError.invalidResponse(path: url.path)
        }

        guard (200 ... 299).contains(httpResponse.statusCode) else {
            throw BridgeClientError.unsuccessfulStatusCode(path: url.path, statusCode: httpResponse.statusCode)
        }
    }

    private func makeWebSocketURL(baseURL: URL, sessionID: String) throws -> URL {
        let endpoint = endpointURL(baseURL: baseURL, pathComponents: ["assistant", "ws"])
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw BridgeClientError.invalidBaseURL
        }
        switch components.scheme?.lowercased() {
        case "http":
            components.scheme = "ws"
        case "https":
            components.scheme = "wss"
        case "ws", "wss":
            break
        default:
            throw BridgeClientError.invalidBaseURL
        }
        components.queryItems = [URLQueryItem(name: "session_id", value: sessionID)]
        guard let url = components.url else {
            throw BridgeClientError.invalidBaseURL
        }
        return url
    }

    private func sendVoiceEnvelope(_ envelope: [String: Any], over task: URLSessionWebSocketTask) async throws {
        let data = try JSONSerialization.data(withJSONObject: envelope, options: [])
        guard let text = String(data: data, encoding: .utf8) else {
            throw BridgeClientError.invalidMessage
        }
        try await task.send(.string(text))
    }

    private func parseMessageType(_ message: URLSessionWebSocketTask.Message) throws -> String {
        let data: Data
        switch message {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let rawData):
            data = rawData
        @unknown default:
            throw BridgeClientError.invalidMessage
        }

        let object = try JSONSerialization.jsonObject(with: data, options: [])
        guard let payload = object as? [String: Any],
              let type = payload["type"] as? String else {
            throw BridgeClientError.invalidMessage
        }
        return type
    }

    private func receiveVoiceEvents(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                let type = try parseMessageType(message)
                guard type != "assistant.bound" else {
                    continue
                }
                let data: Data
                switch message {
                case .string(let text):
                    data = Data(text.utf8)
                case .data(let rawData):
                    data = rawData
                @unknown default:
                    continue
                }

                let event = try decodeEvent(from: data)
                if let voiceEventHandler {
                    Task { @MainActor in
                        voiceEventHandler(event)
                    }
                }
                if case .completed = event {
                    await endVoiceStream()
                    break
                }
            } catch {
                await endVoiceStream()
                break
            }
        }
    }
}

private struct SessionListResponse: Decodable {
    let sessions: [BridgeSessionSummary]
}

private struct SessionBindingRequest: Encodable {
    let sessionID: String

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
    }
}

private struct SessionBindingResponse: Decodable {
    let sessionID: String?

    enum CodingKeys: String, CodingKey {
        case sessionID = "session_id"
    }
}
