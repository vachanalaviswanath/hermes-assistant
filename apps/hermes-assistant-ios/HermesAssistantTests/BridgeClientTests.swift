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

    func testBridgeClientDecodesAssistantTranscriptEvent() throws {
        let client = BridgeClient()
        let data = Data(#"{"type":"assistant.transcript","payload":{"text":"run the smoke test","session_id":"sess-main"}}"#.utf8)

        let event = try client.decodeEvent(from: data)

        XCTAssertEqual(
            event,
            .transcript(text: "run the smoke test", sessionID: "sess-main")
        )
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

    func testBridgeClientBindSessionPostsExpectedPayload() async throws {
        HTTPStubURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.path, "/assistant/session-binding")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            XCTAssertEqual(
                String(data: try XCTUnwrap(requestBodyData(from: request)), encoding: .utf8),
                #"{"session_id":"sess-main"}"#
            )
            return (
                HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 204, httpVersion: nil, headerFields: nil)!,
                Data()
            )
        }

        let client = BridgeClient(session: makeStubbedSession())

        try await client.bindSession(
            sessionID: "sess-main",
            baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:8766"))
        )
    }

    func testBridgeClientListSessionsThrowsBridgeStatusErrorForNonSuccessResponse() async {
        HTTPStubURLProtocol.requestHandler = { request in
            (
                HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 503, httpVersion: nil, headerFields: nil)!,
                Data()
            )
        }

        let client = BridgeClient(session: makeStubbedSession())

        await XCTAssertThrowsErrorAsync(
            try await client.listSessions(baseURL: try XCTUnwrap(URL(string: "http://127.0.0.1:8766")))
        ) { error in
            XCTAssertEqual(
                error as? BridgeClientError,
                .unsuccessfulStatusCode(path: "/assistant/sessions", statusCode: 503)
            )
        }
    }

    private func makeStubbedSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HTTPStubURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private func XCTAssertThrowsErrorAsync<T>(
    _ expression: @autoclosure () async throws -> T,
    _ errorHandler: (Error) -> Void
) async {
    do {
        _ = try await expression()
        XCTFail("Expected expression to throw")
    } catch {
        errorHandler(error)
    }
}

private func requestBodyData(from request: URLRequest) -> Data? {
    if let httpBody = request.httpBody {
        return httpBody
    }

    guard let stream = request.httpBodyStream else {
        return nil
    }

    stream.open()
    defer { stream.close() }

    var data = Data()
    let bufferSize = 1024
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    defer { buffer.deallocate() }

    while stream.hasBytesAvailable {
        let read = stream.read(buffer, maxLength: bufferSize)
        guard read > 0 else { break }
        data.append(buffer, count: read)
    }

    return data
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
