import Combine
import Foundation

@MainActor
final class DeskAssistantViewModel: ObservableObject {
    @Published private(set) var statusLabel = "Ready"
    @Published private(set) var completionCardText: String?

    func handle(_ event: BridgeAssistantEvent) {
        switch event {
        case let .completed(summary, _):
            statusLabel = "Done"
            completionCardText = summary
        }
    }
}
