import Foundation

/// Fehlversuche der PIN (rein, testbar). Nach `maxFailures` Fehlern folgt eine Sperre; jede weitere Sperre verdoppelt die
/// Dauer bis `maxLockMs`. Erst eine richtige PIN setzt alles zurück.
public struct PinAttempts: Equatable, Sendable {
    public static let maxFailures = 5
    public static let baseLockMs: Int64 = 30_000
    public static let maxLockMs: Int64 = 60 * 60 * 1000
    private static let maxLevel: Int64 = 64

    public var failures = 0
    public var lockouts = 0
    public var lockedUntilMs: Int64 = 0
    /// Monotone Laufzeit (ms seit Systemstart) beim Beginn der Sperre; `nil` bei älteren Zählern.
    public var lockedAtUptimeMs: Int64?
    /// Kennung des Systemstarts, zu dem [lockedAtUptimeMs] gehört; `nil`, wenn unbekannt.
    public var lockedBootId: String?

    public init(failures: Int = 0, lockouts: Int = 0, lockedUntilMs: Int64 = 0, lockedAtUptimeMs: Int64? = nil,
                lockedBootId: String? = nil) {
        self.failures = failures; self.lockouts = lockouts; self.lockedUntilMs = lockedUntilMs; self.lockedAtUptimeMs = lockedAtUptimeMs
        self.lockedBootId = lockedBootId
    }

    public static func lockDurationMs(level: Int) -> Int64 {
        if level >= 8 { return maxLockMs }
        return min(baseLockMs << Int64(max(level - 1, 0)), maxLockMs)
    }

    /// Verbleibende Sperrzeit; höchstens die Dauer der aktuellen Stufe (zurückgestellte Uhr ≠ Dauersperre).
    /// Mit [uptime] muss die Dauer zusätzlich nach der monotonen Laufzeit vergangen sein (vorgestellte Uhr hebt die Sperre
    /// nicht auf). Nach einem Neustart (andere Startkennung oder kleinere Laufzeit) zählt nur die Wanduhr.
    public func remainingLockMs(now: Int64, uptime: Int64? = nil, bootId: String? = nil) -> Int64 {
        let cap = lockouts > 0 ? Self.lockDurationMs(level: lockouts) : 0
        let wall = min(max(lockedUntilMs - now, 0), cap)
        guard let uptime, let start = lockedAtUptimeMs, uptime >= start, lockedBootId == bootId else { return wall }
        return max(wall, max(cap - (uptime - start), 0))
    }

    public func afterFailure(now: Int64, uptime: Int64? = nil, bootId: String? = nil) -> PinAttempts {
        let failed = failures + 1
        if failed < Self.maxFailures { var copy = self; copy.failures = failed; return copy }
        let level = lockouts + 1
        return PinAttempts(failures: 0, lockouts: level, lockedUntilMs: now + Self.lockDurationMs(level: level), lockedAtUptimeMs: uptime,
                           lockedBootId: uptime == nil ? nil : bootId)
    }

    /// `fehler:sperren:bis` und, falls bekannt, `:laufzeitBeimSperren[:startkennung]`.
    public func encode() -> String {
        let base = "\(failures):\(lockouts):\(lockedUntilMs)"
        guard let up = lockedAtUptimeMs else { return base }
        return lockedBootId.map { "\(base):\(up):\($0)" } ?? "\(base):\(up)"
    }

    /// Unlesbarer Zähler gilt nicht als „keine Fehler“: der nächste Fehlversuch sperrt (fail-closed).
    public static func decode(_ raw: String?) -> PinAttempts {
        guard let raw else { return PinAttempts() }
        var fields = raw.split(separator: ":", omittingEmptySubsequences: false)
        var bootId: String?
        if fields.count == 5, UUID(uuidString: String(fields[4])) != nil { bootId = String(fields.removeLast()) }
        let parts = fields.compactMap { Int64($0) }
        if !(3...4).contains(fields.count) || parts.count != fields.count || parts.contains(where: { $0 < 0 }) {
            return PinAttempts(failures: maxFailures - 1)
        }
        return PinAttempts(failures: Int(min(parts[0], Int64(maxFailures))), lockouts: Int(min(parts[1], maxLevel)), lockedUntilMs: parts[2],
                           lockedAtUptimeMs: parts.count == 4 ? parts[3] : nil, lockedBootId: bootId)
    }
}

/// Ablage für Profil-PIN und Zähler (iOS: Keychain für Geheimnisse, UserDefaults für den Rest).
public protocol ProfileLockStore: Sendable {
    /// `nil`, wenn der Eintrag fehlt **oder** nicht lesbar ist.
    func secret(_ key: String) async -> String?
    /// `true`, auch wenn der Eintrag gerade nicht lesbar ist.
    func hasSecretEntry(_ key: String) async -> Bool
    func putSecret(_ key: String, _ value: String) async
    func removeSecret(_ key: String) async
    func plain(_ key: String) async -> String?
    /// `nil`-Wert entfernt den Schlüssel.
    func putPlain(_ values: [String: String?]) async
}

/// Profil-PIN und Kindermodus. Die PIN wird nie gespeichert, nur ein gesalzener PBKDF2-Hash (120 000 Runden). Nach 5
/// Fehlversuchen Sperre mit wachsender Dauer (30 s … 1 h); Zähler und Sperrzeit überstehen einen Neustart.
/// Fail-closed: Ist ein PIN-Eintrag vorhanden, aber nicht lesbar, gilt das Profil als gesperrt – nie als „ohne PIN“.
public actor ProfileLock {
    public enum VerifyResult: Equatable, Sendable { case ok, wrong, locked(seconds: Int64) }
    public struct InvalidPin: Error, Equatable {}
    /// Der Schlüsselbund hat die PIN nicht gespeichert.
    public struct StorageFailed: Error, Equatable { public init() {} }

    static let keyPin = "profile.pin"
    static let keyPinConfigured = "profile.pin.configured"
    static let keyAttempts = "profile.pin.attempts"
    static let flagSet = "1"
    public static let defaultIterations = 120_000
    static let unreadableRetrySeconds: Int64 = 30

    private let store: ProfileLockStore
    private let clock: @Sendable () -> Int64
    /// Monotone Laufzeit in ms inklusive Ruhezustand (unabhängig von der einstellbaren Uhr, beginnt beim Systemstart neu).
    private let uptime: @Sendable () -> Int64
    private let bootId: @Sendable () -> String?
    private let gate = AsyncLimiter(1)
    private let iterations: Int

    public init(store: ProfileLockStore, clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
                uptime: @escaping @Sendable () -> Int64 = { ProfileLock.continuousUptimeMs() },
                bootId: @escaping @Sendable () -> String? = { ProfileLock.systemBootId() },
                iterations: Int = ProfileLock.defaultIterations) {
        self.store = store; self.clock = clock; self.uptime = uptime; self.bootId = bootId; self.iterations = iterations
    }

    /// `ProcessInfo.systemUptime` steht im Ruhezustand still, diese Uhr nicht.
    public static func continuousUptimeMs() -> Int64 {
        var time = timespec()
        #if canImport(Darwin)
        clock_gettime(CLOCK_MONOTONIC_RAW, &time)
        #else
        clock_gettime(CLOCK_BOOTTIME, &time)
        #endif
        return Int64(time.tv_sec) * 1000 + Int64(time.tv_nsec) / 1_000_000
    }

    /// Kennung des laufenden Systemstarts; `nil`, wenn das System sie nicht herausgibt.
    public static func systemBootId() -> String? {
        #if canImport(Darwin)
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        let text = String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        #else
        let text = (try? String(contentsOfFile: "/proc/sys/kernel/random/boot_id", encoding: .utf8)) ?? ""
        #endif
        return UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines))?.uuidString
    }

    /// Auch ein gerade nicht entschlüsselbarer Eintrag zählt als gesetzte PIN.
    public func hasPin() async -> Bool {
        if await store.plain(Self.keyPinConfigured) == Self.flagSet { return true }
        return await store.hasSecretEntry(Self.keyPin)
    }

    public func setPin(_ pin: String) async throws {
        guard (4...8).contains(pin.utf8.count), pin.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { throw InvalidPin() }
        var rng = SystemRandomNumberGenerator()
        let salt = (0..<16).map { _ in UInt8.random(in: 0...255, using: &rng) }
        let hash = derive(pin, salt)
        await gate.acquire()
        let value = "\(Self.hex(salt)):\(Self.hex(hash))"
        await store.putSecret(Self.keyPin, value)
        // `putSecret` meldet Schreibfehler nicht: zurücklesen und vergleichen (ein bloßer Eintrag könnte die alte PIN sein).
        guard await store.secret(Self.keyPin) == value else { await gate.release(); throw StorageFailed() }
        await store.putPlain([Self.keyPinConfigured: Self.flagSet, Self.keyAttempts: nil])
        await gate.release()
    }

    public func removePin() async {
        await gate.acquire()
        await store.removeSecret(Self.keyPin)
        await store.putPlain([Self.keyPinConfigured: nil, Self.keyAttempts: nil])
        await gate.release()
    }

    /// Prüft die PIN. Ohne gesetzte PIN `ok`; unlesbare oder beschädigte PIN ergibt `locked` (fail-closed).
    public func verify(_ pin: String) async -> VerifyResult {
        await gate.acquire()
        let result = await verifyLocked(pin)
        await gate.release()
        return result
    }

    private func verifyLocked(_ pin: String) async -> VerifyResult {
        guard let stored = await store.secret(Self.keyPin) else {
            if await store.hasSecretEntry(Self.keyPin) { return .locked(seconds: Self.unreadableRetrySeconds) }
            if await store.plain(Self.keyPinConfigured) == Self.flagSet {
                // Eintrag fehlt trotz Markierung (Schlüsselverlust): Markierung aufräumen, PIN neu setzen lassen.
                await store.putPlain([Self.keyPinConfigured: nil, Self.keyAttempts: nil])
            }
            return .ok
        }
        let now = clock(), up = uptime(), boot = bootId()
        let attempts = PinAttempts.decode(await store.plain(Self.keyAttempts))
        let remaining = attempts.remainingLockMs(now: now, uptime: up, bootId: boot)
        if remaining > 0 { return .locked(seconds: remaining / 1000 + 1) }
        let parts = stored.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, let salt = Self.unhex(parts[0]), let expected = Self.unhex(parts[1]), !salt.isEmpty, !expected.isEmpty else {
            return .locked(seconds: Self.unreadableRetrySeconds)
        }
        if Self.constantTimeEqual(derive(pin, salt), expected) {
            if attempts != PinAttempts() { await store.putPlain([Self.keyAttempts: nil]) }
            return .ok
        }
        await store.putPlain([Self.keyAttempts: attempts.afterFailure(now: now, uptime: up, bootId: boot).encode()])
        return .wrong
    }

    private nonisolated func derive(_ pin: String, _ salt: [UInt8]) -> [UInt8] {
        Pbkdf2.deriveKey(password: Array(pin.utf8), salt: salt, iterations: iterations)
    }

    static func hex(_ bytes: [UInt8]) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    static func unhex(_ s: String) -> [UInt8]? {
        let chars = Array(s.utf8)
        guard chars.count % 2 == 0, chars.allSatisfy({ ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) || ($0 >= 65 && $0 <= 70) }) else { return nil }
        return stride(from: 0, to: chars.count, by: 2).map { UInt8(String(decoding: chars[$0...$0 + 1], as: UTF8.self), radix: 16)! }
    }

    static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count { diff |= a[i] ^ b[i] }
        return diff == 0
    }
}
