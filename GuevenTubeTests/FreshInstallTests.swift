import XCTest
import GuevenCore
@testable import GuevenTube

final class FreshInstallTests: XCTestCase {
    /// Mit vorhandener Marker-Datei: Der echte Löschweg (SecItemDelete ohne Dienst) würde sonst den Schlüsselbund der Test-App leeren.
    @MainActor
    func testWipeRunsOnceAndSetsMarker() throws {
        let suite = "fresh-install-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        try "test-marker".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertNil(defaults.string(forKey: "install.marker.v1"))
        FreshInstall.wipeKeychainIfNeeded(defaults: defaults, markerFile: file)
        let marker = defaults.string(forKey: "install.marker.v1")
        XCTAssertNotNil(marker, "erster Start setzt den Marker")
        FreshInstall.wipeKeychainIfNeeded(defaults: defaults, markerFile: file)
        XCTAssertEqual(defaults.string(forKey: "install.marker.v1"), marker, "zweiter Start löscht nichts und ändert den Marker nicht")
    }

    /// Neuinstallation (weder UserDefaults noch Marker-Datei): Der Schlüsselbund wird geleert und beides neu angelegt.
    @MainActor
    func testFreshInstallWipesKeychainAndWritesMarker() throws {
        let suite = "fresh-install-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        // Ohne Signierung kann der Simulator den Schlüsselbund verweigern: dann entfällt nur die Prüfung des Eintrags.
        let keychain = KeychainSecretBackend()
        let key = "test.canary.\(UUID().uuidString)"
        defer { keychain.delete(key) }
        let stored = (try? keychain.write(key, Data("x".utf8))) != nil
        FreshInstall.wipeKeychainIfNeeded(defaults: defaults, markerFile: file)
        let marker = try XCTUnwrap(defaults.string(forKey: "install.marker.v1"))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), marker)
        if stored { XCTAssertEqual(keychain.read(key), .missing, "Alteintrag überlebt die Neuinstallation") }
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
