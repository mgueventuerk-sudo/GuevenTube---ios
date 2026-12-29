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
        for p in ["/youtubei/v1/browse", "/youtubei/v1/next", "/tv"] {
            let r = try await OfflineMockTransport().send(req(p))
            XCTAssertEqual(r.code, 404, p)
        }
    }

    private func musicReq(_ path: String, query: String = "musik") -> HTTPRequest {
        var r = req(path); r.body = Data(#"{"context":{"client":{"clientName":"WEB_REMIX"}},"query":"\#(query)"}"#.utf8); return r
    }

    func testOtherQueriesHaveNoMusicHits() async throws {
        let r = try await OfflineMockTransport().send(musicReq("/youtubei/v1/search", query: "egal"))
        XCTAssertEqual(r.code, 404)
    }

    func testMusicSearchAndHomeAreParsableSongs() async throws {
        for p in ["/youtubei/v1/search", "/youtubei/v1/browse"] {
            let r = try await OfflineMockTransport().send(musicReq(p))
            let section = try XCTUnwrap(MusicParser.parseSections(try JSONParser.parse(r.body)).sections.first, p)
            let songs = section.items.compactMap { item -> MusicSong? in if case .song(let s) = item { return s }; return nil }
            XCTAssertEqual(songs.map(\.title), OfflineMockTransport.songTitles, p)
            XCTAssertEqual(songs.first?.durationSeconds, 60, p)
        }
    }

    func testPlayerAnswerYieldsLocalAudio() async throws {
        let r = try await OfflineMockTransport().send(req("/youtubei/v1/player"))
        let data = InnerTubeParser.parsePlayer(try JSONParser.parse(r.body))
        XCTAssertTrue(data.playability.isPlayable)
        let audio = try XCTUnwrap(DownloadQualityResolver.commonAudio(data.adaptiveFormats).first)
        let url = try XCTUnwrap(audio.url.flatMap(URL.init(string:)))
        XCTAssertTrue(url.isFileURL)
        XCTAssertEqual(try Data(contentsOf: url).count, 44 + 8_000 * 2 * 60)
    }
}
