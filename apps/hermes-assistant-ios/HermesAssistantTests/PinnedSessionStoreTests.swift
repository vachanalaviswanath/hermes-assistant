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
}
