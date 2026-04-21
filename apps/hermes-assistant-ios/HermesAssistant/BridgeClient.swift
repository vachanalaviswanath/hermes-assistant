import Foundation

protocol BridgeServing: AnyObject {
    func decodeEvent(from data: Data) throws -> BridgeAssistantEvent
}

protocol BridgeSessionServing: AnyObject {
    func listSessions(baseURL: URL) async throws -> [BridgeSessionSummary]
    func bindSession(sessionID: String, baseURL: URL) async throws
}

enum BridgeClientError: Error, Equatable, LocalizedError, Sendable {
    case invalidResponse(path: String)
    case unsuccessfulStatusCode(path: String, statusCode: Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse(let path):
            return "Bridge returned an invalid response for \(path)."
        case .unsuccessfulStatusCode(let path, let statusCode):
            return "Bridge request to \(path) failed with status \(statusCode)."
        }
    }
}

final class BridgeClient: BridgeServing, BridgeSessionServing {
    private let session: URLSession
    private let decoder: JSONDecoder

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
