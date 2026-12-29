import SwiftUI
import GuevenCore

/// Gemeinsamer Schlüssel der gewählten Welt ("video" oder "music"); gleich wie `AppMode.key` auf dem iPhone.
enum TVWorld { static let key = "appMode" }

/// Aktives Konto für die Reiter: `nil` = noch unbekannt, "" = nicht angemeldet. Ändert es sich, laden Start, Abos und Mediathek neu.
private struct TVAccountIdKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    var tvAccountId: String? {
        get { self[TVAccountIdKey.self] }
        set { self[TVAccountIdKey.self] = newValue }
    }
}
extension Notification.Name {
    static let tvAccountChanged = Notification.Name("GuevenTube.tvAccountChanged")
    static let tvSignedIn = Notification.Name("GuevenTube.tvSignedIn")
}

/// Fokusziele der oberen Leisten.
enum TVTopFocus: Hashable { case world(String), tab(Int) }

/// Obere Leisten: Welt (Video | Musik) und darunter die Reiter. Eigene Leiste statt `TabView`, weil man aus der
/// System-Reiterleiste mit der Fernbedienung nicht nach oben zu einer Zeile darüber kommt.
struct TVTopBars: View {
    @Binding var world: String
    @Binding var tab: Int
    var focus: FocusState<TVTopFocus?>.Binding
    private let tabs: [(id: Int, title: String, icon: String)] = [
        (0, "Start", "house"), (1, "Suche", "magnifyingglass"), (2, "Abos", "play.square.stack"), (3, "Mediathek", "books.vertical"), (4, "Konto", "person.crop.circle")]

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 20) {
                worldChip("Video", tag: "video", icon: "play.rectangle.fill")
                worldChip("Musik", tag: "music", icon: "music.note")
            }
            .frame(maxWidth: .infinity)
            // Läuft etwas im Hintergrund, sitzt der Mini-Player rechts in der Weltzeile (dort ist Platz; in der Reiterzeile
            // lag er über „Konto“): zwei Hoch-Drücke aus dem Inhalt, dann nach rechts. Unten musste man durch die ganze Liste.
            .overlay(alignment: .trailing) { TVMiniPlayer().padding(.trailing, 60) }
            .focusSection()
            HStack(spacing: 20) {
                ForEach(tabs, id: \.id) { t in tabChip(t.id, t.title, t.icon) }
            }
            .frame(maxWidth: .infinity)
            .focusSection()
            // Von oben oder unten in die Reiterzeile: auf dem aktiven Reiter landen, nicht auf dem räumlich nächsten.
            .defaultFocus(focus, TVTopFocus.tab(tab), priority: .userInitiated)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24).padding(.bottom, 8)
    }

    private func worldChip(_ title: String, tag: String, icon: String) -> some View {
        let on = world == tag
        return Button { world = tag } label: {
            Label(title, systemImage: on ? "checkmark" : icon)
                .font(.system(size: 30, weight: .semibold))
                .padding(.horizontal, 28).padding(.vertical, 6)
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
        }
        .buttonStyle(TVRowStyle())
        .focused(focus, equals: .world(tag))
        .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func tabChip(_ id: Int, _ title: String, _ icon: String) -> some View {
        let on = tab == id
        return Button { tab = id } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 28, weight: .semibold))
                .padding(.horizontal, 24).padding(.vertical, 6)
                .foregroundStyle(on ? GT.accent : Color.white.opacity(0.75))
        }
        .buttonStyle(TVRowStyle())
        .focused(focus, equals: .tab(id))
        .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct TVRootView: View {
    @StateObject private var app: AppModel
    @StateObject private var music: MusicModel
    @StateObject private var kids = KidsModel()
    private static let sharedApp = AppModel()

    init() {
        let a = Self.sharedApp
        _app = StateObject(wrappedValue: a)
        _music = StateObject(wrappedValue: MusicModel(app: a))
    }

    /// Startreiter; `-tab N` und `-appMode music` sind Startargumente der CI für Bildschirmfotos.
    @State private var tab = UserDefaults.standard.integer(forKey: "tab")
    /// Zwei Welten, ganz oben wählbar: Video oder Musik. Start, Suche, Mediathek und Konto bleiben gleich;
    /// Start zeigt die Startseite der gewählten Welt.
    @AppStorage(TVWorld.key) private var world = "video"

    @FocusState private var topFocus: TVTopFocus?
    @ObservedObject private var navDepth = TVNavDepth.shared
    /// Bereits geöffnete Reiter bleiben im Speicher (Suche, Mediathek behalten ihren Zustand wie bei `TabView`).
    @State private var visited: Set<Int> = [UserDefaults.standard.integer(forKey: "tab")]
    /// Wechselt den Inhalt erst, wenn der Fokus kurz auf einem Reiter ruht: Ein Wisch über die Leiste lädt sonst jeden Reiter.
    @State private var focusTask: Task<Void, Never>?
    @State private var accountId: String?
    /// Zählt abgeschlossene Anmeldungen: auch eine erneute Anmeldung desselben Kontos lädt die Reiter neu.
    @State private var logins = 0
    @ObservedObject private var kidsGate = TVKidsGate.shared
    @State private var notAllowed = false
    private var reloadId: String? { accountId.map { "\($0)#\(logins)" } }

    private var exitAction: (() -> Void)? {
        if kids.block != nil { return nil }
        if navDepth.counts[tab, default: 0] > 0 {
            // Fokus im Inhalt: das System schließt die Unterseite. Aus der oberen Leiste erreicht die Taste den Stapel nicht.
            return topFocus == nil ? nil : { navDepth.pop(tab) }
        }
        if topFocus != nil && tab == 0 { return nil }
        return { if topFocus == nil { topFocus = .tab(tab) } else { tab = 0; topFocus = .tab(0) } }
    }

    /// Gesperrt, aber Player oder Kanalseite offen.
    private var coversLock: Bool { kids.block != nil && (app.showPlayer || app.channelRoute != nil) }

    @ViewBuilder private func page(_ id: Int) -> some View {
        switch id {
        case 0:
            if kidsGate.restriction != nil { TVKidsHomeView() }
            else if world == "music" { TVMusicView().id("music") } else { TVHomeView().id("video") }
        case 1: TVSearchView()
        case 2: TVSubscriptionsView()
        case 3: TVLibraryView()
        default: TVAccountView(kids: kids)
        }
    }

    /// Aufgeteilt, damit der Type-Checker nicht an einem einzigen Ausdruck scheitert.
    private var tabPages: some View {
        ZStack {
            ForEach([0, 1, 2, 3, 4], id: \.self) { id in
                if visited.contains(id) || tab == id {
                    page(id)
                        .environment(\.tvTabId, id)
                        .opacity(tab == id ? 1 : 0)
                        .disabled(tab != id)
                        .accessibilityHidden(tab != id)
                }
            }
        }
    }

    private var root: some View {
        VStack(spacing: 0) {
            TVTopBars(world: $world, tab: $tab, focus: $topFocus)
            tabPages
        }
        // Gesperrt: nichts unter dem Sperrbild bleibt bedienbar. Ohne PIN nicht, sonst wäre „Konto“ zum Festlegen unerreichbar.
        .disabled(kids.block != nil && kids.hasPin)
        .defaultFocus($topFocus, TVTopFocus.tab(tab))
        // Wie die System-Reiterleiste: Fokus auf einem Reiter zeigt dessen Inhalt (nach kurzer Ruhe; Auswählen wechselt sofort).
        .onChange(of: topFocus) { old, f in
            focusTask?.cancel()
            // Fokus verlässt die Leiste nach unten, bevor die Ruhezeit um ist: sofort wechseln, sonst landet er im alten Reiter.
            if f == nil, case .tab(let id)? = old { tab = id; return }
            guard case .tab(let id)? = f, id != tab else { return }
            focusTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled, topFocus == .tab(id) else { return }
                tab = id
            }
        }
        .onChange(of: tab) { _, new in visited.insert(new) }
        .onChange(of: app.current?.videoId) { _, _ in enforceAllowlist() }
        .onChange(of: kidsGate.restriction) { _, _ in enforceAllowlist() }
        .alert("Im Kindermodus nicht freigegeben.", isPresented: $notAllowed) { Button("OK", role: .cancel) {} }
        .environment(\.tvSelectTab, { tab = $0 })
        .environment(\.tvAccountId, reloadId)
        .task { await refreshAccount() }
        .onReceive(NotificationCenter.default.publisher(for: .tvAccountChanged)) { _ in Task { await refreshAccount() } }
        // Die Musik-Startseite liegt im Modell und ist kontoabhängig.
        .onReceive(NotificationCenter.default.publisher(for: .tvSignedIn)) { _ in Task { await refreshAccount(); logins += 1 } }
        .onChange(of: reloadId) { old, _ in if old != nil, !music.sections.isEmpty { Task { await music.loadHome() } } }
    }

    var body: some View {
        root
        .environmentObject(app)
        .environmentObject(music)
        .background(TVBackdrop())
        .tint(GT.accent)
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $app.showPlayer) {
            TVPlayerView(player: app.player).environmentObject(app).environmentObject(music)
        }
        // Startet auf der Kanal-Seite ein Video, verschwindet sie nur vorübergehend: Leeren nur beim echten Schließen.
        .fullScreenCover(item: Binding(get: { app.showPlayer ? nil : app.channelRoute }, set: { if $0 != nil || !app.showPlayer { app.channelRoute = $0 } })) { c in
            TVChannelView(channel: c).environmentObject(app).environmentObject(music)
        }
        // Player zu (Zurück, Menü-Taste, Schließen): Video aus, nur Musik darf weiterlaufen.
        .onChange(of: app.showPlayer) { old, new in
            guard old, !new else { return }
            let isMusic = app.isMusicPlayback(of: music.queue.current?.videoId)
            if !isMusic { app.closePlayer() }
        }
        // Player und Kanalseite liegen über dem Sperrbild: bei Sperre schließen (auch wenn sie erst danach aufgehen).
        .onChange(of: coversLock) { _, covered in
            if covered { app.showPlayer = false; app.channelRoute = nil }
        }
        .overlay { TVKidsLock().environmentObject(kids) }
        .task { kids.start(player: app.player); await kids.refreshPin() }
        // Menü-Taste von innen nach außen: Unterseiten schließt das System, danach Fokus in die obere Leiste, dann Start;
        // erst auf Start mit Fokus in der Leiste beendet das System die App (kein Handler = Standardverhalten).
        .onExitCommand(perform: exitAction)
        // Play/Pause der Fernbedienung steuert die Hintergrundwiedergabe von überall, ohne die Leiste anzuwählen.
        .onPlayPauseCommand { if kids.block == nil, app.current != nil, !app.showPlayer { app.player.toggle() } }
    }

    /// „Nur Freigegebenes“: fängt jeden Weg zur Wiedergabe ab (Karte, Autoplay, Warteschlange, Musik).
    private func enforceAllowlist() {
        Task {
            let settings = await app.env.settings.current()
            guard let item = app.current, !settings.kidsAllows(item) else { return }
            app.closePlayer()
            // Erst den Player schließen lassen, sonst erscheint der Hinweis nicht.
            try? await Task.sleep(nanoseconds: 600_000_000)
            notAllowed = true
        }
    }

    private func refreshAccount() async { accountId = await app.env.accounts.activeAccountId() ?? "" }
}

/// Läuft Wiedergabe im Hintergrund (Player geschlossen), zeigt ein kompaktes Feld den Titel; Select öffnet den Player.
struct TVMiniPlayer: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    var body: some View {
        if let v = app.current, !app.showPlayer {
            Button { app.showPlayer = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform").foregroundStyle(GT.accent)
                    Text(music.queue.current?.title ?? v.title).font(.system(size: 26, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 20).padding(.vertical, 6)
                .frame(maxWidth: 380)
            }
            .buttonStyle(TVRowStyle())
            .accessibilityLabel("Player öffnen")
        }
    }
}

/// Sperrbild bei Tageslimit/Schlafenszeit; Entsperren mit der Profil-PIN (30 Minuten).
struct TVKidsLock: View {
    @EnvironmentObject var kids: KidsModel
    @State private var pin = ""
    @State private var error: String?
    var body: some View {
        if let block = kids.block {
            ZStack {
                Color.black.opacity(0.95).ignoresSafeArea()
                VStack(spacing: 24) {
                    Image(systemName: "lock.fill").font(.system(size: 80))
                    Text(block.reason).font(.title2).multilineTextAlignment(.center)
                    if kids.hasPin {
                        SecureField("PIN", text: $pin).frame(width: 400)
                        Button("Entsperren") { Task { error = await kids.unlock(pin: pin); pin = "" } }
                    } else {
                        Text("Keine PIN gesetzt. Lege sie unter „Konto“ fest.").foregroundStyle(.secondary)
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
        }
    }
}
