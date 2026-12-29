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

    /// Folgt nach einem unspielbaren Titel nichts, steht der Grund als Hinweis da.
    func testUnplayableLastSongShowsNotice() throws {
        let (app, music) = make()
        NoticeCenter.shared.dismiss()
        music.play([song("aaaaaaaaaaa")])
        app.onUnplayable?(try XCTUnwrap(app.current))
        XCTAssertEqual(NoticeCenter.shared.text, "Der Titel lässt sich nicht abspielen.")
        NoticeCenter.shared.dismiss()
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
    // MARK: Wiedergabe-Kontext (Phase 1)

    func testVideoWithSameIdAsMusicIsNotMusic() {
        let (app, music) = make()
        music.play([song("aaaaaaaaaaa")])
        XCTAssertTrue(app.isMusicPlayback(of: "aaaaaaaaaaa"))
        app.play(VideoItem(videoId: "aaaaaaaaaaa", title: "Video", thumbnailUrl: "https://example.invalid/t.jpg"))
        XCTAssertFalse(app.isMusicPlayback(of: "aaaaaaaaaaa"), "Video mit gleicher ID galt als Musik")
        app.closePlayer()
        XCTAssertFalse(app.isMusicPlayback(of: "aaaaaaaaaaa"))
    }

    func testStreamOutlastsTrack() {
        // 5:22 laut YouTube Music, Strom 10:43: nach Titelende + 3 s gilt der Titel als beendet.
        XCTAssertTrue(MusicModel.streamOutlastsTrack(positionMs: 326_000, knownSeconds: 322, streamDurationMs: 643_000))
        XCTAssertFalse(MusicModel.streamOutlastsTrack(positionMs: 324_000, knownSeconds: 322, streamDurationMs: 643_000), "vor Ende + 3 s")
        XCTAssertFalse(MusicModel.streamOutlastsTrack(positionMs: 326_000, knownSeconds: 322, streamDurationMs: 400_000), "Strom nicht > 1,5-fach")
        XCTAssertFalse(MusicModel.streamOutlastsTrack(positionMs: 326_000, knownSeconds: nil, streamDurationMs: 643_000), "unbekannte Dauer")
        XCTAssertFalse(MusicModel.streamOutlastsTrack(positionMs: 326_000, knownSeconds: 0, streamDurationMs: 643_000))
    }

    func testRefillGateBlocksParallelRefillsOfSameSeed() {
        var gate = RefillGate()
        XCTAssertTrue(gate.begin(seed: "a", startWhenLoaded: false))
        XCTAssertFalse(gate.begin(seed: "a", startWhenLoaded: false), "zweiter Nachschub desselben Seeds")
        XCTAssertTrue(gate.begin(seed: "b", startWhenLoaded: false), "anderer Seed")
        XCTAssertTrue(gate.begin(seed: "a", startWhenLoaded: true), "Nachschub mit Start darf nie blockiert werden")
        gate.end(seed: "a")
        XCTAssertTrue(gate.begin(seed: "a", startWhenLoaded: false), "nach Ende wieder frei")
    }
}
