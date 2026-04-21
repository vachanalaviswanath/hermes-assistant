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
}
