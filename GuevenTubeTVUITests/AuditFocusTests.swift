import XCTest

/// Audit: Fokus-Fallen mit der Siri Remote, ohne Abhängigkeit von Live-Inhalten (Ergebnisse werden nicht erwartet, nur Fokus-Wege).
final class AuditFocusTests: XCTestCase {
    override func setUp() { continueAfterFailure = true }
    private let remote = XCUIRemote.shared
    private let tabs = ["Start", "Suche", "Abos", "Mediathek", "Konto"]

    private func launch(tab: Int) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-tab", "\(tab)", "-appMode", "video"]
        app.launch()
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 30), "obere Leiste fehlt")
        return app
    }

    private func press(_ b: XCUIRemote.Button, _ times: Int = 1) {
        for _ in 0..<times { remote.press(b); Thread.sleep(forTimeInterval: 0.5) }
    }

    /// Die obere Leiste hat zwei Zeilen: Welt (Video | Musik) über den Reitern; beide gelten als „oben“.
    private func tabBarHasFocus(_ app: XCUIApplication) -> Bool {
        tabs.contains { app.buttons[$0].hasFocus } || app.buttons["Video"].firstMatch.hasFocus || app.buttons["Musik"].firstMatch.hasFocus
    }

    /// Runter in den Inhalt und wieder hinauf: der Fokus muss zur oberen Leiste zurückfinden (keine Falle).
    private func assertNoTrap(tab: Int, name: String) {
        let app = launch(tab: tab)
        press(.down, 6)
        press(.up, 12)
        XCTAssertTrue(tabBarHasFocus(app), "Fokus-Falle im Reiter \(name): kein Weg zurück zur oberen Leiste")
        XCTAssertEqual(app.state, .runningForeground, "App nach Fokus-Test nicht im Vordergrund (\(name))")
    }

    func testNoFocusTrapOnStart() { assertNoTrap(tab: 0, name: "Start") }
    func testNoFocusTrapOnSearch() { assertNoTrap(tab: 1, name: "Suche") }
    func testNoFocusTrapOnSubscriptions() { assertNoTrap(tab: 2, name: "Abos") }
    func testNoFocusTrapOnLibrary() { assertNoTrap(tab: 3, name: "Mediathek") }
    func testNoFocusTrapOnAccount() { assertNoTrap(tab: 4, name: "Konto") }

    /// Rechts/links über die ganze Leiste und zurück darf nie ins Leere laufen.
    func testHorizontalTabBarRoundTrip() {
        let app = launch(tab: 0)
        press(.right, 6); press(.left, 8)
        XCTAssertTrue(app.buttons["Start"].hasFocus, "Fokus kehrt nicht auf Start zurück")
    }

    /// Wahllose Tastenfolge (Stresstest): die App bleibt im Vordergrund.
    func testRandomRemoteInputKeepsAppAlive() {
        let app = launch(tab: 3)
        let keys: [XCUIRemote.Button] = [.down, .right, .select, .up, .left, .playPause, .down, .down, .up, .right]
        for _ in 0..<5 { for k in keys { press(k) } }
        XCTAssertEqual(app.state, .runningForeground, "App nach Tastenfolge beendet oder abgestürzt")
    }
}
