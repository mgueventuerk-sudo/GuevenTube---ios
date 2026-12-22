import XCTest

/// Fernbedienungs-Tests im Apple-TV-Simulator: prüfen die Fokus-Wege, die auf dem Gerät Probleme machten.
final class GuevenTubeTVUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }
    private let remote = XCUIRemote.shared

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        return app
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    private func press(_ b: XCUIRemote.Button, _ times: Int = 1) {
        for _ in 0..<times { remote.press(b); Thread.sleep(forTimeInterval: 0.6) }
    }

    func testTopBarsExistAndStartIsFocused() {
        let app = launch(["-tab", "0", "-appMode", "video"])
        for t in ["Video", "Musik", "Start", "Suche", "Abos", "Mediathek", "Konto"] {
            XCTAssertTrue(app.buttons[t].waitForExistence(timeout: 30), "\(t) fehlt in der oberen Leiste")
        }
        XCTAssertTrue(app.buttons["Start"].hasFocus, "Start-Reiter hat zu Beginn keinen Fokus")
        snap("tv-start")
    }

    func testWorldBarReachableWithRemote() {
        let app = launch(["-tab", "0"]) // ohne -appMode: ein Startargument überdeckt sonst jede Änderung in den UserDefaults
        XCTAssertTrue(app.buttons["Musik"].firstMatch.waitForExistence(timeout: 30))
        press(.up, 2)
        XCTAssertTrue(app.buttons["Video"].firstMatch.hasFocus || app.buttons["Musik"].firstMatch.hasFocus, "Video|Musik-Leiste ist mit der Fernbedienung nicht erreichbar")
        press(.right)
        XCTAssertTrue(app.buttons["Musik"].firstMatch.hasFocus, "Fokus wandert nicht von Video zu Musik")
        press(.select)
        XCTAssertTrue(app.buttons["Musik"].firstMatch.isSelected, "Musik-Welt lässt sich nicht wählen")
        snap("tv-welt-musik")
        // Die Wahl wird gespeichert: zurück auf Video, sonst hängt der nächste Test ohne `-appMode` von der Reihenfolge ab.
        press(.left); press(.select)
        XCTAssertTrue(app.buttons["Video"].firstMatch.isSelected, "Zurück zur Video-Welt klappt nicht")
    }

    func testFocusWalksAcrossTabs() {
        let app = launch(["-tab", "0", "-appMode", "video"])
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 30))
        press(.right); XCTAssertTrue(app.buttons["Suche"].hasFocus, "Fokus: Start → Suche")
        press(.right); XCTAssertTrue(app.buttons["Abos"].hasFocus, "Fokus: Suche → Abos")
        press(.right); XCTAssertTrue(app.buttons["Mediathek"].hasFocus, "Fokus: Abos → Mediathek")
        press(.right); XCTAssertTrue(app.buttons["Konto"].hasFocus, "Fokus: Mediathek → Konto")
        press(.left, 4); XCTAssertTrue(app.buttons["Start"].hasFocus, "Fokus: zurück auf Start")
    }

    func testSearchShowsResults() {
        let app = launch(["-tab", "1", "-appMode", "video", "-screenshotQuery", "Daft Punk"])
        // Die Abschnittstitel erscheinen nur, wenn es Ergebnisse gibt.
        let any = app.staticTexts["suche.videos"].waitForExistence(timeout: 60) || app.staticTexts["suche.musik"].exists
        snap("tv-suche")
        XCTAssertTrue(any, "Suche zeigt keine Ergebnisse")
    }

    func testSearchShowsFixedResultsOffline() {
        let app = launch(["-tab", "1", "-appMode", "video", "-offlineMock", "YES", "-screenshotQuery", "egal"])
        XCTAssertTrue(app.staticTexts["Mock Ergebnis Eins"].waitForExistence(timeout: 30), "Fester Treffer fehlt")
        snap("tv-suche-offline")
    }

    func testAccountTabShowsSettings() {
        let app = launch(["-tab", "0", "-appMode", "video"])
        XCTAssertTrue(app.buttons["Konto"].waitForExistence(timeout: 30))
        press(.right, 4)
        XCTAssertTrue(app.buttons["Konto"].hasFocus, "Fokus erreicht Konto nicht")
        XCTAssertTrue(app.staticTexts["Kindermodus"].waitForExistence(timeout: 10), "Konto-Seite zeigt Einstellungen nicht")
        snap("tv-konto")
    }

    func testWorldSwitchChangesStartContent() {
        let app = launch(["-tab", "0"]) // ohne -appMode: ein Startargument überdeckt sonst jede Änderung in den UserDefaults
        XCTAssertTrue(app.buttons["Musik"].firstMatch.waitForExistence(timeout: 30))
        snap("tv-vorher")
        press(.up, 2); press(.right); press(.select)
        XCTAssertTrue(app.buttons["Musik"].firstMatch.isSelected)
        Thread.sleep(forTimeInterval: 5); snap("tv-nachher")
        press(.left); press(.select)
        XCTAssertTrue(app.buttons["Video"].firstMatch.isSelected, "Zurück zur Video-Welt klappt nicht")
    }

    func testMusicHomeLoads() {
        let app = launch(["-tab", "0", "-appMode", "music"])
        XCTAssertTrue(app.buttons["Musik"].firstMatch.waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 25)
        snap("tv-musik-start")
        XCTAssertTrue(app.buttons["Aktualisieren"].waitForExistence(timeout: 10), "Musik-Startseite wird nicht angezeigt")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testIdleMemoryAndCPU() {
        let app = launch(["-tab", "0"])
        XCTAssertTrue(app.buttons["Start"].waitForExistence(timeout: 30), "App startet nicht bis zur Leiste")
        let o = XCTMeasureOptions(); o.iterationCount = 3
        measure(metrics: [XCTMemoryMetric(application: app), XCTCPUMetric(application: app)], options: o) { Thread.sleep(forTimeInterval: 8) }
        XCTAssertEqual(app.state, .runningForeground)
    }
}
