import AppIntents
import SwiftUI
import GuevenCore

/// Kurzbefehle/Siri. Die Intents öffnen nur die App und merken die Aktion vor; ausgeführt wird sie in der Oberfläche,
/// damit Kindermodus-Sperren wie bei jedem Antippen gelten. Konto und Einstellungen öffnet keiner.
@MainActor
enum ShortcutCenter {
    enum Action { case favorites, continueWatching, search(String) }
    static let changed = Notification.Name("gt.shortcut")
    static let searchChanged = Notification.Name("gt.shortcutSearch")
    static var pending: Action?
    static var pendingQuery: String?

    static func submit(_ action: Action) {
        pending = action
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

struct PlayFavoritesIntent: AppIntent {
    static let title: LocalizedStringResource = "Lieblingssongs abspielen"
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult { ShortcutCenter.submit(.favorites); return .result() }
}

struct ContinueWatchingIntent: AppIntent {
    static let title: LocalizedStringResource = "Weiterschauen"
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @MainActor func perform() async throws -> some IntentResult { ShortcutCenter.submit(.continueWatching); return .result() }
}

struct SearchVideosIntent: AppIntent {
    static let title: LocalizedStringResource = "Suchen"
    static let openAppWhenRun = true
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @Parameter(title: "Suchbegriff") var query: String
    @MainActor func perform() async throws -> some IntentResult { ShortcutCenter.submit(.search(query)); return .result() }
}

struct GuevenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: PlayFavoritesIntent(), phrases: ["Lieblingssongs in \(.applicationName) abspielen"],
                    shortTitle: "Lieblingssongs", systemImageName: "heart.fill")
        AppShortcut(intent: ContinueWatchingIntent(), phrases: ["Weiterschauen in \(.applicationName)"],
                    shortTitle: "Weiterschauen", systemImageName: "play.circle")
        AppShortcut(intent: SearchVideosIntent(), phrases: ["In \(.applicationName) suchen"],
                    shortTitle: "Suchen", systemImageName: "magnifyingglass")
    }
}

private struct ShortcutHandler: ViewModifier {
    let app: AppModel
    let music: MusicModel
    let kids: KidsModel
    let router: TabRouter

    func body(content: Content) -> some View {
        content
            .task { await run() } // Kaltstart: Aktion kam vor dem Abonnieren
            .onReceive(NotificationCenter.default.publisher(for: ShortcutCenter.changed)) { _ in Task { await run() } }
    }

    @MainActor private func run() async {
        guard let action = ShortcutCenter.pending else { return }
        ShortcutCenter.pending = nil
        // Beim Kaltstart ist die Sperre noch nicht bewertet.
        await kids.tick(player: app.player, count: false)
        guard kids.block == nil else { return }
        app.channelRoute = nil
        if RootView.dismissSheets() { try? await Task.sleep(nanoseconds: 300_000_000) }
        switch action {
        case .favorites:
            await music.loadLiked()
            var songs = music.liked
            if songs.isEmpty {
                songs = await AppEnvironment.shared.library.favoriteSongItems().map { MusicSong(videoId: $0.videoId, title: $0.title, artists: $0.channelName, album: nil, thumbnailUrl: $0.thumbnailUrl, durationSeconds: $0.durationSeconds) }
            }
            if songs.isEmpty { NoticeCenter.shared.show("Noch keine Lieblingssongs.") }
            else if kids.block == nil { music.play(songs) }
        case .continueWatching:
            if let v = await AppEnvironment.shared.library.continueWatching(limit: 1).first {
                if kids.block == nil { app.play(v) }
            } else { NoticeCenter.shared.show("Nichts zum Weiterschauen.") }
        case .search(let query):
            app.showPlayer = false
            router.tab = 1
            ShortcutCenter.pendingQuery = query
            NotificationCenter.default.post(name: ShortcutCenter.searchChanged, object: nil)
        }
    }
}

@MainActor
extension View {
    /// Einbindung in `RootView`.
    func handlesShortcuts(app: AppModel, music: MusicModel, kids: KidsModel, router: TabRouter) -> some View {
        modifier(ShortcutHandler(app: app, music: music, kids: kids, router: router))
    }

    /// Einbindung in `SearchView`: übernimmt den Suchbegriff aus dem Kurzbefehl.
    func shortcutSearch(_ search: @escaping @MainActor (String) -> Void) -> some View {
        let take: @MainActor () -> Void = {
            guard let q = ShortcutCenter.pendingQuery else { return }
            ShortcutCenter.pendingQuery = nil
            search(q)
        }
        return task { take() }
            .onReceive(NotificationCenter.default.publisher(for: ShortcutCenter.searchChanged)) { _ in take() }
    }
}
