import XCTest
@testable import GuevenCore

final class ShareAndCopyTests: XCTestCase {
    private let id = "dQw4w9WgXcQ"

    func testVideoAndMusicLinks() {
        XCTAssertEqual(ShareURL.video(id)?.absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        XCTAssertEqual(ShareURL.music(id)?.absoluteString, "https://music.youtube.com/watch?v=dQw4w9WgXcQ")
    }

    func testLinksRoundTripThroughDeepLink() throws {
        for url in [try XCTUnwrap(ShareURL.video(id)), try XCTUnwrap(ShareURL.music(id))] {
            XCTAssertEqual(DeepLink.parse(url.absoluteString), .play(videoId: id, startSeconds: nil))
        }
    }

    func testInvalidIdsGiveNoLink() {
        for bad in ["", "kurz", "dQw4w9WgXcQ&x=1", "dQw4w9WgXc ", "dQw4w9WgXcQQ", "dQw4w9/gXcQ"] {
            XCTAssertNil(ShareURL.video(bad), bad)
            XCTAssertNil(ShareURL.music(bad), bad)
        }
    }

    func testPlainTextJoinsLinesWithoutTimestampsAndSkipsEmpty() {
        let lines = [TranscriptLine(startMs: 0, text: "Hallo "), TranscriptLine(startMs: 1000, text: "  "), TranscriptLine(startMs: 2000, text: "Welt")]
        XCTAssertEqual(Transcript.plainText(lines), "Hallo\nWelt")
        XCTAssertEqual(Transcript.plainText([]), "")
    }
}
