import XCTest
@testable import GuevenCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fängt Anfragen ab, damit `URLSessionTransport` ohne Netz geprüft werden kann.
private final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse?, Data))?
    nonisolated(unsafe) static var seen: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen.append(request)
        let (resp, data) = Self.handler?(request) ?? (nil, Data())
        if let resp { client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class TransportTests: XCTestCase {
    private func transport() -> URLSessionTransport {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        StubProtocol.seen = []
        return URLSessionTransport(session: URLSession(configuration: c))
    }
    private let url = URL(string: "https://example.test/x")!

    func testResponseHelpers() {
        XCTAssertTrue(HTTPResponse(code: 200).isSuccessful)
        XCTAssertTrue(HTTPResponse(code: 299).isSuccessful)
        XCTAssertFalse(HTTPResponse(code: 199).isSuccessful)
        XCTAssertFalse(HTTPResponse(code: 300).isSuccessful)
        XCTAssertFalse(HTTPResponse(code: 429).isSuccessful)
        XCTAssertEqual(HTTPResponse(code: 200, body: Data("Grüße ✓".utf8)).text, "Grüße ✓")
        XCTAssertEqual(HTTPResponse(code: 200, body: Data([0xFF, 0x41])).text.last, "A", "Ungültiges UTF-8 darf nicht abstürzen")
        XCTAssertNil(HTTPResponse(code: 200).retryAfterSeconds)
    }

    func testRequestDefaults() {
        let r = HTTPRequest(url: url)
        XCTAssertEqual(r.method, "GET"); XCTAssertTrue(r.headers.isEmpty); XCTAssertNil(r.body)
    }

    func testSendsMethodHeadersAndBody() async throws {
        StubProtocol.handler = { req in (HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil), Data("ok".utf8)) }
        let t = transport()
        let r = try await t.send(HTTPRequest(url: url, method: "POST", headers: ["X-A": "1", "Content-Type": "application/json"], body: Data("{}".utf8)))
        XCTAssertEqual(r.code, 200); XCTAssertEqual(r.text, "ok")
        let seen = try XCTUnwrap(StubProtocol.seen.first)
        XCTAssertEqual(seen.httpMethod, "POST")
        XCTAssertEqual(seen.value(forHTTPHeaderField: "X-A"), "1")
        XCTAssertEqual(seen.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertFalse(seen.httpShouldHandleCookies, "Keine Cookies mitsenden")
    }

    func testParsesRetryAfterAndStatus() async throws {
        StubProtocol.handler = { req in (HTTPURLResponse(url: req.url!, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": " 17 "]), Data()) }
        let r = try await transport().send(HTTPRequest(url: url))
        XCTAssertEqual(r.code, 429); XCTAssertEqual(r.retryAfterSeconds, 17); XCTAssertFalse(r.isSuccessful)
    }

    func testRetryAfterAsDateIsIgnored() async throws {
        StubProtocol.handler = { req in (HTTPURLResponse(url: req.url!, statusCode: 503, httpVersion: nil, headerFields: ["Retry-After": "Wed, 21 Oct 2026 07:28:00 GMT"]), Data()) }
        let r = try await transport().send(HTTPRequest(url: url))
        XCTAssertEqual(r.code, 503); XCTAssertNil(r.retryAfterSeconds)
    }

    func testCookieFreeSessionConfiguration() {
        let c = URLSessionTransport.cookieFreeSession.configuration
        XCTAssertNil(c.httpCookieStorage)
        XCTAssertFalse(c.httpShouldSetCookies)
        XCTAssertEqual(c.httpCookieAcceptPolicy, .never)
        XCTAssertEqual(c.timeoutIntervalForRequest, 30)
    }
}
