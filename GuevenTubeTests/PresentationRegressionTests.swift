import XCTest
import GuevenCore
@testable import GuevenTube

/// Regression: Ein Titelwechsel in der Musik-Warteschlange darf den offenen Player-Bildschirm nicht schließen
/// (auf Apple TV schloss er den Now-Playing-Bildschirm und der Fokus ging verloren).
@MainActor
final class PresentationRegressionTests: XCTestCase {
    private func song(_ id: String) -> MusicSong {
        MusicSong(videoId: id, title: "Titel \(id)", artists: "Künstler", album: nil, thumbnailUrl: nil, durationSeconds: 180)
    }

    private func make() -> (AppModel, MusicModel) {
        let app = AppModel()
        return (app, MusicModel(app: app))
    }

    func testTrackChangeKeepsOpenPlayerOpen() {
        let (app, music) = make()
        app.showPlayer = true
        music.play([song("aaaaaaaaaaa"), song("bbbbbbbbbbb"), song("ccccccccccc")])
        XCTAssertTrue(app.showPlayer, "Start eines Titels schloss den Player")
        music.next(); XCTAssertTrue(app.showPlayer, "„Nächster Titel“ schloss den Player")
        music.previous(); XCTAssertTrue(app.showPlayer, "„Vorheriger Titel“ schloss den Player")
        music.jumpToQueue(0); XCTAssertTrue(app.showPlayer, "Queue-Sprung schloss den Player")
        app.closePlayer()
    }

    func testStartFromListDoesNotOpenPlayer() {
        let (app, music) = make()
        XCTAssertFalse(app.showPlayer)
        music.play([song("aaaaaaaaaaa")])
        XCTAssertFalse(app.showPlayer, "Musik aus einer Liste darf den Vollbild-Player nicht öffnen")
        app.closePlayer()
    }

    func testCurrentFollowsQueueSynchronously() {
        let (app, music) = make()
        music.play([song("aaaaaaaaaaa"), song("bbbbbbbbbbb")])
        XCTAssertEqual(app.current?.videoId, "aaaaaaaaaaa")
        music.next()
        XCTAssertEqual(app.current?.videoId, "bbbbbbbbbbb")
        XCTAssertEqual(music.queue.current?.videoId, "bbbbbbbbbbb")
        app.closePlayer()
    }

    func testClosePlayerClearsEverything() {
        let (app, music) = make()
        music.play([song("aaaaaaaaaaa")])
        app.closePlayer()
        XCTAssertNil(app.current); XCTAssertFalse(app.showPlayer); XCTAssertEqual(app.player.state, .idle)
    }
}
