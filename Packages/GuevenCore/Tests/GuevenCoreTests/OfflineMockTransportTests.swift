import XCTest
@testable import GuevenCore

final class OfflineMockTransportTests: XCTestCase {
    private func req(_ path: String) -> HTTPRequest {
        HTTPRequest(url: URL(string: "https://www.youtube.com\(path)?prettyPrint=false")!, method: "POST", headers: [:], body: nil)
    }

    func testSearchReturnsParsableFixedResults() async throws {
        let r = try await OfflineMockTransport().send(req("/youtubei/v1/search"))
        XCTAssertTrue(r.isSuccessful)
        let page = InnerTubeParser.parseSearch(try JSONParser.parse(r.body))
        XCTAssertEqual(page.videos.map(\.videoId), OfflineMockTransport.videoIds)
        XCTAssertEqual(page.videos.map(\.title), OfflineMockTransport.titles)
    }

    func testEverythingElseIs404() async throws {
        for p in ["/youtubei/v1/browse", "/youtubei/v1/player", "/tv"] {
            let r = try await OfflineMockTransport().send(req(p))
            XCTAssertEqual(r.code, 404, p)
        }
    }
}
