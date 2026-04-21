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
        let bridgeClient = StubBridgeClient()
        let store = PinnedSessionStore(defaults: defaults, bridgeClient: bridgeClient)
        let baseURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8766"))

        try await store.bind(sessionID: "sess-main", baseURL: baseURL)

        XCTAssertEqual(store.pinnedSessionID, "sess-main")
        XCTAssertEqual(defaults.string(forKey: PinnedSessionStore.defaultsKey), "sess-main")
        XCTAssertEqual(bridgeClient.bindCalls, [.init(sessionID: "sess-main", baseURL: baseURL)])
    }
}

private final class StubBridgeClient: BridgeServing {
    struct BindCall: Equatable {
        let sessionID: String
        let baseURL: URL
    }

    var bindCalls: [BindCall] = []
    var sessionsToReturn: [BridgeSessionSummary] = []

    func decodeEvent(from data: Data) throws -> BridgeAssistantEvent {
        let decoder = JSONDecoder()
        return try decoder.decode(BridgeAssistantEvent.self, from: data)
    }

    func listSessions(baseURL: URL) async throws -> [BridgeSessionSummary] {
        sessionsToReturn
    }

    func bindSession(sessionID: String, baseURL: URL) async throws {
        bindCalls.append(BindCall(sessionID: sessionID, baseURL: baseURL))
    }
}
