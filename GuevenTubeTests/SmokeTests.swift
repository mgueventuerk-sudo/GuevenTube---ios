import XCTest
@testable import GuevenTube

final class SmokeTests: XCTestCase {
    func testAppModuleLoads() { XCTAssertEqual(Bundle.main.bundleIdentifier, "de.gueventube.app", "Tests laufen nicht in der App") }
}
