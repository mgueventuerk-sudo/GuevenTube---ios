import XCTest
@testable import GuevenCore

final class MusicRecommendationsTests: XCTestCase {
    private func song(_ id: String) -> MusicSong { MusicSong(videoId: id, title: "T\(id)", artists: nil, album: nil, thumbnailUrl: nil, durationSeconds: nil) }

    func testOneSectionPerSeedWithoutLikedSeedsOrDuplicates() {
        let out = MusicRecommendations.sections(seeds: [song("a"), song("b")],
                                                radios: [[song("a"), song("x"), song("liked"), song("y")], [song("x"), song("z")]],
                                                excluding: ["liked"])
        XCTAssertEqual(out.map(\.title), ["Weil du „Ta“ magst", "Weil du „Tb“ magst"])
        XCTAssertEqual(out[0].items, [.song(song("x")), .song(song("y"))])
        XCTAssertEqual(out[1].items, [.song(song("z"))], "x steht schon im ersten Abschnitt")
    }

    func testEmptySectionsAreDroppedAndLimitApplies() {
        let many = (0..<30).map { song("s\($0)") }
        let out = MusicRecommendations.sections(seeds: [song("a"), song("b")], radios: [many, [song("s1")]], excluding: [], perSection: 5)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].items.count, 5)
    }

    func testNoSeedsGiveNoSections() {
        XCTAssertTrue(MusicRecommendations.sections(seeds: [], radios: [], excluding: []).isEmpty)
    }
}
