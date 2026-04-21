import Foundation

struct BridgeSessionSummary: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let source: String
    let status: String
}

enum BridgeAssistantEventDecodingError: Error, Equatable, Sendable {
    case unsupportedEvent(String)
}

enum BridgeAssistantEvent: Equatable, Decodable, Sendable {
    case progress(summary: String, sessionID: String)
    case transcript(text: String, sessionID: String)
    case completed(summary: String, sessionID: String)
    case needsAttention(summary: String, sessionID: String)

    private enum CodingKeys: String, CodingKey {
        case type
        case payload
    }

    private enum PayloadKeys: String, CodingKey {
        case summary
        case text
        case sessionID = "session_id"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)

        let payload = try container.nestedContainer(keyedBy: PayloadKeys.self, forKey: .payload)
        let sessionID = try payload.decode(String.self, forKey: .sessionID)

        switch type {
        case "assistant.transcribing":
            self = .progress(summary: "Transcribing", sessionID: sessionID)
        case "assistant.transcript":
            let text = try payload.decode(String.self, forKey: .text)
            self = .transcript(text: text, sessionID: sessionID)
        case "assistant.progress", "assistant.tool":
            let summary = try payload.decode(String.self, forKey: .summary)
            self = .progress(summary: summary, sessionID: sessionID)
        case "assistant.completed":
            let summary = try payload.decode(String.self, forKey: .summary)
            self = .completed(summary: summary, sessionID: sessionID)
        case "assistant.needs_attention":
            let summary = try payload.decode(String.self, forKey: .summary)
            self = .needsAttention(summary: summary, sessionID: sessionID)
        default:
            throw BridgeAssistantEventDecodingError.unsupportedEvent(type)
        }
    }
}
