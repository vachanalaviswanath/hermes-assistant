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
}
