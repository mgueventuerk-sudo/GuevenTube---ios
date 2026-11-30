import SwiftUI
import GuevenCore

/// Ziele der Mediathek-Kacheln. Programmatische Navigation statt mehrerer `NavigationLink`s in einer
/// `LazyVGrid`/`List`-Zeile: Dort kann iOS einen einzigen Kachel-Tipp auf alle Links anwenden und die
/// Ziele gestapelt öffnen (zuletzt sichtbar: Verlauf).
private enum LibraryDestination: Hashable {
    case favoriteSongs, musicPlaylists, musicHistory, audioDownloads
    case videoDownloads, playlists, subscriptions, history
}

struct LibraryView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    /// Gemerkt: wer nur Musik nutzt, sieht beim nächsten Öffnen sofort die Musik-Mediathek.
    @AppStorage(AppMode.key) private var mode = "video"
    @State private var continueWatching: [VideoItem] = []
    @State private var watchLater: [VideoItem] = []
    @State private var signedIn = false
    @State private var path: [LibraryDestination] = []
    private let library = AppEnvironment.shared.library

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                List {
                    Section {
                        Picker("Bereich", selection: $mode) { Text("Video").tag("video"); Text("Musik").tag("music") }.pickerStyle(.segmented)
                    }
                    .listRowBackground(Color.clear)
                    Section { tiles }
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 8, trailing: 16))
                    if mode != "music" {
                    if continueWatching.isEmpty && watchLater.isEmpty { Text("Noch nichts gespeichert.").foregroundStyle(.secondary) }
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
                                VideoRow(item: v)
                                    .swipeActions { Button("Entfernen", role: .destructive) { Task { await library.removeFromWatchLater(v.videoId); await reload() } } }
                            }
                        }
                    }
                    }
                }
                .gtList()
            }
            .navigationTitle("Mediathek")
            .modeToolbar(picker: false)
            .task { await reload() }
            .refreshable { await reload() }
            .onChange(of: app.showPlayer) { _, shown in if !shown { Task { await reload() } } }
            .navigationDestination(for: LibraryDestination.self) { destination in
                screen(for: destination)
            }
        }
    }


    @ViewBuilder private func screen(for destination: LibraryDestination) -> some View {
        switch destination {
        case .favoriteSongs: FavoriteSongsView()
        case .musicPlaylists: MusicPlaylistsView()
        case .musicHistory: MusicHistoryView()
        case .audioDownloads: DownloadsView(kind: .audio)
        case .videoDownloads: DownloadsView(kind: .video)
        case .playlists: PlaylistsView()
        case .subscriptions: SubscriptionsView()
        case .history: HistoryView()
        }
    }

    private func tileButton(_ title: String, icon: String, destination: LibraryDestination) -> some View {
        Button { path.append(destination) } label: { LibraryTile(title: title, icon: icon) }
            .buttonStyle(.plain)
    }

    /// Große Kacheln: die häufigsten Ziele ohne Scrollen.
    @ViewBuilder private var tiles: some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let spacing: CGFloat = 10
        LazyVGrid(columns: columns, spacing: spacing) {
            if mode == "music" {
                tileButton("Lieblingssongs (\(music.favorites.count))", icon: "heart.fill", destination: .favoriteSongs)
                tileButton("Playlists", icon: "music.note.list", destination: .musicPlaylists)
                tileButton("Zuletzt gehört", icon: "clock.arrow.circlepath", destination: .musicHistory)
                tileButton("Downloads", icon: "arrow.down.circle", destination: .audioDownloads)
            } else {
                tileButton("Downloads", icon: "arrow.down.circle", destination: .videoDownloads)
                tileButton("Playlists", icon: "list.bullet.rectangle", destination: .playlists)
                tileButton("Abos", icon: "person.2", destination: .subscriptions)
                if signedIn { tileButton("Verlauf", icon: "clock", destination: .history) }
            }
        }
    }

    private func reload() async {
        signedIn = await app.env.innerTube.hasAccount()
        continueWatching = await library.continueWatching()
        watchLater = await library.watchLaterItems()
    }
}
