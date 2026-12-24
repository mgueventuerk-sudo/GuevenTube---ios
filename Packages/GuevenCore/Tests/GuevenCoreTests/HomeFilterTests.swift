import XCTest
@testable import GuevenCore

final class HomeFilterTests: XCTestCase {
    private func video(_ id: String, channel: String? = nil, channelId: String? = nil, seconds: Int64? = 60, live: Bool = false) -> VideoItem {
        VideoItem(videoId: id, title: id, channelName: channel, channelId: channelId, thumbnailUrl: "", durationSeconds: seconds, isLive: live)
    }
    private func ids(_ shelves: [Shelf]) -> [[String]] { shelves.map { $0.items.map(\.videoId) } }

    func testWatchedHiddenAndEmptyShelvesDropped() {
        let shelves = [Shelf(title: "A", items: [video("a")]), Shelf(title: "B", items: [video("b"), video("c")])]
        XCTAssertEqual(ids(HomeFilter.apply(shelves, watched: ["a": 1, "b": 0.5])), [["b", "c"]])
    }

    func testAllWatchedStaysFilled() {
        let shelves = [Shelf(title: "A", items: [video("a")])]
        XCTAssertEqual(ids(HomeFilter.apply(shelves, watched: ["a": 1])), [["a"]])
    }

    func testTimeBudget() {
        let shelves = [Shelf(title: "A", items: [video("short", seconds: 300), video("long", seconds: 301),
                                                 video("unknown", seconds: nil), video("live", live: true)])]
        XCTAssertEqual(ids(HomeFilter.apply(shelves, maxMinutes: 5)), [["short"]])
    }

    func testHideVideoAndChannelAndUndo() {
        var hidden = HiddenContent()
        hidden.hide(video("a"))
        hidden.hideChannel(of: video("x", channel: "K", channelId: "UC1"))
        let shelves = [Shelf(title: "A", items: [video("a"), video("b", channel: "K", channelId: "UC1"),
                                                 video("c", channel: "K", channelId: "UC2"), video("d", channel: "K")])]
        XCTAssertEqual(ids(HomeFilter.apply(shelves, hidden: hidden)), [["c"]])
        hidden.unhide(videoId: "a")
        hidden.unhide(hidden.channels[0])
        XCTAssertEqual(HomeFilter.apply(shelves, hidden: hidden), shelves)
    }

    func testSubscriptionsFirstWithoutDuplicates() {
        let home = [Shelf(title: "A", items: [video("a"), video("b")])]
        XCTAssertEqual(ids(HomeFilter.subscriptionsFirst([video("b"), video("b"), video("s")], before: home)), [["b", "s"], ["a"]])
        XCTAssertEqual(HomeFilter.subscriptionsFirst([], before: home), home)
    }
}
