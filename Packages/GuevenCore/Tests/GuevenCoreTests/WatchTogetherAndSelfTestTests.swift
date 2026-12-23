import XCTest
@testable import GuevenCore

final class WatchTogetherTests: XCTestCase {
    private func tv(_ id: String? = "v", pos: Int64 = 10_000, playing: Bool = true, buffering: Bool = false, live: Bool = false) -> LinkPlayerState {
        var s = LinkPlayerState(); s.videoId = id; s.positionMs = pos; s.isPlaying = playing; s.isBuffering = buffering; s.isLive = live; return s
    }
    func testNothingWithoutTvVideo() { XCTAssertEqual(WatchTogether.plan(tv: tv(nil), localVideoId: "v", localPositionMs: 0, localPlaying: false), []) }
    func testOpenOtherVideoWithLatency() {
        XCTAssertEqual(WatchTogether.plan(tv: tv("x"), localVideoId: "v", localPositionMs: 0, localPlaying: true), [.open(videoId: "x", positionMs: 10_600)])
        XCTAssertEqual(WatchTogether.plan(tv: tv("x", playing: false), localVideoId: nil, localPositionMs: 0, localPlaying: false), [.open(videoId: "x", positionMs: 10_000)])
    }
    func testLiveOnlyOpens() {
        XCTAssertEqual(WatchTogether.plan(tv: tv("x", live: true), localVideoId: "v", localPositionMs: 0, localPlaying: true), [.open(videoId: "x", positionMs: 0)])
        XCTAssertEqual(WatchTogether.plan(tv: tv("x", live: true), localVideoId: "x", localPositionMs: 99, localPlaying: false), [])
    }
    func testDecodedStateClampsAbsurdTimes() throws {
        func decode(_ n: Int64) throws -> LinkPlayerState {
            try JSONDecoder().decode(LinkPlayerState.self, from: Data(#"{"videoId":"x","positionMs":\#(n),"durationMs":\#(n),"isPlaying":true}"#.utf8))
        }
        let high = try decode(.max), low = try decode(.min)
        XCTAssertEqual(high.positionMs, 1_000_000_000_000); XCTAssertEqual(high.durationMs, 1_000_000_000_000)
        XCTAssertEqual(low.positionMs, 0); XCTAssertEqual(low.durationMs, 0)
        XCTAssertFalse(WatchTogether.plan(tv: high, localVideoId: "x", localPositionMs: 0, localPlaying: true).isEmpty)
        XCTAssertEqual(WatchTogether.plan(tv: low, localVideoId: "x", localPositionMs: 0, localPlaying: true), [])
    }
    func testSeekOnlyBeyondTolerance() {
        XCTAssertEqual(WatchTogether.plan(tv: tv(), localVideoId: "v", localPositionMs: 12_600, localPlaying: true), [])           // genau 2000 → noch ok
        XCTAssertEqual(WatchTogether.plan(tv: tv(), localVideoId: "v", localPositionMs: 12_601, localPlaying: true), [.seekTo(positionMs: 10_600)])
        XCTAssertEqual(WatchTogether.plan(tv: tv(), localVideoId: "v", localPositionMs: 8_599, localPlaying: true), [.seekTo(positionMs: 10_600)])
    }
    func testPlayStateAndBuffering() {
        XCTAssertEqual(WatchTogether.plan(tv: tv(playing: false), localVideoId: "v", localPositionMs: 10_000, localPlaying: true), [.setPlaying(false)])
        XCTAssertEqual(WatchTogether.plan(tv: tv(pos: 50_000, playing: false), localVideoId: "v", localPositionMs: 0, localPlaying: true), [.seekTo(positionMs: 50_000), .setPlaying(false)])
        XCTAssertEqual(WatchTogether.plan(tv: tv(pos: 50_000, buffering: true), localVideoId: "v", localPositionMs: 0, localPlaying: false), [], "während der TV puffert: nichts tun")
    }
}
