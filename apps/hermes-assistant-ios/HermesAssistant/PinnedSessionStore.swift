import Combine
import Foundation

@MainActor
final class PinnedSessionStore: ObservableObject {
    static let defaultsKey = "deskAssistantPinnedSessionID"

    @Published private(set) var pinnedSessionID: String?

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.pinnedSessionID = defaults.string(forKey: Self.defaultsKey)
    }

    func setPinnedSessionID(_ sessionID: String) {
        pinnedSessionID = sessionID
        defaults.set(sessionID, forKey: Self.defaultsKey)
    }

    func clearPinnedSessionID() {
        pinnedSessionID = nil
        defaults.removeObject(forKey: Self.defaultsKey)
    }
}
