import XCTest
@testable import HermesAssistant

@MainActor
final class PinnedSessionStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "PinnedSessionStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testInitRestoresPinnedSessionIDFromDefaults() {
        defaults.set("sess-main", forKey: PinnedSessionStore.defaultsKey)

        let store = PinnedSessionStore(defaults: defaults)

        XCTAssertEqual(store.pinnedSessionID, "sess-main")
    }

    func testClearPinnedSessionIDRemovesStoredValue() {
        defaults.set("sess-main", forKey: PinnedSessionStore.defaultsKey)
        let store = PinnedSessionStore(defaults: defaults)

        store.clearPinnedSessionID()

        XCTAssertNil(store.pinnedSessionID)
        XCTAssertNil(defaults.string(forKey: PinnedSessionStore.defaultsKey))
    }

    func testBindPersistsPinnedSessionIDAndRecordsBridgeBindCall() async throws {
        let bridgeClient = StubBridgeSessionClient()
        let store = PinnedSessionStore(defaults: defaults, bridgeClient: bridgeClient)
        let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8766"))

        try await store.bind(sessionID: "sess-main", baseURL: baseURL)

        XCTAssertEqual(store.pinnedSessionID, "sess-main")
        XCTAssertEqual(defaults.string(forKey: PinnedSessionStore.defaultsKey), "sess-main")
        XCTAssertEqual(bridgeClient.bindCalls, [.init(sessionID: "sess-main", baseURL: baseURL)])
    }

    func testRefreshSessionsUpdatesAvailableSessionsFromClient() async throws {
        let bridgeClient = StubBridgeSessionClient()
        bridgeClient.sessionsToReturn = [
            BridgeSessionSummary(id: "sess-main", title: "Main worker", source: "codex", status: "active"),
            BridgeSessionSummary(id: "sess-sidecar", title: "Sidecar", source: "codex", status: "idle"),
        ]
        let store = PinnedSessionStore(defaults: defaults, bridgeClient: bridgeClient)
        let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8766"))

        try await store.refreshSessions(baseURL: baseURL)

        XCTAssertEqual(store.availableSessions, bridgeClient.sessionsToReturn)
        XCTAssertEqual(bridgeClient.listCalls, [baseURL])
    }

    func testRefreshSessionsRehydratesPinnedSessionFromServerBindingWhenLocalStateMissing() async throws {
        let bridgeClient = StubBridgeSessionClient()
        bridgeClient.sessionsToReturn = [
            BridgeSessionSummary(id: "sess-main", title: "Main worker", source: "codex", status: "active"),
        ]
        bridgeClient.currentBindingToReturn = "sess-main"
        let store = PinnedSessionStore(defaults: defaults, bridgeClient: bridgeClient)
        let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8756"))

        try await store.refreshSessions(baseURL: baseURL)

        XCTAssertEqual(store.pinnedSessionID, "sess-main")
        XCTAssertEqual(defaults.string(forKey: PinnedSessionStore.defaultsKey), "sess-main")
    }
}

private final class StubBridgeSessionClient: BridgeSessionServing {
    struct BindCall: Equatable {
        let sessionID: String
        let baseURL: URL
    }

    var bindCalls: [BindCall] = []
    var sessionsToReturn: [BridgeSessionSummary] = []
    var listCalls: [URL] = []
    var currentBindingToReturn: String?

    func listSessions(baseURL: URL) async throws -> [BridgeSessionSummary] {
        listCalls.append(baseURL)
        return sessionsToReturn
    }

    func bindSession(sessionID: String, baseURL: URL) async throws {
        bindCalls.append(BindCall(sessionID: sessionID, baseURL: baseURL))
    }

    func currentBinding(baseURL: URL) async throws -> String? {
        currentBindingToReturn
    }
}
