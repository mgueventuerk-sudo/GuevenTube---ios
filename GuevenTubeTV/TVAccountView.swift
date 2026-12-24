import SwiftUI
import GuevenCore

/// Konto: Anmeldung per Gerätecode (Code am Handy/Rechner unter google.com/device eingeben); tvOS hat keinen WebView und keine Kamera.
struct TVAccountView: View {
    @StateObject private var account = AccountModel()
    @StateObject private var settings = SettingsModel()
    /// Kindermodus-PIN auf diesem Gerät (die Keychain des iPhones ist hier nicht verfügbar).
    @ObservedObject var kids: KidsModel
    @State private var pin = ""
    @State private var newPin = ""
    @State private var pinMessage: String?
    @AppStorage("preferredPlayerClient") private var pinned = ""
    @State private var choices: [(id: String, label: String)] = []
    /// Kindermodus: Konten erst nach PIN ändern; gilt, bis der Reiter verlassen wird.
    @State private var accountsUnlocked = false
    @State private var accountPin = ""
    @State private var accountPinError: String?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.scenePhase) private var scenePhase
    private var accountsLocked: Bool { (settings.settings.kidsMode || kids.kidsModeActive) && !accountsUnlocked }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Text("Konto").tvSection()
                    ForEach(account.accounts, id: \.accountId) { a in accountRow(a) }
                    if accountsLocked { accountUnlock } else { signIn }

                    Text("Kindermodus").tvSection().padding(.top, 20)
                    Button { let on = !settings.settings.kidsMode; guarded(turningOn: on) { settings.change { $0.kidsMode = on } } } label: {
                        HStack {
                            Text("Kindermodus (Limit und Schlafenszeit)")
                            Spacer()
                            Text(settings.settings.kidsMode ? "An" : "Aus").foregroundStyle(settings.settings.kidsMode ? GT.accent : .secondary)
                        }.padding(20)
                    }.buttonStyle(TVRowStyle())
                    toggleRow("Nur Freigegebenes", on: settings.settings.kidsAllowedOnly) { on in guarded(turningOn: on) { settings.change { $0.kidsAllowedOnly = on } } }
                    if accountsLocked {
                        Text("Freigaben ändern: zuerst oben mit der PIN freigeben.").font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        NavigationLink { TVKidsAllowlistView() } label: {
                            Label("Freigaben verwalten", systemImage: "checklist").padding(20).frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(TVRowStyle())
                    }
                    // Menü-Stil statt eigener Auswahlseite: die wäre keine `tvSubpage`, und die Menü-Taste spränge in die Reiterleiste.
                    menuRow("Tageslimit") {
                        Picker("Tageslimit", selection: Binding(get: { settings.settings.kidsDailyLimitMinutes }, set: { v in guarded(turningOn: false) { settings.change { $0.kidsDailyLimitMinutes = v } } })) {
                            Text("aus").tag(0)
                            ForEach([30, 60, 90, 120, 180, 240], id: \.self) { Text("\($0) min").tag($0) }
                        }
                    }
                    menuRow("Schlafenszeit ab") {
                        Picker("Schlafenszeit ab", selection: Binding(get: { settings.settings.kidsBedtimeHour }, set: { v in guarded(turningOn: false) { settings.change { $0.kidsBedtimeHour = v } } })) {
                            Text("aus").tag(0)
                            ForEach(18...23, id: \.self) { Text("\($0) Uhr").tag($0) }
                        }
                    }
                    SecureField(kids.hasPin ? "PIN (für Änderungen am Kindermodus)" : "Neue PIN (4–8 Ziffern)", text: $pin)
                    if !kids.hasPin {
                        Button("PIN festlegen") { Task { pinMessage = await kids.setPin(pin) ?? "PIN gespeichert."; pin = "" } }.buttonStyle(TVRowStyle())
                    } else {
                        SecureField("Neue PIN (4–8 Ziffern)", text: $newPin)
                        Button("PIN ändern") {
                            withOldPin { let error = await kids.setPin(newPin); newPin = ""; return error ?? "PIN geändert." }
                        }.buttonStyle(TVRowStyle())
                        // Ohne PIN ließe sich die Sperre nie lösen: Entfernen schaltet den Kindermodus aus.
                        Button("PIN entfernen (Kindermodus aus)", role: .destructive) {
                            withOldPin { settings.change { $0.kidsMode = false }; await kids.removePin(); return "PIN entfernt, Kindermodus ist aus." }
                        }.buttonStyle(TVRowStyle())
                    }
                    Text(pinMessage ?? (kids.hasPin ? "Ausschalten, Limit und Schlafenszeit ändern nur mit PIN." : "Zum Einschalten zuerst eine PIN festlegen."))
                        .font(.subheadline).foregroundStyle(pinMessage == nil ? Color.secondary : Color.red)

                    Text("Wiedergabe").tvSection().padding(.top, 20)
                    menuRow("Weg") {
                        Picker("Weg", selection: $pinned) {
                            Text("Automatisch").tag("")
                            ForEach(choices, id: \.id) { Text($0.label).tag($0.id) }
                        }
                    }
                    Text("Apple TV hat keinen eingebetteten YouTube-Player und erzeugt keinen PO-Token. Es gelten nur Wege ohne Token.")
                        .font(.subheadline).foregroundStyle(.secondary)

                    Text("Startseite").tvSection().padding(.top, 20)
                    toggleRow("Neues aus deinen Abos zuerst", on: settings.settings.homeSubscriptionsFirst) { on in settings.change { $0.homeSubscriptionsFirst = on } }
                    toggleRow("Gesehene Videos ausblenden", on: settings.settings.hideWatched) { on in settings.change { $0.hideWatched = on } }

                    Text("App").tvSection().padding(.top, 20)
                    // Build = Nummer des CI-Laufs: damit lässt sich erkennen, ob die neueste Version installiert ist.
                    Text("Version \(Self.version) (Build \(Self.build))").font(.callout).foregroundStyle(.secondary)
                }
                .tvPage().padding(.vertical, 30)
            }
            .task { await settings.load(); await account.refresh(); choices = await AppEnvironment.shared.resolver.clientChoices() }
            .onChange(of: account.activeId) { _, _ in NotificationCenter.default.post(name: .tvAccountChanged, object: nil) }
            .onChange(of: account.state) { _, state in
                if case .success = state { NotificationCenter.default.post(name: .tvSignedIn, object: nil) }
            }
            .onChange(of: isEnabled) { _, on in if !on { accountsUnlocked = false; accountPin = "" } }
            .onChange(of: scenePhase) { _, phase in if phase == .background { accountsUnlocked = false; accountPin = "" } }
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

    /// PIN ändern oder entfernen: immer erst die bisherige PIN prüfen.
    private func withOldPin(_ apply: @escaping @MainActor () async -> String) {
        Task {
            if let error = await kids.verify(pin: pin) { pinMessage = error; pin = ""; return }
            pin = ""
            pinMessage = await apply()
        }
    }

    private func toggleRow(_ title: String, on: Bool, set: @escaping (Bool) -> Void) -> some View {
        Button { set(!on) } label: {
            HStack {
                Text(title)
                Spacer()
                Text(on ? "An" : "Aus").foregroundStyle(on ? GT.accent : .secondary)
            }.padding(20)
        }.buttonStyle(TVRowStyle())
    }

    private func menuRow<P: View>(_ title: String, @ViewBuilder _ picker: () -> P) -> some View {
        HStack(spacing: 24) {
            Text(title)
            Spacer()
            picker().pickerStyle(.menu).labelsHidden()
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
            else if !accountsLocked { Button("Aktiv setzen") { Task { await account.select(a.accountId) } }.buttonStyle(TVRowStyle()) }
            if !accountsLocked { Button("Entfernen", role: .destructive) { Task { await account.remove(a.accountId) } }.buttonStyle(TVRowStyle()) }
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(TVStyle.glass))
    }

    @ViewBuilder private var accountUnlock: some View {
        SecureField("PIN (für Konten und Freigaben)", text: $accountPin)
        Button("Konten freigeben") {
            // Leere Eingabe nicht als Fehlversuch zählen.
            guard !accountPin.isEmpty else { accountPinError = "Bitte die PIN eingeben."; return }
            Task {
                accountPinError = await kids.verify(pin: accountPin)
                accountsUnlocked = accountPinError == nil
                accountPin = ""
            }
        }.buttonStyle(TVRowStyle())
        if let accountPinError { Text(accountPinError).font(.subheadline).foregroundStyle(.red) }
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
