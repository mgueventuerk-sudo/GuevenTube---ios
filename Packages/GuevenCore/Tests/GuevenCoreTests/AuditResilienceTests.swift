import XCTest
@testable import GuevenCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Audit: Fehlerverhalten ohne Live-Netz. Eigener URLProtocol-Stub (HTTP 401/403/429/500, Retry-After, kaputter Text).
private final class AuditStub: URLProtocol {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var headers: [String: String] = [:]
    nonisolated(unsafe) static var body = Data()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let r = HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: "HTTP/1.1", headerFields: Self.headers)!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class AuditResilienceTests: XCTestCase {
    private func transport(status: Int, headers: [String: String] = [:], body: String = "") -> URLSessionTransport {
        AuditStub.status = status; AuditStub.headers = headers; AuditStub.body = Data(body.utf8)
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [AuditStub.self]
        return URLSessionTransport(session: URLSession(configuration: c))
    }
    private let req = HTTPRequest(url: URL(string: "https://example.test/x")!)

    func testHttpErrorCodesAreReportedNotSuccessful() async throws {
        for code in [401, 403, 404, 429, 500, 503] {
            let r = try await transport(status: code, body: "{}").send(req)
            XCTAssertEqual(r.code, code); XCTAssertFalse(r.isSuccessful, "\(code) gilt als Erfolg")
        }
    }

    func testRetryAfterReadOnTooManyRequests() async throws {
        let r = try await transport(status: 429, headers: ["Retry-After": "7"]).send(req)
        XCTAssertEqual(r.code, 429); XCTAssertEqual(r.retryAfterSeconds, 7)
    }

    func testCorruptJsonThrowsParseErrorInsteadOfCrashing() {
        for bad in ["", "<html>Bot-Check</html>", "{\"a\":", "[1,2", "{\"a\":}", "\u{0}\u{1}"] {
            XCTAssertThrowsError(try JSONParser.parse(bad), "kein Fehler für: \(bad.debugDescription)")
        }
    }

    func testParsersTolerateEmptyAndUnexpectedStructure() throws {
        for json in ["{}", "[]", "null", "{\"contents\":42}", "{\"contents\":{\"x\":[null,1,\"a\"]}}"] {
            let root = try JSONParser.parse(json)
            XCTAssertTrue(InnerTubeParser.parseSearch(root).results.isEmpty, json)
            _ = InnerTubeParser.parseFeed(root, defaultShelfTitle: "t")
            XCTAssertTrue(InnerTubeParser.parseSubscriptionChannels(root).isEmpty, json)
        }
    }
}
