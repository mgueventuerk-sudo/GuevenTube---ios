import XCTest
import AVFoundation
import MediaPlayer
@testable import GuevenCore
@testable import GuevenTube

/// Zustandsautomat und Item-Bau des gemeinsamen Players, ohne Netz (Adressen zeigen auf einen toten lokalen Port).
@MainActor
final class PlayerManagerTests: XCTestCase {
    private let dead = "http://127.0.0.1:1/x"

    private func plan(_ source: PlaybackSource, extra: [String: String] = [:]) -> PlaybackPlan {
        var p = PlaybackPlan(source: source, qualityLabel: "T", userAgent: "UA/1", throttled: false, isLive: false)
        p.extraHeaders = extra
        return p
    }

    func testHeadersContainAgentOriginRefererAndExtras() {
        let h = PlayerManager.headers(for: plan(.audioOnly(url: dead), extra: ["X-Test": "1"]))
        XCTAssertEqual(h["User-Agent"], "UA/1")
        XCTAssertNotNil(h["Origin"]); XCTAssertNotNil(h["Referer"])
        XCTAssertEqual(h["X-Test"], "1")
    }

    func testInvalidStreamUrlThrows() {
        XCTAssertThrowsError(try PlayerManager.asset("", plan: plan(.audioOnly(url: ""))))
    }

    func testMakeItemKeepsUrlForSingleStreams() async throws {
        for source in [PlaybackSource.audioOnly(url: dead), .progressive(url: dead, height: 360), .hls(url: dead)] {
            let item = try await PlayerManager.makeItem(for: plan(source))
            XCTAssertEqual((item.asset as? AVURLAsset)?.url.absoluteString, dead)
        }
    }

    func testStopResetsEverything() {
        let pm = PlayerManager()
        pm.play(plan(.audioOnly(url: dead)), info: .init(title: "t", artist: "a", artworkUrl: nil))
        XCTAssertEqual(pm.state, .loading)
        pm.stop()
        XCTAssertEqual(pm.state, .idle); XCTAssertEqual(pm.positionMs, 0); XCTAssertNil(pm.plan)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
    }

    func testStopDuringLoadNeverShowsLateError() async {
        let pm = PlayerManager()
        pm.play(plan(.audioOnly(url: dead)))
        pm.stop()
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        XCTAssertEqual(pm.state, .idle, "verspäteter Fehler nach dem Stopp")
    }

    /// Abgelaufene Adressen: Der Fehler geht an den Aufrufer statt in die Notwege.
    func testExpiredPlanAsksForRefreshInsteadOfFallingBack() async {
        let pm = PlayerManager()
        var asked: Int64?
        pm.onExpired = { position, _ in asked = position; return true }
        var p = plan(.audioOnly(url: ""))
        p.hlsFallbackUrl = dead
        p.expiresAtMs = 0
        pm.play(p, startAtMs: 7_000)
        for _ in 0..<50 where asked == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(asked, 7_000)
        XCTAssertEqual(pm.plan?.source, .audioOnly(url: ""), "kein Notweg bei abgelaufenen Adressen")
        pm.stop()
    }

    func testSeekAndSkipNeverGoBelowZero() {
        let pm = PlayerManager()
        pm.skip(byMs: -5_000)
        XCTAssertEqual(pm.positionMs, 0)
        pm.seek(toMs: 12_000); XCTAssertEqual(pm.positionMs, 12_000)
        pm.skip(byMs: -20_000); XCTAssertEqual(pm.positionMs, 0)
    }

    func testRateIsStoredAsDefaultRate() {
        let pm = PlayerManager()
        pm.setRate(1.5); XCTAssertEqual(pm.player.defaultRate, 1.5)
    }

    func testTrackCommandsToggleLockScreenButtons() {
        let pm = PlayerManager()
        let c = MPRemoteCommandCenter.shared()
        pm.trackCommands = (next: {}, previous: {})
        XCTAssertTrue(c.nextTrackCommand.isEnabled); XCTAssertTrue(c.previousTrackCommand.isEnabled)
        pm.trackCommands = nil
        XCTAssertFalse(c.nextTrackCommand.isEnabled); XCTAssertFalse(c.previousTrackCommand.isEnabled)
    }

    /// Nur-Ton mit HLS-Adresse bekommt einen Notweg: Scheitert der Tonstrom (hier ungültige Adresse, kein Netz), folgt HLS statt Fehler.
    func testAudioOnlyWithHlsFallbackFallsBackToHls() async {
        let pm = PlayerManager()
        var p = plan(.audioOnly(url: ""))
        p.hlsFallbackUrl = dead
        pm.play(p)
        for _ in 0..<50 where pm.plan?.source != .hls(url: dead) { try? await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(pm.plan?.source, .hls(url: dead), "kein HLS-Notweg für Nur-Ton")
        pm.stop()
    }
}
