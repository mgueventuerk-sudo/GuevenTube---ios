import XCTest
@testable import GuevenCore

final class DownloadAutomationTests: XCTestCase {
    private func rec(_ id: Int64, _ video: String, kind: DownloadKind = .video, status: DownloadStatus = .done, size: Int64 = 100) -> DownloadRecord {
        DownloadRecord(id: id, videoId: video, title: "T", kind: kind, qualityLabel: "Q", status: status, fileSizeBytes: size, createdAt: id, updatedAt: id)
    }
    private func seen(_ video: String, _ position: Int64, at: Int64 = 1000) -> WatchProgressEntry {
        WatchProgressEntry(videoId: video, positionMs: position, durationMs: 100_000, updatedAt: at, title: nil, channelName: nil, thumbnailUrl: nil)
    }
    private func item(_ id: String, live: Bool = false) -> VideoItem {
        VideoItem(videoId: id, title: id, thumbnailUrl: "", isLive: live)
    }

    func testDefaultsAreOffAndRoundTrip() {
        let store = InMemoryStringStore()
        XCTAssertFalse(DownloadAutomation.load(store).deleteWatched)
        XCTAssertFalse(DownloadAutomation.load(store).autoDownload)
        var a = DownloadAutomation(); a.autoDownload = true; a.channels = ["UC1": "Eins"]
        a.save(store)
        XCTAssertEqual(DownloadAutomation.load(store), a)
    }

    func testOnlyWatchedFinishedVideosAreDeleted() {
        let records = [rec(1, "a"), rec(2, "half"), rec(3, "new"), rec(4, "a", kind: .audio), rec(5, "a", status: .failed), rec(2000, "old")]
        let progress = [seen("a", 99_000), seen("half", 50_000), seen("old", 100_000, at: 10)]
        XCTAssertEqual(DownloadAutomation.watchedToDelete(records, progress: progress, budgetBytes: 0).map(\.id), [1])
    }

    func testBudgetStopsAsSoonAsItFits() {
        let records = [rec(2, "b"), rec(1, "a"), rec(3, "unseen")]
        let progress = [seen("a", 100_000), seen("b", 100_000)]
        XCTAssertEqual(DownloadAutomation.watchedToDelete(records, progress: progress, budgetBytes: 250).map(\.id), [1])
        XCTAssertTrue(DownloadAutomation.watchedToDelete(records, progress: progress, budgetBytes: 300).isEmpty)
        XCTAssertEqual(DownloadAutomation.watchedToDelete(records, progress: progress, budgetBytes: 1).map(\.id), [1, 2])
    }

    func testNewVideosFirstRunOnlyRemembersPerChannel() {
        let store = InMemoryStringStore()
        XCTAssertTrue(DownloadAutomation.newVideos(channelId: "UC1", feed: [item("a")], store: store).isEmpty)
        XCTAssertTrue(DownloadAutomation.newVideos(channelId: "UC2", feed: [item("x")], store: store).isEmpty)
        let fresh = DownloadAutomation.newVideos(channelId: "UC1", feed: [item("live", live: true), item("b"), item("a")], store: store)
        XCTAssertEqual(fresh.map(\.videoId), ["b"])
    }
}
