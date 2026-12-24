import XCTest
@testable import GuevenCore

final class KidsAllowlistAndBackupTests: XCTestCase {
    private func video(_ id: String, channel: String? = nil, channelId: String? = nil) -> VideoItem {
        VideoItem(videoId: id, title: id, channelName: channel, channelId: channelId, thumbnailUrl: "https://x/\(id)")
    }
    private var restricted: AppSettings {
        var s = AppSettings()
        s.kidsMode = true; s.kidsAllowedOnly = true
        s.kidsAllowlist.toggle(.init(channelId: "UC1", name: "K"))
        s.kidsAllowlist.toggle(.init(id: "p", title: "P", videos: [video("inList")]))
        return s
    }

    func testAllowsOnlyApproved() {
        let s = restricted
        XCTAssertTrue(s.kidsAllows(video("a", channelId: "UC1")))
        XCTAssertTrue(s.kidsAllows(video("inList")))
        XCTAssertFalse(s.kidsAllows(video("b", channel: "K")))
        XCTAssertFalse(s.kidsAllows(video("c", channelId: "UC2")))
        var off = s; off.kidsMode = false
        XCTAssertTrue(off.kidsAllows(video("c")))
    }

    func testChannelPageVideos() {
        let list = restricted.kidsAllowlist
        let out = list.videos([video("own"), video("named", channel: "K"), video("other", channel: "X"), video("foreign", channelId: "UC2")], fromChannel: "UC1")
        XCTAssertEqual(out.map(\.videoId), ["own", "named"])
        XCTAssertTrue(out.allSatisfy(list.allows))
        XCTAssertTrue(list.videos([video("own")], fromChannel: "UC2").isEmpty)
    }

    func testSettingsRoundTrip() {
        let s = restricted
        XCTAssertEqual(SettingsStore.parse(SettingsStore.serialize(s)), s)
        var broken = SettingsStore.serialize(s); broken[SettingsKey.kidsAllowlist] = "kaputt"
        XCTAssertFalse(SettingsStore.parse(broken).kidsAllows(video("inList")))
    }

    func testBackupNeverChangesLocks() throws {
        var b = Backup()
        b.settings = [SettingsKey.kidsMode: "false", SettingsKey.kidsAllowedOnly: "false", SettingsKey.kidsAllowlist: "{}",
                      SettingsKey.remoteConfigUrl: "https://evil", SettingsKey.hideWatched: "false"]
        let result = try Backup.decode(b.encoded()).applying(to: restricted)
        XCTAssertNotNil(result.kidsRestriction)
        XCTAssertEqual(result.kidsAllowlist, restricted.kidsAllowlist)
        XCTAssertNil(result.remoteConfigUrl)
        XCTAssertFalse(result.hideWatched)
    }

    func testBackupExportRestoreAndValidation() async throws {
        let source = LocalLibrary()
        await source.subscribe(channelId: "UC1", name: "K", avatarUrl: nil)
        await source.addToWatchLater(video("a"))
        await source.addToWatchLater(video("b"))
        let made = await Backup.make(settings: restricted, library: source, hidden: HiddenContent(), groups: ChannelGroups())
        XCTAssertNil(made.settings[SettingsKey.kidsMode])
        let target = LocalLibrary()
        try await Backup.decode(made.encoded()).restore(into: target)
        let ids = await target.watchLaterItems().map(\.videoId)
        XCTAssertEqual(Set(ids), ["a", "b"])
        let subs = await target.subscribedChannelIds()
        XCTAssertEqual(subs, ["UC1"])
        XCTAssertThrowsError(try Backup.decode(Data("{}".utf8)))
    }

    func testWatchStatsAndGroups() {
        var stats = WatchStats()
        stats.add(seconds: 30, channel: "A", day: 1); stats.add(seconds: 45, channel: "B", day: 2); stats.add(seconds: 30, channel: "A", day: 2)
        XCTAssertEqual(stats.topChannels(days: [1, 2]).map(\.name), ["A", "B"])
        for day in 3...50 { stats.add(seconds: 1, channel: nil, day: day) }
        XCTAssertEqual(stats.days.count, WatchStats.keptDays)

        var groups = ChannelGroups()
        groups.toggle("UC1", in: "Technik")
        XCTAssertTrue(groups.contains("UC1", in: "Technik"))
        groups.toggle("UC1", in: "Technik")
        XCTAssertTrue(groups.groups.isEmpty)
    }
}
