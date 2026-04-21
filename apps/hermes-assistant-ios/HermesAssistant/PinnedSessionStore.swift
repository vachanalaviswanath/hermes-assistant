import Combine
import Foundation

@MainActor
final class PinnedSessionStore: ObservableObject {
    static let defaultsKey = "deskAssistantPinnedSessionID"

    @Published private(set) var availableSessions: [BridgeSessionSummary] = []
    @Published private(set) var pinnedSessionID: String?

    private let defaults: UserDefaults
    private let bridgeClient: BridgeSessionServing

    init(defaults: UserDefaults = .standard, bridgeClient: BridgeSessionServing = BridgeClient()) {
        self.defaults = defaults
        self.bridgeClient = bridgeClient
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

    func refreshSessions(baseURL: URL) async throws {
        availableSessions = try await bridgeClient.listSessions(baseURL: baseURL)
        if pinnedSessionID == nil,
           let remoteBinding = try await bridgeClient.currentBinding(baseURL: baseURL) {
            setPinnedSessionID(remoteBinding)
        }
    }

    func bind(sessionID: String, baseURL: URL) async throws {
        try await bridgeClient.bindSession(sessionID: sessionID, baseURL: baseURL)
        setPinnedSessionID(sessionID)
    }
}
