import XCTest
@testable import HermesAssistant

final class BridgeClientTests: XCTestCase {
    func testBridgeClientDecodesAssistantCompletedEvent() throws {
        let client = BridgeClient()
        let data = Data(#"{"type":"assistant.completed","payload":{"summary":"Build finished","session_id":"sess-main"}}"#.utf8)

        let event = try client.decodeEvent(from: data)

        XCTAssertEqual(
            event,
            .completed(summary: "Build finished", sessionID: "sess-main")
        )
    }

    func testBridgeClientThrowsForUnsupportedEventType() {
        let client = BridgeClient()
        let data = Data(#"{"type":"assistant.started","payload":{"summary":"Build started","session_id":"sess-main"}}"#.utf8)

        XCTAssertThrowsError(try client.decodeEvent(from: data)) { error in
            XCTAssertEqual(
                error as? BridgeAssistantEventDecodingError,
                .unsupportedEvent("assistant.started")
            )
        }
    }
}
