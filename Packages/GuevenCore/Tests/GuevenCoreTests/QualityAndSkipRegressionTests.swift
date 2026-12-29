import XCTest
@testable import GuevenCore

final class QualityAndSkipRegressionTests: XCTestCase {
    private let sponsor = SponsorSegment(uuid: "a", category: .sponsor, startMs: 30_000, endMs: 60_000)

    private func planner(_ segs: [SponsorSegment]) -> SponsorSkipPlanner {
        SponsorSkipPlanner(segments: segs, enabled: true, mode: { _ in .autoSkip })
    }

    func testRewindIntoSegmentIsNotSkippedAgain() {
        var p = planner([sponsor])
        _ = p.update(positionMs: 29_750)
        XCTAssertEqual(p.update(positionMs: 30_000), .seek(toMs: 60_000, segment: sponsor))
        _ = p.update(positionMs: 60_000)
        XCTAssertEqual(p.update(positionMs: 40_000), .showPrompt(sponsor))
        for ms in stride(from: Int64(40_250), to: 45_000, by: 250) { XCTAssertEqual(p.update(positionMs: ms), .none) }
        XCTAssertEqual(p.update(positionMs: 45_000), .hidePrompt)
        for ms in stride(from: Int64(45_250), to: 61_000, by: 250) { XCTAssertEqual(p.update(positionMs: ms), .none) }
    }

    func testLeavingClearsTheUserChoice() {
        var p = planner([sponsor])
        _ = p.update(positionMs: 1_000)
        _ = p.update(positionMs: 40_000)
        _ = p.update(positionMs: 61_000)
        _ = p.update(positionMs: 29_800) // zurück vor das Segment
        XCTAssertEqual(p.update(positionMs: 30_050), .seek(toMs: 60_000, segment: sponsor))
    }

    func testUndoToSegmentStartStays() {
        var p = planner([sponsor])
        XCTAssertEqual(p.update(positionMs: 30_000), .seek(toMs: 60_000, segment: sponsor))
        XCTAssertEqual(p.update(positionMs: 30_000), .none) // „Zurück“ vor der nächsten Meldung am Ziel
        _ = p.update(positionMs: 60_000)
        XCTAssertEqual(p.update(positionMs: 30_000), .showPrompt(sponsor))
        XCTAssertEqual(p.update(positionMs: 30_250), .none)
    }

    func testMaxHeightLimits() {
        XCTAssertNil(QualityPolicy.maxHeight(setting: nil, isConstrained: false))
        XCTAssertEqual(QualityPolicy.maxHeight(setting: nil, isConstrained: true), 480)
        XCTAssertEqual(QualityPolicy.maxHeight(setting: 360, isConstrained: true), 360)
        XCTAssertEqual(QualityPolicy.maxHeight(setting: 1080, isConstrained: false), 1080)
    }

    func testHiddenOrAudioOnlyCapsBitrate() {
        XCTAssertEqual(QualityPolicy.limits(maxHeight: 1080, audioOnly: false, videoVisible: true), .init(maxHeight: 1080, peakBitRate: 0))
        XCTAssertEqual(QualityPolicy.limits(maxHeight: 1080, audioOnly: false, videoVisible: false), .init(maxHeight: 360, peakBitRate: 1_000_000))
        XCTAssertEqual(QualityPolicy.limits(maxHeight: 240, audioOnly: true, videoVisible: true), .init(maxHeight: 240, peakBitRate: 1_000_000))
        XCTAssertEqual(QualityPolicy.maxEdge(height: 480), 854)
        XCTAssertEqual(QualityPolicy.maxEdge(height: 1080), 1920)
    }
}
