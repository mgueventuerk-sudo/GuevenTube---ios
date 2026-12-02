import XCTest

/// Oberflächentests im iPhone-Simulator. Die Tests mit Netz (Suche, Wiedergabe) laufen gegen echtes YouTube.
final class GuevenTubeUITests: XCTestCase {
    override func setUp() { continueAfterFailure = true }

    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-modeHintSeen", "YES"] + args
        app.launch()
        return app
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testThreeRootTabsExist() {
        let app = launch(["-tab", "0"])
        for t in ["Start", "Suche", "Mediathek"] { XCTAssertTrue(app.tabBars.buttons[t].waitForExistence(timeout: 20), "Tab \(t) fehlt") }
        XCTAssertEqual(app.tabBars.buttons.count, 3, "höchstens 3 Wurzel-Tabs")
        snap("tabs")
    }

    func testModeSwitchVideoMusic() {
        let app = launch(["-tab", "0"])
        let music = app.segmentedControls.buttons["Musik"]
        XCTAssertTrue(music.waitForExistence(timeout: 20), "Video|Musik-Umschalter fehlt")
        music.tap(); XCTAssertTrue(music.isSelected); snap("modus-musik")
        app.segmentedControls.buttons["Video"].tap(); snap("modus-video")
    }

    func testTabsSwitchWithoutCrash() {
        let app = launch(["-tab", "0"])
        for t in ["Suche", "Mediathek", "Start", "Suche"] {
            app.tabBars.buttons[t].tap(); XCTAssertTrue(app.tabBars.buttons[t].isSelected, t)
        }
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testSearchShowsResults() {
        let app = launch(["-tab", "1", "-screenshotQuery", "Daft Punk"])
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 60), "Suche zeigt keine Ergebnisse")
        snap("suche")
    }

    func testVideoPlaybackStartsWithoutError() {
        let app = launch(["-tab", "0", "-screenshotPlay", "dQw4w9WgXcQ"])
        // „Auflösung X ms · Start Y ms“ erscheint erst, wenn das Video wirklich läuft (readyToPlay).
        let started = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'Start ' AND label CONTAINS ' ms'")).firstMatch
        let failed = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'gerade nicht laden' OR label CONTAINS 'Zeitüberschreitung'")).firstMatch
        let deadline = Date().addingTimeInterval(90)
        while Date() < deadline, !started.exists, !failed.exists { Thread.sleep(forTimeInterval: 2) }
        snap("video")
        XCTAssertFalse(failed.exists, "Wiedergabe fehlgeschlagen: \(failed.label)")
        XCTAssertTrue(started.exists, "Video startet nicht innerhalb von 90 s")
    }

    func testMusicPlaybackAndNext() {
        let app = launch(["-tab", "1", "-appMode", "music", "-screenshotQuery", "Daft Punk One More Time"])
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 60), "Musiksuche ohne Ergebnis")
        app.cells.firstMatch.tap()
        let mini = app.buttons["Player öffnen"]
        XCTAssertTrue(mini.waitForExistence(timeout: 90), "Mini-Player erscheint nicht")
        snap("musik-mini")
        let next = app.buttons["Nächster Titel"]
        if next.waitForExistence(timeout: 10) { next.tap() }
        XCTAssertTrue(mini.waitForExistence(timeout: 90), "Nach „Nächster Titel“ fehlt der Mini-Player")
        mini.tap()
        XCTAssertTrue(app.buttons["Wiederholen"].waitForExistence(timeout: 20), "Großer Musik-Player öffnet nicht")
        snap("musik-voll")
    }

    func testAccessibilityAuditStartAndSearch() throws {
        let app = launch(["-tab", "0"])
        XCTAssertTrue(app.tabBars.buttons["Start"].waitForExistence(timeout: 20))
        try app.performAccessibilityAudit()
        app.tabBars.buttons["Suche"].tap()
        try app.performAccessibilityAudit()
    }

    func testIdleMemoryAndCPU() {
        let app = launch(["-tab", "0"])
        _ = app.tabBars.buttons["Start"].waitForExistence(timeout: 20)
        let o = XCTMeasureOptions(); o.iterationCount = 3
        measure(metrics: [XCTMemoryMetric(application: app), XCTCPUMetric(application: app)], options: o) { Thread.sleep(forTimeInterval: 8) }
    }

    func testLaunchPerformance() {
        measure(metrics: [XCTApplicationLaunchMetric()]) { XCUIApplication().launch() }
    }
}
