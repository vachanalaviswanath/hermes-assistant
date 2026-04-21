import Combine
import Foundation

@MainActor
final class DeskAssistantViewModel: ObservableObject {
    @Published private(set) var statusLabel = "Ready"
    @Published private(set) var liveSummaryText: String?
    @Published private(set) var completionCardText: String?
    @Published private(set) var transcriptPreviewText: String?

    func handle(_ event: BridgeAssistantEvent) {
        switch event {
        case let .progress(summary, _):
            statusLabel = "Working"
            liveSummaryText = summary
            completionCardText = nil
            transcriptPreviewText = nil
        case let .completed(summary, _):
            statusLabel = "Done"
            liveSummaryText = nil
            completionCardText = summary
            transcriptPreviewText = nil
        }
    }
}
