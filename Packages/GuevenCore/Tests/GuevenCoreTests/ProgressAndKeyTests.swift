import XCTest
@testable import GuevenCore

final class ProgressAndKeyTests: XCTestCase {
    func testKeyedIdsSurviveReorderAndStayUnique() {
        XCTAssertEqual(["a", "b", "a"].keyed { $0 }.map(\.id), ["a", "b", "a#1"])
        XCTAssertEqual(["b", "a"].keyed { $0 }.map(\.id), ["b", "a"])
    }

    func testProgressIsWrittenAtMostEveryFiveSeconds() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("d.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let store = DownloadStore(file: file)
        let id = await store.insert(DownloadRecord(id: 0, videoId: "v", title: "t", channelName: nil, thumbnailUrl: nil, channelId: nil,
                                                   kind: .video, qualityLabel: "720p", status: .running, createdAt: 0, updatedAt: 0))
        let before = await store.writeCount
        for i in 0..<100 {
            await store.setProgress(id, percent: i, downloadedBytes: Int64(i), totalBytes: 100, bytesPerSecond: 1, stage: "Wird geladen", now: 10_000 + Int64(i) * 100)
        }
        let after = await store.writeCount
        XCTAssertLessThanOrEqual(after - before, 2)
        let row = await store.get(id)
        XCTAssertEqual(row?.progressPercent, 99, "im Speicher immer aktuell")
        await store.setDone(id, location: "x", bytes: 100, now: 20_000)
        let done = await DownloadStore(file: file).get(id)
        XCTAssertEqual(done?.status, .done)
    }
}
