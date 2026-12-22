import XCTest
@testable import GuevenTube

final class SmokeTests: XCTestCase {
    func testAppModuleLoads() { XCTAssertTrue(Bundle.main.bundlePath.hasSuffix(".app"), "Tests laufen nicht in der App") }
}
