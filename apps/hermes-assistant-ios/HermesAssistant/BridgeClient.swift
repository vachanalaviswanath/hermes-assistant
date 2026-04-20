import Foundation

protocol BridgeServing: AnyObject {
    func decodeEvent(from data: Data) throws -> BridgeAssistantEvent
}

final class BridgeClient: BridgeServing {
    private let decoder: JSONDecoder

    init(decoder: JSONDecoder = JSONDecoder()) {
        self.decoder = decoder
    }

    func decodeEvent(from data: Data) throws -> BridgeAssistantEvent {
        try decoder.decode(BridgeAssistantEvent.self, from: data)
    }
}
