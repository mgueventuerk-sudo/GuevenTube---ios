import XCTest
@testable import GuevenCore

final class ResolveDiagnosticsTests: XCTestCase {
    func testSanitizeDropsFreeText() {
        let s = ResolveDiagnostics.sanitize
        XCTAssertEqual(s("UNPLAYABLE – „Mein Titel“ von Kanal X ist gesperrt https://example.com/v=abc"), "UNPLAYABLE (technisch)")
        XCTAssertEqual(s("LOGIN_REQUIRED – Sign in to confirm you're not a bot"), "LOGIN_REQUIRED (Bot-Prüfung)")
        XCTAssertEqual(s("HTTP 403"), "HTTP 403")
        XCTAssertEqual(s("Zeitüberschreitung nach 12 s"), "Zeitüberschreitung")
        XCTAssertEqual(s("39 Formate, HLS, ohne Player-Skript"), "39 Formate, HLS, ohne Player-Skript")
        XCTAssertEqual(s("5 Formate, n-Parameter NICHT entschlüsselt (TypeError in https://x/base.js)"), "5 Formate, n-Parameter NICHT entschlüsselt")
        XCTAssertEqual(s("Signatur nicht entschlüsselt (geheim)"), "Signatur nicht entschlüsselt")
        XCTAssertEqual(s("irgendein Text von nutzer@example.com"), "anderer Fehler")
        XCTAssertEqual(ResolveDiagnostics.sanitizeTokenStatus("Fehler: https://x?token=abc"), "Fehler")
    }

    func testKeepsOnlyTheNewestEntries() {
        let log = ResolveDiagnostics()
        for i in 0..<(ResolveDiagnostics.capacity + 5) {
            log.record(date: Date(timeIntervalSince1970: 0), durationMs: Int64(i), success: true, route: "visionOS",
                       tokens: PoTokens(player: "", streaming: "GEHEIM", generated: true),
                       attempts: [ClientAttempt(label: "visionOS", outcome: .ok, detail: "1 Formate")])
        }
        XCTAssertEqual(log.entries.count, ResolveDiagnostics.capacity)
        XCTAssertEqual(log.entries.first?.durationMs, Int64(ResolveDiagnostics.capacity + 4))
        XCTAssertEqual(log.entries.first?.poToken, "nur Stream (erzeugt)")
        XCTAssertEqual(log.entries.first?.lines, ["✓ visionOS: 1 Formate"])
    }
}
