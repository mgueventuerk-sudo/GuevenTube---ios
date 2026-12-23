import Foundation

/// Einstellungen des Kindermodus, soweit die Zeitsperre sie braucht.
public struct KidsSettings: Equatable, Sendable {
    public var kidsMode: Bool
    /// Stunde (1–23), ab der Pause ist; `0` = keine Schlafenszeit.
    public var kidsBedtimeHour: Int
    /// Tageslimit in Minuten; `0` = kein Limit.
    public var kidsDailyLimitMinutes: Int
    public init(kidsMode: Bool = false, kidsBedtimeHour: Int = 0, kidsDailyLimitMinutes: Int = 0) {
        self.kidsMode = kidsMode; self.kidsBedtimeHour = kidsBedtimeHour; self.kidsDailyLimitMinutes = kidsDailyLimitMinutes
    }
}

public struct KidsBlock: Equatable, Sendable { public var reason: String }

public protocol KidsUsageStore: Sendable {
    func load() async -> (day: Int, seconds: Int64)
    func save(day: Int, seconds: Int64) async
}

public actor InMemoryKidsUsageStore: KidsUsageStore {
    private var day = 0, seconds: Int64 = 0
    public init() {}
    public func load() -> (day: Int, seconds: Int64) { (day, seconds) }
    public func save(day: Int, seconds: Int64) { self.day = day; self.seconds = seconds }
}

/// Kindermodus-Zeiten: Tageslimit und Schlafenszeit. Ist eine Grenze erreicht, soll die Wiedergabe anhalten und eine Sperre
/// erscheinen; mit der Profil-PIN lässt sie sich für `unlockMs` aufheben. Ohne Kindermodus oder ohne Grenzen ist nichts aktiv.
public actor KidsTimeGuard {
    public static let tickMs: Int64 = 15_000
    public static let unlockMs: Int64 = 30 * 60 * 1000
    public static let bedtimeEndHour = 7
    /// So weit darf die Geräteuhr der durchlaufenden Uhr voraus sein (Zeitabgleich), bevor sie als vorgestellt gilt.
    public static let clockToleranceMs: Int64 = 5 * 60 * 1000

    private let usage: KidsUsageStore
    private let lock: ProfileLock
    private let calendar: Calendar
    private let nowMs: @Sendable () -> Int64
    private let monotonicMs: @Sendable () -> Int64
    /// Geräteuhr und durchlaufende Uhr beim ersten Blick (je App-Start).
    private var anchor: (wall: Int64, monotonic: Int64)?
    private var unlockedUntil: Int64 = 0
    /// Ein Takt nach dem anderen: sonst überschreibt ein paralleler Takt zwischen `load` und `save` die Zählung.
    private let gate = AsyncLimiter(1)
    public private(set) var block: KidsBlock?

    public init(usage: KidsUsageStore, profileLock: ProfileLock, calendar: Calendar = .current,
                nowMs: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
                monotonicMs: (@Sendable () -> Int64)? = nil) {
        self.usage = usage; self.lock = profileLock; self.calendar = calendar; self.nowMs = nowMs
        // `ContinuousClock` läuft im Ruhezustand weiter (`systemUptime` nicht: die Nacht sähe wie ein Vorstellen aus).
        let start = ContinuousClock.now
        self.monotonicMs = monotonicMs ?? { start.duration(to: .now).components.seconds * 1000 }
    }

    /// Geräteuhr, außer sie wurde seit dem App-Start vorgestellt: dann die Zeit, die wirklich vergangen ist.
    private func trustedNow(_ wall: Int64) -> Int64 {
        let monotonic = monotonicMs()
        guard let anchor else { self.anchor = (wall, monotonic); return wall }
        let expected = anchor.wall + (monotonic - anchor.monotonic)
        return wall > expected + Self.clockToleranceMs ? expected : wall
    }

    /// Ein Takt: Nutzung zählen (nur während der Wiedergabe) und Sperre neu bewerten.
    @discardableResult
    public func tick(settings: KidsSettings, playing: Bool, at now: Int64? = nil) async -> KidsBlock? {
        await gate.acquire()
        // Ein ausdrücklich übergebenes `at` gilt unverändert; nur die Geräteuhr wird auf Vorstellen geprüft.
        let wall: Int64, dayNow: Int64
        if let now { wall = now; dayNow = now } else { wall = nowMs(); dayNow = trustedNow(wall) }
        let today = Self.dayKey(dayNow, calendar: calendar)
        var state = await usage.load()
        // Nur ein späterer Tag setzt zurück: eine zurückgestellte Uhr schenkt keine neue Zeit.
        if today > state.day { state = (today, 0) }
        if settings.kidsMode && playing { state.seconds += Self.tickMs / 1000 }
        await usage.save(day: state.day, seconds: state.seconds)
        // Zurückgestellte Uhr verlängert die Freigabe nicht: höchstens `unlockMs` ab jetzt.
        unlockedUntil = min(unlockedUntil, wall + Self.unlockMs)
        block = Self.evaluate(settings, nowMs: wall, usedSeconds: state.seconds, unlockedUntil: unlockedUntil, calendar: calendar)
        let result = block
        await gate.release()
        return result
    }

    public func usedMinutesToday() async -> Int64 {
        let state = await usage.load()
        return Self.dayKey(trustedNow(nowMs()), calendar: calendar) > state.day ? 0 : state.seconds / 60
    }

    /// PIN prüfen; bei Erfolg für `unlockMs` frei. Rückgabe: Fehlermeldung oder `nil`.
    public func unlock(pin: String) async -> String? {
        switch await lock.verify(pin) {
        case .ok:
            unlockedUntil = nowMs() + Self.unlockMs
            block = nil
            return nil
        case .wrong: return "Falsche PIN."
        case .locked(let seconds): return "Zu viele Versuche – bitte \(seconds) s warten."
        }
    }

    public static func dayKey(_ nowMs: Int64, calendar: Calendar = .current) -> Int {
        let date = Date(timeIntervalSince1970: Double(nowMs) / 1000)
        return calendar.component(.year, from: date) * 1000 + (calendar.ordinality(of: .day, in: .year, for: date) ?? 0)
    }

    /// Rein und testbar: Ist gerade gesperrt, und warum?
    public static func evaluate(_ settings: KidsSettings, nowMs: Int64, usedSeconds: Int64, unlockedUntil: Int64, calendar: Calendar = .current) -> KidsBlock? {
        if !settings.kidsMode || nowMs < unlockedUntil { return nil }
        let hour = calendar.component(.hour, from: Date(timeIntervalSince1970: Double(nowMs) / 1000))
        let bedtime = settings.kidsBedtimeHour
        if bedtime > 0 && (hour >= bedtime || hour < bedtimeEndHour) { return KidsBlock(reason: "Schlafenszeit – bis \(bedtimeEndHour) Uhr ist Pause.") }
        let limit = settings.kidsDailyLimitMinutes
        if limit > 0 && usedSeconds >= Int64(limit) * 60 { return KidsBlock(reason: "Die Zeit für heute (\(limit) Minuten) ist aufgebraucht.") }
        return nil
    }
}
