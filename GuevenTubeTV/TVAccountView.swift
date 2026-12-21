import SwiftUI
import GuevenCore

/// Konto: Anmeldung per Gerätecode (Code am Handy/Rechner unter google.com/device eingeben); tvOS hat keinen WebView und keine Kamera.
struct TVAccountView: View {
    @StateObject private var account = AccountModel()
    @StateObject private var settings = SettingsModel()
    /// Kindermodus-PIN auf diesem Gerät (die Keychain des iPhones ist hier nicht verfügbar).
    @ObservedObject var kids: KidsModel
    @State private var pin = ""
    @State private var pinMessage: String?
    @AppStorage("preferredPlayerClient") private var pinned = ""
    @State private var choices: [(id: String, label: String)] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Konto").tvSection()
                    ForEach(account.accounts, id: \.accountId) { a in accountRow(a) }
                    signIn

                    Text("Kindermodus").tvSection().padding(.top, 20)
                    Button { let on = !settings.settings.kidsMode; guarded(turningOn: on) { settings.change { $0.kidsMode = on } } } label: {
                        HStack {
                            Text("Kindermodus (Limit und Schlafenszeit)")
                            Spacer()
                            Text(settings.settings.kidsMode ? "An" : "Aus").foregroundStyle(settings.settings.kidsMode ? GT.accent : .secondary)
                        }.padding(20)
                    }.buttonStyle(TVRowStyle())
                    Picker("Tageslimit", selection: Binding(get: { settings.settings.kidsDailyLimitMinutes }, set: { v in guarded(turningOn: false) { settings.change { $0.kidsDailyLimitMinutes = v } } })) {
                        Text("aus").tag(0)
                        ForEach([30, 60, 90, 120, 180, 240], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    SecureField(kids.hasPin ? "PIN (für Änderungen am Kindermodus)" : "Neue PIN (4–8 Ziffern)", text: $pin)
                    if !kids.hasPin {
                        Button("PIN festlegen") { Task { pinMessage = await kids.setPin(pin) ?? "PIN gespeichert."; pin = "" } }.buttonStyle(TVRowStyle())
                    }
                    Text(pinMessage ?? (kids.hasPin ? "Ausschalten und Limit ändern nur mit PIN." : "Zum Einschalten zuerst eine PIN festlegen."))
                        .font(.subheadline).foregroundStyle(pinMessage == nil ? Color.secondary : Color.red)

                    Text("Wiedergabe").tvSection().padding(.top, 20)
                    Picker("Weg", selection: $pinned) {
                        Text("Automatisch").tag("")
                        ForEach(choices, id: \.id) { Text($0.label).tag($0.id) }
                    }
                    Text("Apple TV hat keinen eingebetteten YouTube-Player und erzeugt keinen PO-Token. Es gelten nur Wege ohne Token.")
                        .font(.subheadline).foregroundStyle(.secondary)

                    Text("App").tvSection().padding(.top, 20)
                    // Build = Nummer des CI-Laufs: damit lässt sich erkennen, ob die neueste Version installiert ist.
                    Text("Version \(Self.version) (Build \(Self.build))").font(.callout).foregroundStyle(.secondary)
                }
                .tvPage().padding(.vertical, 30)
            }
            .task { await settings.load(); await account.refresh(); choices = await AppEnvironment.shared.resolver.clientChoices() }
        }
    }

    /// Änderungen am eingeschalteten Kindermodus nur mit PIN; Einschalten nur mit gesetzter PIN (sonst ließe sich die Sperre nie lösen).
    private func guarded(turningOn: Bool, _ apply: @escaping () -> Void) {
        Task {
            await kids.refreshPin()
            if turningOn {
                guard kids.hasPin else { pinMessage = "Lege zuerst eine PIN fest."; return }
            } else if settings.settings.kidsMode {
                guard kids.hasPin else { pinMessage = "Lege zuerst eine PIN fest."; return }
                if let error = await kids.verify(pin: pin) { pinMessage = error; pin = ""; return }
            }
            pin = ""; pinMessage = nil
            apply()
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    private static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"

    private func accountRow(_ a: AccountCredentials) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text(a.displayName).font(.headline)
                if let e = a.email { Text(e).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            if account.activeId == a.accountId { Label("Aktiv", systemImage: "checkmark.circle.fill").foregroundStyle(GT.accent) }
            else { Button("Aktiv setzen") { Task { await account.select(a.accountId) } }.buttonStyle(TVRowStyle()) }
            Button("Entfernen", role: .destructive) { Task { await account.remove(a.accountId) } }.buttonStyle(TVRowStyle())
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(TVStyle.glass))
    }

    @ViewBuilder private var signIn: some View {
        switch account.state {
        case .idle, .success:
            Button { account.startSignIn() } label: { Label("Anmelden (Gerätecode)", systemImage: "person.crop.circle.badge.plus").padding(20).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(TVRowStyle())
        case .requestingCode, .completing:
            HStack { ProgressView(); Text("Einen Moment …") }
        case .awaitingUser(let code, let url, let qr, _):
            HStack(alignment: .center, spacing: 60) {
                TVQRCode(text: qr)
                VStack(alignment: .leading, spacing: 12) {
                    Text("QR-Code mit dem Handy scannen und bestätigen.").font(.title3.weight(.semibold))
                    Text("Oder \(url) öffnen und diesen Code eingeben:").foregroundStyle(.secondary)
                    Text(code).font(.system(size: 64, weight: .bold, design: .monospaced))
                    Button("Abbrechen") { account.cancelSignIn() }.buttonStyle(TVRowStyle())
                }
            }
        case .failed(let m):
            Text(m).foregroundStyle(.red)
            Button("Erneut versuchen") { account.startSignIn() }.buttonStyle(TVRowStyle())
        }
    }
}
