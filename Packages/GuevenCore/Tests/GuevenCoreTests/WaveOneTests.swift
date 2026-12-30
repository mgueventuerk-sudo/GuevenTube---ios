import XCTest
@testable import GuevenCore

final class WaveOneTests: XCTestCase {
    private func record(_ id: Int64, _ kind: DownloadKind, status: DownloadStatus = .done, file: String? = "a.mp4") -> DownloadRecord {
        var r = DownloadRecord(id: id, videoId: "v", title: "t", kind: kind, qualityLabel: "720p", status: status, createdAt: 0, updatedAt: 0)
        r.fileLocation = file
        return r
    }

    func testAudioOnlyPrefersAudioFileThenVideoFile() {
        let both = [record(1, .video), record(2, .audio)]
        XCTAssertEqual(OfflinePreference.record(videoId: "v", audioOnly: true, metered: false, in: both)?.id, 2)
        XCTAssertEqual(OfflinePreference.record(videoId: "v", audioOnly: true, metered: false, in: [record(1, .video)])?.id, 1)
    }

    func testVideoUsesLocalFileOnlyWhenMetered() {
        let video = [record(1, .video)]
        XCTAssertNil(OfflinePreference.record(videoId: "v", audioOnly: false, metered: false, in: video))
        XCTAssertEqual(OfflinePreference.record(videoId: "v", audioOnly: false, metered: true, in: video)?.id, 1)
        XCTAssertNil(OfflinePreference.record(videoId: "v", audioOnly: false, metered: true, in: [record(2, .audio)]))
    }

    func testUnfinishedSubtitleAndForeignRecordsAreIgnored() {
        let records = [record(1, .video, status: .running), record(2, .video, file: nil), record(3, .subtitle)]
        XCTAssertNil(OfflinePreference.record(videoId: "v", audioOnly: true, metered: true, in: records))
        XCTAssertNil(OfflinePreference.record(videoId: "w", audioOnly: true, metered: true, in: [record(4, .audio)]))
    }

    func testCellularLimit() {
        func h(_ setting: Int?, expensive: Bool = true, chosen: Bool = false, constrained: Bool = false, limit: Int? = 480) -> Int? {
            QualityPolicy.maxHeight(setting: setting, isConstrained: constrained, isExpensive: expensive, cellularLimit: limit, chosenForVideo: chosen)
        }
        XCTAssertEqual(h(nil), 480)
        XCTAssertEqual(h(360), 360)
        XCTAssertNil(h(nil, expensive: false))
        XCTAssertNil(h(nil, limit: nil))
        XCTAssertEqual(h(1080, chosen: true), 1080)
        XCTAssertEqual(h(1080, chosen: true, constrained: true), 480)
    }

    func testCellularSettingRoundTrip() {
        var s = AppSettings()
        XCTAssertEqual(s.cellularMaxResolution, .sd480)
        XCTAssertEqual(SettingsStore.parse([:]).cellularMaxResolution, .sd480)
        for value in [ResolutionTier?.none, .hd720, .sd480] {
            s.cellularMaxResolution = value
            XCTAssertEqual(SettingsStore.parse(SettingsStore.serialize(s)).cellularMaxResolution, value)
        }
    }

    func testSmartResumeSteps() {
        XCTAssertEqual(SmartResume.rewindMs(pausedMs: 29_999), 0)
        XCTAssertEqual(SmartResume.rewindMs(pausedMs: 30_000), 3_000)
        XCTAssertEqual(SmartResume.rewindMs(pausedMs: 3_600_000), 10_000)
    }

    func testSleepMarkerExpiresAndClears() {
        let store = InMemoryStringStore()
        let marker = SleepMarker(videoId: "v", title: "t", channelName: nil, thumbnailUrl: "u", positionMs: 5, audioOnly: true, music: false, atMs: 1_000)
        marker.save(store)
        XCTAssertEqual(SleepMarker.load(store, nowMs: 2_000), marker)
        XCTAssertNil(SleepMarker.load(store, nowMs: 1_000 + SleepMarker.maxAgeMs))
        SleepMarker.clear(store)
        XCTAssertNil(SleepMarker.load(store, nowMs: 2_000))
    }

    func testRestoredQueueContinuesWithoutPlaying() {
        func song(_ id: String) -> MusicSong { MusicSong(videoId: id, title: id, artists: nil, album: nil, thumbnailUrl: nil, durationSeconds: nil) }
        var queue = MusicQueueState()
        queue.restore(current: song("a"), upcoming: [song("b")], repeatMode: .all, radio: false)
        XCTAssertEqual(queue.current?.videoId, "a")
        XCTAssertEqual(queue.upcoming.map(\.videoId), ["b"])
        XCTAssertEqual(queue.repeatMode, .all)
        XCTAssertNil(queue.radioSeed)
        var rng = AnyRandom(seed: 1)
        XCTAssertEqual(queue.next(using: &rng).play?.videoId, "b")
        XCTAssertEqual(queue.next(using: &rng).play?.videoId, "a")
    }
}
