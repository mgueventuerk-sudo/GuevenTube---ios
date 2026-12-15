import XCTest
@testable import GuevenCore
@testable import GuevenTube

/// Audit: Wechsel Video ↔ Musik im `AppModel`. Alles läuft synchron und endet mit `closePlayer()`, bevor die Auflösung eine Anfrage senden kann.
@MainActor
final class AuditModeSwitchTests: XCTestCase {
    private func item(_ id: String) -> VideoItem { VideoItem(videoId: id, title: id, thumbnailUrl: "") }

    func testMusicThenVideoSwitchesContextAndOwnership() {
        let app = AppModel()
        app.play(item("song"), audioOnly: true, showPlayer: false, context: .music)
        XCTAssertTrue(app.isMusicPlayback(of: "song"))
        app.play(item("clip"))
        XCTAssertEqual(app.context, .video)
        XCTAssertEqual(app.current?.videoId, "clip")
        XCTAssertFalse(app.isMusicPlayback(of: "song"), "alter Musiktitel gilt weiter als laufend")
        XCTAssertFalse(app.isMusicPlayback(of: "clip"))
        app.closePlayer()
    }

    func testSameIdVideoIsNeverTreatedAsMusic() {
        let app = AppModel()
        app.play(item("x"), audioOnly: true, showPlayer: false, context: .music)
        app.play(item("x"))
        XCTAssertFalse(app.isMusicPlayback(of: "x"))
        app.closePlayer()
    }

    func testTwentyFiveAlternatingSwitchesEndInCleanIdle() {
        let app = AppModel()
        for i in 0..<25 {
            if i % 2 == 0 { app.play(item("s\(i)"), audioOnly: true, showPlayer: false, context: .music) }
            else { app.play(item("v\(i)")) }
        }
        app.closePlayer()
        XCTAssertNil(app.current); XCTAssertEqual(app.context, .video)
        XCTAssertEqual(app.player.state, .idle)
        XCTAssertNil(app.player.player.currentItem, "Item nach Wechselserie noch geladen")
        XCTAssertFalse(app.showPlayer)
    }
}
