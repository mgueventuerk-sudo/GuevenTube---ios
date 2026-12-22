import XCTest
import AVFoundation
import MediaPlayer
@testable import GuevenCore
@testable import GuevenTubeTV

/// Audit: Teardown- und Parallelitätsschutz des Players. Kein Netz (Adresse zeigt auf einen toten lokalen Port).
@MainActor
final class AuditPlayerTVTests: XCTestCase {
    private let dead = "http://127.0.0.1:1/x"

    private func plan(_ url: String) -> PlaybackPlan {
        PlaybackPlan(source: .audioOnly(url: url), qualityLabel: "T", userAgent: "UA/1", throttled: false, isLive: false)
    }

    /// Apple TV ohne PO-Token: Nur-Ton mit HLS-Adresse beginnt mit HLS (auf dem iPhone ist HLS erst der Notweg).
    func testAudioOnlyWithHlsFallbackStartsWithHlsOnTV() {
        let pm = PlayerManager()
        var p = plan("\(dead)/ton")
        p.hlsFallbackUrl = "\(dead)/hls"
        pm.play(p)
        XCTAssertEqual(pm.plan?.source, .hls(url: "\(dead)/hls"))
        pm.stop()
    }

    /// 25 schnelle Wechsel: am Ende genau ein sauberer Leerlauf, kein Item, keine Sperrbildschirm-Infos.
    func testRapidPlayStopCyclesLeaveNoItemOrNowPlaying() {
        let pm = PlayerManager()
        for i in 0..<25 {
            pm.play(plan("\(dead)/\(i)"), info: .init(title: "t\(i)", artist: "a", artworkUrl: nil))
            pm.stop()
        }
        XCTAssertEqual(pm.state, .idle)
        XCTAssertNil(pm.player.currentItem, "Item nach Stopp noch geladen")
        XCTAssertNil(pm.plan)
        XCTAssertNil(MPNowPlayingInfoCenter.default().nowPlayingInfo)
    }

    /// Ein zweiter `play` ersetzt den ersten: nie zwei Ströme in einem Player, der Plan ist der neueste.
    func testPlayTwiceKeepsOnlyLatestPlan() {
        let pm = PlayerManager()
        pm.play(plan("\(dead)/1"))
        pm.play(plan("\(dead)/2"))
        XCTAssertEqual(pm.state, .loading)
        if case .audioOnly(let u) = pm.plan?.source { XCTAssertEqual(u, "\(dead)/2") } else { XCTFail("Plan nicht der neueste") }
        pm.stop()
    }

    /// Verspätete Fehler früherer Wechsel dürfen nach 25 Zyklen und Stopp keinen Fehlerzustand setzen.
    func testNoLateErrorAfterRapidCycles() async {
        let pm = PlayerManager()
        for i in 0..<25 { pm.play(plan("\(dead)/\(i)")); pm.stop() }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        XCTAssertEqual(pm.state, .idle, "verspäteter Fehler nach Wechselserie")
    }

    /// Retain-Zyklen: nach Benutzung und Freigabe muss die Instanz verschwinden.
    func testPlayerManagerDeallocatesAfterUse() async {
        weak var weakPM: PlayerManager?
        autoreleasepool {
            let pm = PlayerManager()
            weakPM = pm
            pm.play(plan(dead), info: .init(title: "t", artist: "a", artworkUrl: nil))
            pm.stop()
        }
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNil(weakPM, "PlayerManager wird gehalten (Retain-Zyklus oder Observer)")
    }

    /// Pause/Resume ohne geladenes Medium darf den Zustand nicht in „playing" setzen.
    func testResumeWithoutMediaStaysIdle() {
        let pm = PlayerManager()
        pm.resume()
        XCTAssertEqual(pm.state, .idle)
        pm.pause()
        XCTAssertEqual(pm.state, .idle)
    }
}
