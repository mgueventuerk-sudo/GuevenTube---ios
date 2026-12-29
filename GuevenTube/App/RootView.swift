import SwiftUI
import GuevenCore

struct RootView: View {
    @StateObject private var app: AppModel
    @StateObject private var music: MusicModel
    @StateObject private var kids = KidsModel()
    @ObservedObject private var link = LinkModel.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingPair: PairRequest?
    @State private var showOfflineDownloads = false
    @State private var theme = "SYSTEM"
    @ObservedObject private var gate = KidsGate.shared
    @ObservedObject private var notices = NoticeCenter.shared
    @ObservedObject private var net = NetworkMonitor.shared
    @StateObject private var router = TabRouter()
    /// Nur die Anzahl für die Plakette: Fortschrittsmeldungen dürfen nicht die ganze Oberfläche neu zeichnen.
    @State private var activeDownloads = 0

    /// Genau ein AppModel, auch wenn SwiftUI `RootView.init` mehrfach aufruft (sonst hängt LinkModel an einer verworfenen Instanz).
    private static let sharedApp = AppModel()

    init() {
        let a = Self.sharedApp
        _app = StateObject(wrappedValue: a)
        LinkModel.shared.app = a
        _music = StateObject(wrappedValue: MusicModel(app: a))
    }

    /// Läuft etwas im Mini-Player? (Gleiche Bedingung wie in `MiniPlayer`.)
    private var showsMiniPlayer: Bool {
        if let song = music.queue.current, app.isMusicPlayback(of: song.videoId) { return true }
        return app.current != nil && !app.showPlayer
    }

    /// iOS 18+: `Tab` mit eigenem Such-Reiter (rechts abgesetzt); davor die klassischen Reiter.
    @ViewBuilder private var tabs: some View {
        if #available(iOS 18, *) {
            TabView(selection: $router.tab) {
                Tab("Start", systemImage: "house", value: 0) { HomeView().pageMiniPlayer() }
                Tab("Mediathek", systemImage: "books.vertical", value: 2) { LibraryView().pageMiniPlayer() }
                    .badge(activeDownloads)
                Tab("Suche", systemImage: "magnifyingglass", value: 1, role: .search) { SearchView().pageMiniPlayer() }
            }
        } else {
            TabView(selection: $router.tab) {
                HomeView().pageMiniPlayer().tabItem { Label("Start", systemImage: "house") }.tag(0)
                SearchView().pageMiniPlayer().tabItem { Label("Suche", systemImage: "magnifyingglass") }.tag(1)
                LibraryView().pageMiniPlayer().tabItem { Label("Mediathek", systemImage: "books.vertical") }.tag(2)
                    .badge(activeDownloads)
            }
        }
    }

    /// Rückgabe: ob überhaupt ein Blatt offen war.
    @discardableResult @MainActor static func dismissSheets() -> Bool {
        var dismissed = false
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows where window.rootViewController?.presentedViewController != nil {
                window.rootViewController?.dismiss(animated: false)
                dismissed = true
            }
        }
        return dismissed
    }

    /// Wiedergabe von außen (Link, Widget, Mitteilung): offene Blätter verdeckten sonst den Player.
    @MainActor private func playExternal(_ item: VideoItem, startAtMs: Int64? = nil) {
        app.channelRoute = nil
        guard !app.showPlayer, Self.dismissSheets() else { app.play(item, startAtMs: startAtMs); return }
        Task {
            // Erst schließen lassen, sonst kann das Player-Cover nicht erscheinen.
            try? await Task.sleep(nanoseconds: 300_000_000)
            if kids.block == nil { app.play(item, startAtMs: startAtMs) }
        }
    }

    /// Kindermodus „Nur Freigegebenes“: fängt jeden Weg zur Wiedergabe ab (Link, Mitteilung, Fernsteuerung, Warteschlange, Musik).
    private func enforceAllowlist() {
        Task {
            let settings = await app.env.settings.current()
            guard let item = app.current, !settings.kidsAllows(item) else { return }
            app.closePlayer()
            NoticeCenter.shared.show("Im Kindermodus nicht freigegeben.")
        }
    }

    var body: some View {
        tabs
        .tabBarMinimizesOnScroll()
        .safeAreaInset(edge: .top, spacing: 0) {
            if net.isOffline {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                    Text("Offline – Downloads und Mediathek sind verfügbar").font(.footnote)
                    Spacer(minLength: 0)
                    Button("Downloads") { showOfflineDownloads = true }.font(.footnote.weight(.semibold))
                }
                .padding(.horizontal, 12).padding(.vertical, 6).background(.regularMaterial)
            }
        }
        .overlay(alignment: .bottom) {
            NoticeBanner(center: notices).padding(.bottom, 96).animation(.default, value: notices.text)
        }
        .sheet(isPresented: $showOfflineDownloads) {
            NavigationStack { DownloadsView().doneToolbar { showOfflineDownloads = false } }.noticeBanner()
        }
        .onChange(of: net.firstStatusOffline) { _, off in if off == true { router.tab = 2 } }
        .tint(GT.accent)
        .preferredColorScheme(theme == "SYSTEM" ? nil : .dark)
        .onChange(of: app.current?.videoId) { _, _ in enforceAllowlist() }
        .onChange(of: gate.restriction) { _, _ in enforceAllowlist() }
        .task { for await s in await app.env.settings.updates() { theme = s.mobileTheme } }
        .tabMiniPlayer(visible: showsMiniPlayer)
        // Nach `tabMiniPlayer`, damit auch das System-Zubehör die Objekte bekommt.
        .environmentObject(app)
        .environmentObject(music)
        .environmentObject(kids)
        .handlesShortcuts(app: app, music: music, kids: kids, router: router)
        // Konto gewechselt: auch die gerade nicht sichtbare Musik-Startseite verwerfen.
        .onReceive(NotificationCenter.default.publisher(for: AccountModel.activeAccountChanged)) { _ in
            if !music.sections.isEmpty { Task { await music.loadHome() } }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { link.suspendForBackground(); WidgetBridge.refreshInBackground() } else if phase == .active { link.resumeFromBackground() }
        }
        .task {
            // Startargument `-screenshotPlay <ID>` (nur CI-Bildschirmfotos): Video direkt öffnen.
            if let id = UserDefaults.standard.string(forKey: "screenshotPlay"), !id.isEmpty {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard kids.block == nil else { return }
                app.play(VideoItem(videoId: id, title: id, thumbnailUrl: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"))
            }
        }
        .onOpenURL { url in
            guard kids.block == nil else { return } // Links dürfen die Sperre nicht umgehen
            switch DeepLink.parse(url.absoluteString) {
            case .play(let id, let start)?:
                playExternal(VideoItem(videoId: id, title: id, thumbnailUrl: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"), startAtMs: start.map { Int64($0) * 1000 })
            case .pair(let request)?: pendingPair = request  // Jede App/Webseite kann so einen Link auslösen: erst nach Bestätigung koppeln.
            case nil: break
            }
        }
        .alert("Mit Fernseher koppeln?", isPresented: Binding(get: { pendingPair != nil }, set: { if !$0 { pendingPair = nil } })) {
            Button("Koppeln") { if let r = pendingPair { LinkModel.shared.pair(with: r, requireCode: true) }; pendingPair = nil }
            Button("Abbrechen", role: .cancel) { pendingPair = nil }
        } message: { Text("„\(pendingPair?.name ?? "")“ (\(pendingPair?.host ?? "")) als Fernbedienung verbinden.") }
        .overlay { if let b = kids.block, !app.showPlayer { KidsBlockView(reason: b.reason).environmentObject(kids).accessibilityAddTraits(.isModal) } }
        .onChange(of: kids.block != nil) { _, blocked in
            guard blocked else { return }
            app.channelRoute = nil; pendingPair = nil
            // Auch Blätter aus den Reitern (Konto, Koppeln …) lägen über dem Sperrbild. Der Player sperrt sich selbst.
            if !app.showPlayer { Self.dismissSheets() }
        }
        .sheet(item: Binding(get: { app.showPlayer ? nil : app.channelRoute }, set: { app.channelRoute = $0 })) { c in
            NavigationStack { ChannelView(channel: c).doneToolbar { app.channelRoute = nil } }
                .withMiniPlayer()
                .environmentObject(app).environmentObject(music)
        }
        .onReceive(NotificationCenter.default.publisher(for: NewVideosService.openVideoNotification)) { n in
            if let v = n.object as? VideoItem { NewVideosService.pendingVideo = nil; if kids.block == nil { playExternal(v) } }
        }
        .task {
            let store = app.env.downloadStore
            let updates = await store.updates()
            activeDownloads = await store.pending().count
            for await _ in updates {
                let count = await store.pending().count
                if count != activeDownloads { activeDownloads = count }
            }
        }
        .task {
            VideoSurface.shared.onRestore = { app.showPlayer = true }
            WatchStatsStore.shared.start(app: app)
            kids.start(player: app.player); await kids.refreshPin()
            // Kaltstart per Benachrichtigung: die Meldung kam vor dem Abonnieren oben.
            if let v = NewVideosService.pendingVideo { NewVideosService.pendingVideo = nil; if kids.block == nil { playExternal(v) } }
        }
        .fullScreenCover(isPresented: $app.showPlayer) { PlayerScreen(player: app.player).environmentObject(app).environmentObject(kids)
                .overlay { if let b = kids.block { KidsBlockView(reason: b.reason).environmentObject(kids).accessibilityAddTraits(.isModal) } } }
    }
}
