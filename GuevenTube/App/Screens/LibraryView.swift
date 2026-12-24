import SwiftUI
import GuevenCore

struct LibraryView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    /// Gemerkt: wer nur Musik nutzt, sieht beim nächsten Öffnen sofort die Musik-Mediathek.
    @AppStorage(AppMode.key) private var mode = "video"
    @State private var continueWatching: [VideoItem] = []
    @State private var watchLater: [VideoItem] = []
    @State private var signedIn = false
    @State private var loaded = false
    @State private var path: [Target] = []
    @ObservedObject private var gate = KidsGate.shared
    private let library = AppEnvironment.shared.library

    /// Kacheln sind Buttons mit Pfad statt `NavigationLink`: Mehrere Links in einer Listenzeile lösen sonst alle den letzten aus (immer „Verlauf“).
    private enum Target: Hashable { case favorites, musicPlaylists, musicHistory, audioDownloads, videoDownloads, playlists, subscriptions, history }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Picker("Bereich", selection: $mode) { Text("Video").tag("video"); Text("Musik").tag("music") }.pickerStyle(.segmented)
                }
                .listRowBackground(Color.clear)
                Section { tiles }
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                if mode != "music" {
                if loaded && continueWatching.isEmpty && watchLater.isEmpty { Text("Noch nichts gespeichert.").foregroundStyle(.secondary) }
                if !continueWatching.isEmpty {
                    Section("Weiterschauen") {
                        ForEach(continueWatching, id: \.videoId) { v in
                            VideoRow(item: v)
                                .swipeActions { Button("Entfernen", role: .destructive) { Task { await library.removeProgress(v.videoId); await reload() } } }
                        }
                    }
                }
                if !watchLater.isEmpty {
                    Section("Später ansehen") {
                        ForEach(watchLater, id: \.videoId) { v in
                            VideoRow(item: v, swipeToSave: false)
                                .swipeActions { Button("Entfernen", role: .destructive) { Task { await library.removeFromWatchLater(v.videoId); await reload() } } }
                        }
                    }
                }
                }
            }
            .gtList()
            .navigationDestination(for: Target.self) { target in
                switch target {
                case .favorites: FavoriteSongsView()
                case .musicPlaylists: MusicPlaylistsView()
                case .musicHistory: MusicHistoryView()
                case .audioDownloads: DownloadsView(kind: .audio)
                case .videoDownloads: DownloadsView(kind: .video)
                case .playlists: PlaylistsView()
                case .subscriptions: SubscriptionsView()
                case .history: HistoryView()
                }
            }
            .navigationTitle("Mediathek")
            .modeToolbar(picker: false)
            .task { await reload() }
            .onChange(of: gate.restriction) { _, _ in Task { await reload() } }
            .refreshable { await reload() }
            .onReceive(NotificationCenter.default.publisher(for: AccountModel.activeAccountChanged)) { _ in Task { await reload() } }
            .onChange(of: app.showPlayer) { _, shown in if !shown { Task { await reload() } } }
        }
    }

    /// Große Kacheln: die häufigsten Ziele ohne Scrollen.
    @ViewBuilder private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            if mode == "music" {
                Button { path.append(.favorites) } label: { LibraryTile(title: "Lieblingssongs (\(music.favorites.count))", icon: "heart.fill") }.buttonStyle(.borderless)
                Button { path.append(.musicPlaylists) } label: { LibraryTile(title: "Playlists", icon: "music.note.list") }.buttonStyle(.borderless)
                Button { path.append(.musicHistory) } label: { LibraryTile(title: "Zuletzt gehört", icon: "clock.arrow.circlepath") }.buttonStyle(.borderless)
                Button { path.append(.audioDownloads) } label: { LibraryTile(title: "Downloads", icon: "arrow.down.circle") }.buttonStyle(.borderless)
            } else {
                Button { path.append(.videoDownloads) } label: { LibraryTile(title: "Downloads", icon: "arrow.down.circle") }.buttonStyle(.borderless)
                Button { path.append(.playlists) } label: { LibraryTile(title: "Playlists", icon: "list.bullet.rectangle") }.buttonStyle(.borderless)
                Button { path.append(.subscriptions) } label: { LibraryTile(title: "Abos", icon: "person.2") }.buttonStyle(.borderless)
                if signedIn {
                    Button { path.append(.history) } label: { LibraryTile(title: "Verlauf", icon: "clock") }.buttonStyle(.borderless)
                }
            }
        }
    }

    private func reload() async {
        signedIn = await app.env.innerTube.hasAccount()
        let settings = await app.env.settings.current()
        continueWatching = await library.continueWatching().filter(settings.kidsAllows)
        watchLater = await library.watchLaterItems().filter(settings.kidsAllows)
        loaded = true
    }
}
