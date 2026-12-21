import XCTest
@testable import GuevenTube

final class FreshInstallTests: XCTestCase {
    @MainActor
    func testWipeRunsOnceAndSetsMarker() {
        let suite = "fresh-install-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(defaults.string(forKey: "install.marker.v1"))
        FreshInstall.wipeKeychainIfNeeded(defaults: defaults)
        let marker = defaults.string(forKey: "install.marker.v1")
        XCTAssertNotNil(marker, "erster Start setzt den Marker")
        FreshInstall.wipeKeychainIfNeeded(defaults: defaults)
        XCTAssertEqual(defaults.string(forKey: "install.marker.v1"), marker, "zweiter Start löscht nichts und ändert den Marker nicht")
    }

    /// Gehen nur die UserDefaults verloren (Marker-Datei bleibt), wird der Marker wiederhergestellt statt die Anmeldung zu löschen.
    @MainActor
    func testLostDefaultsRestoreMarkerFromFile() throws {
        let suite = "fresh-install-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try "vorhanden".write(to: file, atomically: true, encoding: .utf8)
        FreshInstall.wipeKeychainIfNeeded(defaults: defaults, markerFile: file)
        XCTAssertEqual(defaults.string(forKey: "install.marker.v1"), "vorhanden")
    }
}
