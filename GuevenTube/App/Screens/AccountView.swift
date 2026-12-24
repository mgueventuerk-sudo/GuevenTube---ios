import SwiftUI
import GuevenCore

struct AccountView: View {
    @StateObject private var model = AccountModel()
    @AppStorage(DeviceLock.defaultsKey) private var lockEnabled = false
    @State private var unlocked = false
    @State private var removing: AccountCredentials?
    @ObservedObject private var gate = KidsGate.shared
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var kids: KidsModel
    @State private var kidsUnlocked = false
    @State private var pinInput = ""
    @State private var kidsMessage: String?

    /// Im Kindermodus Konten nur nach Profil-PIN anmelden, wechseln oder entfernen (wie in den Einstellungen).
    private var accountsLocked: Bool { gate.active && kids.hasPin && !kidsUnlocked }

    var body: some View {
        if lockEnabled && !unlocked {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill").font(.system(size: 44)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text("Konto und Einstellungen sind gesperrt")
                Button("Entsperren") { Task { unlocked = await DeviceLock.confirm("Konto und Einstellungen öffnen") } }
                    .buttonStyle(.borderedProminent)
            }
            .task { if !unlocked { unlocked = await DeviceLock.confirm("Konto und Einstellungen öffnen") } }
        } else {
            content.onChange(of: scenePhase) { _, p in if p == .background { unlocked = false; kidsUnlocked = false; pinInput = "" } }
                .noticeBanner()
        }
    }

    private var content: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink("Einstellungen") { SettingsView() }
                    NavigationLink("Downloads") { DownloadsView() }
                    if !gate.active { NavigationLink("Fernseher (Fernbedienung)") { RemoteView() } }
                }
                if accountsLocked {
                    Section("Konten") {
                        SecureField("PIN zum Ändern", text: $pinInput).keyboardType(.numberPad)
                        Button("Entsperren") {
                            Task {
                                kidsMessage = await kids.verify(pin: pinInput); pinInput = ""
                                kidsUnlocked = kidsMessage == nil
                            }
                        }.disabled(pinInput.count < 4)
                        if let kidsMessage { Text(kidsMessage).foregroundStyle(.red) }
                    }
                } else {
                    Section("Anmeldung") { signInSection }
                    if !model.log.isEmpty {
                        Section("Anmelde-Protokoll") {
                            Text(model.log.joined(separator: "\n")).font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                        }
                    }
                    Section("Konten") {
                        Button { Task { await model.select(nil) } } label: { check("Gast (ohne Konto)", model.activeId == nil) }
                        ForEach(model.accounts, id: \.accountId) { a in
                            Button { Task { await model.select(a.accountId) } } label: {
                                check(a.displayName + (a.needsReauth ? " – neu anmelden" : ""), model.activeId == a.accountId)
                            }
                            .swipeActions { Button("Entfernen") { removing = a }.tint(.red) }
                        }
                    }
                }
            }
            .navigationTitle("Konto")
            .confirmationDialog("Konto entfernen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { a in
                Button("„\(a.displayName)“ entfernen", role: .destructive) { Task { await model.remove(a.accountId) } }
            }
            .task { await model.refresh(); await kids.refreshPin(); model.resumeIfPending() }
            .onChange(of: scenePhase) { _, p in if p == .active { Task { await model.refresh() }; model.resumeIfPending() } }
        }
    }

    private func check(_ text: String, _ on: Bool) -> some View {
        HStack { Text(text); Spacer(); if on { Image(systemName: "checkmark").accessibilityHidden(true) } }.contentShape(Rectangle())
            .accessibilityElement(children: .combine).accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var signInSection: some View {
        switch model.state {
        case .idle:
            Button("Mit Google-Konto anmelden") { model.startSignIn() }
        case .requestingCode, .completing:
            HStack { ProgressView(); Text("Bitte warten …").padding(.leading, 8) }
        case .awaitingUser(let code, let url, let qr, _):
            // Jede Zeile einzeln und mit .borderless: In einer Form löst sonst ein Tipp auf den Link ALLE Buttons der Zeile aus,
            // also auch „Abbrechen“. Genau das hat die Anmeldung eine Sekunde nach dem Öffnen von Safari beendet.
            Text("Öffne die Seite und gib diesen Code ein:")
            Text(code).font(.system(.largeTitle, design: .monospaced).bold()).textSelection(.enabled)
            // Im Kindermodus kein Link: er führt in den Browser. Die Adresse lässt sich auf einem anderen Gerät eingeben.
            if gate.active { Text(url).textSelection(.enabled) }
            else if let u = URL(string: qr) { Link(url, destination: u).buttonStyle(.borderless) }
            Button("Abbrechen", role: .cancel) { model.cancelSignIn() }.buttonStyle(.borderless)
        case .success(_, let name):
            Text("Angemeldet als \(name)")
            Button("OK") { model.cancelSignIn() }.buttonStyle(.borderless)
        case .failed(let message):
            Text(message).foregroundStyle(.red)
            Button("Erneut versuchen") { model.startSignIn() }.buttonStyle(.borderless)
        }
    }
}
