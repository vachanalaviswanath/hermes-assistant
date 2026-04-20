import XCTest
@testable import HermesAssistant

final class BridgeClientTests: XCTestCase {
    func testAssistantCompletedEventDecodesSummaryAndSessionID() throws {
        let data = Data(#"{"type":"assistant.completed","payload":{"summary":"Build finished","session_id":"sess-main"}}"#.utf8)

        let event = try JSONDecoder().decode(BridgeAssistantEvent.self, from: data)

        XCTAssertEqual(
            event,
            .completed(summary: "Build finished", sessionID: "sess-main")
        )
    }
}
