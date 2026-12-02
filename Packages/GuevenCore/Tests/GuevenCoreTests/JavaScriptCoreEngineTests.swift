import XCTest
@testable import GuevenCore

#if canImport(JavaScriptCore)
/// Echte JavaScriptCore-Engine (nur Apple-Systeme): der Weg, über den die Entschlüsselung des Player-Skripts läuft.
final class JavaScriptCoreEngineTests: XCTestCase {
    func testEvaluatesExpression() async throws {
        let e = try JavaScriptCoreEngine()
        let r = try await e.evaluate("6 * 7", timeoutMs: 5_000)
        XCTAssertEqual(r, "42")
    }

    func testSetGlobalIsVisibleToScript() async throws {
        let e = try JavaScriptCoreEngine()
        try await e.setGlobal("player", string: "äöü \"quote\" \n zeile")
        let r = try await e.evaluate("player.length + ':' + player.toUpperCase()", timeoutMs: 5_000)
        XCTAssertTrue(r.hasPrefix("\("äöü \"quote\" \n zeile".count):"), r)
    }

    func testStatePersistsBetweenCalls() async throws {
        let e = try JavaScriptCoreEngine()
        _ = try await e.evaluate("var counter = 1;", timeoutMs: 5_000)
        let r = try await e.evaluate("counter + 1", timeoutMs: 5_000)
        XCTAssertEqual(r, "2")
    }

    func testUndefinedAndNullBecomeEmptyString() async throws {
        let e = try JavaScriptCoreEngine()
        let u = try await e.evaluate("undefined", timeoutMs: 5_000)
        let n = try await e.evaluate("null", timeoutMs: 5_000)
        XCTAssertEqual(u, ""); XCTAssertEqual(n, "")
    }

    func testThrownErrorBecomesFailedAndIsTruncated() async throws {
        let e = try JavaScriptCoreEngine()
        do { _ = try await e.evaluate("throw new Error('boom')", timeoutMs: 5_000); XCTFail("Fehler erwartet") }
        catch JSEngineError.failed(let m) { XCTAssertTrue(m.contains("boom"), m) }
        let long = String(repeating: "x", count: 500)
        do { _ = try await e.evaluate("throw new Error('\(long)')", timeoutMs: 5_000); XCTFail("Fehler erwartet") }
        catch JSEngineError.failed(let m) { XCTAssertLessThanOrEqual(m.count, 160) }
    }

    func testSyntaxErrorBecomesFailed() async throws {
        let e = try JavaScriptCoreEngine()
        do { _ = try await e.evaluate("function (", timeoutMs: 5_000); XCTFail("Fehler erwartet") }
        catch JSEngineError.failed { }
    }

    func testClosedEngineRefusesWork() async throws {
        let e = try JavaScriptCoreEngine()
        e.close()
        do { _ = try await e.evaluate("1", timeoutMs: 5_000); XCTFail("Fehler erwartet") }
        catch JSEngineError.failed(let m) { XCTAssertTrue(m.contains("geschlossen"), m) }
        do { try await e.setGlobal("a", string: "b"); XCTFail("Fehler erwartet") }
        catch JSEngineError.failed { }
    }

    func testTimeoutClosesEngine() async throws {
        let e = try JavaScriptCoreEngine()
        // Beschäftigt den Thread 1,5 s (endet danach von selbst), das Zeitlimit liegt bei 100 ms.
        do { _ = try await e.evaluate("var t = Date.now(); while (Date.now() - t < 1500) {}; 1", timeoutMs: 100); XCTFail("Zeitüberschreitung erwartet") }
        catch JSEngineError.timeout { }
        do { _ = try await e.evaluate("1", timeoutMs: 1_000); XCTFail("Engine muss nach Zeitüberschreitung verworfen sein") }
        catch JSEngineError.failed { }
    }

    func testDeepRecursionWorksOnLargeStack() async throws {
        let e = try JavaScriptCoreEngine()
        // Das Player-Skript wird rekursiv analysiert; auf einem 512-KB-GCD-Thread bräche das ab.
        let r = try await e.evaluate("function d(n) { return n == 0 ? 0 : 1 + d(n - 1) }; d(5000)", timeoutMs: 20_000)
        XCTAssertEqual(r, "5000")
    }
}
#endif
