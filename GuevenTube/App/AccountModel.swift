import SwiftUI
import GuevenCore

/// Konten und Geräteanmeldung. Apple-only, ungetestet (die Ablauflogik steckt in `DeviceAuthFlow` und ist getestet).
@MainActor
final class AccountModel: ObservableObject {
    @Published private(set) var state: DeviceAuthState = .idle
    @Published private(set) var accounts: [AccountCredentials] = []
    @Published private(set) var activeId: String?
    /// Die letzten Schritte der Anmeldung (für Fehlersuche, bleibt über App-Neustarts erhalten).
    @Published private(set) var log: [String] = UserDefaults.standard.stringArray(forKey: "signInLog") ?? []

    private let env = AppEnvironment.shared
    private var task: Task<Void, Never>?
    /// Aktives Konto gewechselt: Start, Mediathek und Musik laden neu.
    static let activeAccountChanged = Notification.Name("GuevenTube.activeAccountChanged")

    deinit { task?.cancel() }

    private func announceAccountChange() { FeedDiskCache.clear(); NotificationCenter.default.post(name: Self.activeAccountChanged, object: nil) }

    func refresh() async {
        accounts = await env.accounts.allAccounts()
        activeId = await env.accounts.activeAccountId()
    }

    private static let pendingKey = "pendingDeviceAuth"
    private var generation = 0

    /// Geräte-Code und Client-Geheimnis der laufenden Anmeldung liegen in der Keychain, nicht in UserDefaults (Backups, Klartext).
    nonisolated private static func savePending(_ p: PendingDeviceAuth?) {
        let keychain = KeychainSecretBackend()
        UserDefaults.standard.removeObject(forKey: pendingKey)  // Altbestand aus früheren Versionen
        if let p, let data = try? JSONEncoder().encode(p) { try? keychain.write(pendingKey, data) }
        else { keychain.delete(pendingKey) }
    }

    private static func loadPending() -> PendingDeviceAuth? {
        guard case .value(let data) = KeychainSecretBackend().read(pendingKey) else { return nil }
        return try? JSONDecoder().decode(PendingDeviceAuth.self, from: data)
    }

    private func note(_ text: String) {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        log = Array((log + ["\(f.string(from: Date())) \(text)"]).suffix(25))
        UserDefaults.standard.set(log, forKey: "signInLog")
    }

    func startSignIn(resume: PendingDeviceAuth? = nil) {
        task?.cancel()
        generation += 1
        let mine = generation
        let flow = DeviceAuthFlow(oauth: env.oauth, profiles: InnerTubeProfileSource(service: env.innerTube), store: env.accounts,
                                  trace: { t in Task { @MainActor [weak self] in self?.note(t) } })
        task = Task { [weak self] in
            // Rückrufe einer abgebrochenen oder ersetzten Anmeldung verwerfen (sonst überschreiben sie „.idle“ bzw. speichern den Code neu).
            await flow.run(resume: resume,
                           onPending: { p in Task { @MainActor in if self?.generation == mine { Self.savePending(p) } } },
                           report: { s in Task { @MainActor in
                               guard let self, self.generation == mine else { return }
                               self.state = s
                               if case .success = s { self.announceAccountChange() }
                           } })
            await self?.refresh()
            if let self, self.generation == mine { self.task = nil }
        }
    }

    /// Hat iOS die App während der Bestätigung im Browser beendet, läuft die Anmeldung mit dem gespeicherten Code weiter.
    func resumeIfPending() {
        guard task == nil, let p = Self.loadPending() else { return }
        guard p.expiresAtMs > Int64(Date().timeIntervalSince1970 * 1000) else { Self.savePending(nil); note("Gespeicherter Code abgelaufen"); return }
        startSignIn(resume: p)
    }

    func cancelSignIn() { task?.cancel(); task = nil; generation += 1; Self.savePending(nil); state = .idle }

    func select(_ id: String?) async {
        let before = activeId
        _ = await env.accounts.setActive(id); await refresh()
        if activeId != before { announceAccountChange() }
    }

    func remove(_ id: String) async {
        let before = activeId
        await env.accounts.remove(id); await refresh()
        if activeId != before { announceAccountChange() }
    }
}
