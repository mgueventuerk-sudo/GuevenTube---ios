import SwiftUI
import GuevenCore

/// Konto: Anmeldung per Gerätecode (Code am Handy/Rechner unter google.com/device eingeben); tvOS hat keinen WebView und keine Kamera.
struct TVAccountView: View {
    @StateObject private var account = AccountModel()
    @StateObject private var settings = SettingsModel()
    @AppStorage("preferredPlayerClient") private var pinned = ""
    @State private var choices: [(id: String, label: String)] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Konto") {
                    ForEach(account.accounts, id: \.accountId) { a in
                        HStack {
                            VStack(alignment: .leading) { Text(a.displayName); if let e = a.email { Text(e).font(.caption).foregroundStyle(.secondary) } }
                            Spacer()
                            if account.activeId == a.accountId { Image(systemName: "checkmark").foregroundStyle(GT.accent) }
                            else { Button("Aktiv") { Task { await account.select(a.accountId) } } }
                            Button("Entfernen", role: .destructive) { Task { await account.remove(a.accountId) } }
                        }
                    }
                    signIn
                }
                Section("Kindermodus") {
                    Toggle("Kindermodus (Limit und Schlafenszeit)", isOn: Binding(get: { settings.settings.kidsMode }, set: { v in settings.change { $0.kidsMode = v } }))
                    Picker("Tageslimit", selection: Binding(get: { settings.settings.kidsDailyLimitMinutes }, set: { v in settings.change { $0.kidsDailyLimitMinutes = v } })) {
                        Text("aus").tag(0)
                        ForEach([30, 60, 90, 120, 180, 240], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Text("Die PIN legst du auf dem iPhone fest.").font(.footnote).foregroundStyle(.secondary)
                }
                Section("Wiedergabe") {
                    Picker("Weg", selection: $pinned) {
                        Text("Automatisch").tag("")
                        ForEach(choices, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    Text("Apple TV hat keinen eingebetteten YouTube-Player und erzeugt keinen PO-Token. Es gelten nur Wege ohne Token.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .task { await settings.load(); await account.refresh(); choices = await AppEnvironment.shared.resolver.clientChoices() }
        }
    }

    @ViewBuilder private var signIn: some View {
        switch account.state {
        case .idle, .success:
            Button("Anmelden (Gerätecode)") { account.startSignIn() }
        case .requestingCode, .completing:
            HStack { ProgressView(); Text("Einen Moment …") }
        case .awaitingUser(let code, let url, _, _):
            VStack(alignment: .leading, spacing: 8) {
                Text("Öffne \(url) auf Handy oder Rechner und gib den Code ein:")
                Text(code).font(.system(size: 64, weight: .bold, design: .monospaced))
                Button("Abbrechen") { account.cancelSignIn() }
            }
        case .failed(let m):
            Text(m).foregroundStyle(.red)
            Button("Erneut versuchen") { account.startSignIn() }
        }
    }
}
