import XCTest
@testable import HermesAssistant

final class BridgeClientTests: XCTestCase {
    override func tearDown() {
        HTTPStubURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testBridgeClientDecodesAssistantCompletedEvent() throws {
        let client = BridgeClient()
        let data = Data(#"{"type":"assistant.completed","payload":{"summary":"Build finished","session_id":"sess-main"}}"#.utf8)

        let event = try client.decodeEvent(from: data)

        XCTAssertEqual(
            event,
            .completed(summary: "Build finished", sessionID: "sess-main")
        )
    }

    func testBridgeClientThrowsForUnsupportedEventType() {
        let client = BridgeClient()
        let data = Data(#"{"type":"assistant.started","payload":{"summary":"Build started","session_id":"sess-main"}}"#.utf8)

        XCTAssertThrowsError(try client.decodeEvent(from: data)) { error in
            XCTAssertEqual(
                error as? BridgeAssistantEventDecodingError,
                .unsupportedEvent("assistant.started")
            )
        }
    }

    func testBridgeClientListSessionsDecodesSummaries() async throws {
        HTTPStubURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.path, "/assistant/sessions")
            return (
                HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!,
                Data(#"{"sessions":[{"id":"sess-main","title":"Main worker","source":"codex","status":"active"}]}"#.utf8)
            )
        }

        let client = BridgeClient(session: makeStubbedSession())

        let sessions = try await client.listSessions(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:8766")))

        XCTAssertEqual(
            sessions,
            [BridgeSessionSummary(id: "sess-main", title: "Main worker", source: "codex", status: "active")]
        )
    }

    private func makeStubbedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HTTPStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private final class HTTPStubURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let requestHandler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try requestHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
