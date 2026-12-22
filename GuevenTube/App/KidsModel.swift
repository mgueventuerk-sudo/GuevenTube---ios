import SwiftUI
import Combine
import GuevenCore

/// Kindermodus: zählt die Wiedergabezeit, sperrt bei Tageslimit/Schlafenszeit und verwaltet die Profil-PIN.
@MainActor
final class KidsModel: ObservableObject {
    @Published private(set) var block: KidsBlock?
    @Published private(set) var hasPin = false
    @Published private(set) var usedMinutes: Int64 = 0
    /// Kindermodus eingeschaltet (aus den Einstellungen, je Takt aktualisiert): sperrt Wege am Zeitzähler vorbei.
    @Published private(set) var kidsModeActive = false

    private let env = AppEnvironment.shared
    private var loop: Task<Void, Never>?
    private var settingsWatch: Task<Void, Never>?
    private var stateWatch: AnyCancellable?
    private weak var player: PlayerManager?

    /// Startet den Takt (alle 15 s) und bewertet sofort neu, wenn sich Einstellungen ändern oder eine Wiedergabe beginnt.
    /// Bei Sperre ist der Player gesperrt.
    func start(player: PlayerManager) {
        guard loop == nil else { return }
        self.player = player
        settingsWatch = Task { [weak self, weak player] in
            guard let updates = await self?.env.settings.updates() else { return }
            for await _ in updates {
                guard let self, let player else { return }
                await self.tick(player: player, count: false)
            }
        }
        stateWatch = player.$state.removeDuplicates().filter { $0 == .loading || $0 == .playing }.sink { [weak self, weak player] _ in
            Task { @MainActor in
                guard let self, let player else { return }
                await self.tick(player: player, count: false)
            }
        }
        loop = Task { [weak self, weak player] in
            while !Task.isCancelled {
                guard let self, let player else { return }
                await self.tick(player: player)
                try? await Task.sleep(nanoseconds: UInt64(KidsTimeGuard.tickMs) * 1_000_000)
            }
        }
    }

    /// [count]: nur der 15-s-Takt zählt Nutzungszeit, zusätzliche Bewertungen nicht.
    func tick(player: PlayerManager, count: Bool = true) async {
        let s = await env.settings.current()
        if kidsModeActive != s.kidsMode { kidsModeActive = s.kidsMode }
        #if os(iOS)
        if KidsGate.shared.active != s.kidsMode { KidsGate.shared.active = s.kidsMode }
        #endif
        let kids = KidsSettings(kidsMode: s.kidsMode, kidsBedtimeHour: s.kidsBedtimeHour, kidsDailyLimitMinutes: s.kidsDailyLimitMinutes)
        let result = await env.kidsGuard.tick(settings: kids, playing: count && player.state == .playing)
        usedMinutes = await env.kidsGuard.usedMinutesToday()
        if result != nil, block == nil { NotificationCenter.default.post(name: Self.blockedNotification, object: nil) }
        block = result
        player.isBlocked = result != nil
    }

    /// Sperre beginnt: offene Blätter (z. B. „Läuft gerade“) schließen sich, damit nichts über dem Sperrbild liegt.
    static let blockedNotification = Notification.Name("GuevenTube.kidsBlocked")

    func refreshPin() async { hasPin = await env.profileLock.hasPin() }

    /// Entsperrt für 30 Minuten; Rückgabe ist eine Fehlermeldung oder `nil`.
    func unlock(pin: String) async -> String? {
        let error = await env.kidsGuard.unlock(pin: pin)
        if error == nil { block = nil; player?.isBlocked = false }
        return error
    }

    func verify(pin: String) async -> String? {
        switch await env.profileLock.verify(pin) {
        case .ok: return nil
        case .wrong: return "Falsche PIN."
        case .locked(let s): return "Zu viele Versuche – bitte \(s) s warten."
        }
    }

    func setPin(_ pin: String) async -> String? {
        do { try await env.profileLock.setPin(pin) }
        catch is ProfileLock.StorageFailed { return "Die PIN konnte nicht gespeichert werden." }
        catch { return "Die PIN braucht 4 bis 8 Ziffern." }
        await refreshPin()
        return nil
    }

    func removePin() async { await env.profileLock.removePin(); await refreshPin() }
}
