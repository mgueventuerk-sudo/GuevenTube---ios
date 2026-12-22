import XCTest
@testable import GuevenTubeTV

final class GuevenTubeTVTests: XCTestCase {
    func testQRCodeRendersAndIsSquare() throws {
        let img = try XCTUnwrap(TVQRCode.render("https://www.google.com/device?user_code=ABCD-EFGH"))
        XCTAssertEqual(img.size.width, img.size.height)
        XCTAssertGreaterThan(img.size.width, 100)
    }

    func testDifferentTextsGiveDifferentCodes() throws {
        let a = try XCTUnwrap(TVQRCode.render("ABCD-EFGH")?.pngData())
        let b = try XCTUnwrap(TVQRCode.render("WXYZ-1234")?.pngData())
        XCTAssertNotEqual(a, b)
    }

    func testLongPayloadStillRenders() {
        XCTAssertNotNil(TVQRCode.render(String(repeating: "a", count: 300)))
    }

    func testNewPlaylistNameSkipsExistingNames() {
        XCTAssertEqual(tvNewPlaylistName([]), "Playlist 1")
        XCTAssertEqual(tvNewPlaylistName(["Playlist 2"]), "Playlist 1")
        XCTAssertEqual(tvNewPlaylistName(["Playlist 1", "Playlist 3"]), "Playlist 2")
        XCTAssertEqual(tvNewPlaylistName(["Playlist 1", "Playlist 2"]), "Playlist 3")
    }

    func testWorldKeyIsSharedWithPhone() {
        XCTAssertEqual(TVWorld.key, "appMode", "iPhone und Apple TV müssen denselben Schlüssel für Video/Musik nutzen")
    }
}
