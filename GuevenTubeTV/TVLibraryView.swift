import SwiftUI
import GuevenCore

struct TVLibraryView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    @State private var continueWatching: [VideoItem] = []
    @State private var watchLater: [VideoItem] = []
    @State private var subs: [LocalSubscription] = []
    @State private var history: [VideoItem] = []
    private let library = AppEnvironment.shared.library

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !continueWatching.isEmpty { TVShelfRow(title: "Weiterschauen", items: continueWatching) }
                    if !watchLater.isEmpty { TVShelfRow(title: "Später ansehen", items: watchLater) }
    if !history.isEmpty { TVShelfRow(title: "Verlauf (YouTube)", items: history) }
                    if !subs.isEmpty {
                        Text("Abos").font(.title3.weight(.semibold)).padding(.leading, 80)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 30) {
                                ForEach(subs, id: \.channelId) { s in
                                    Button { app.channelRoute = ChannelRef(channelId: s.channelId, name: s.name, avatarUrl: s.avatarUrl) } label: {
                                        Text(s.name).font(.callout.weight(.semibold)).lineLimit(1).padding(20).frame(width: 300)
                                    }.buttonStyle(.card)
                                }
                            }.padding(.horizontal, 80).padding(.vertical, 20)
                        }
                    }
                    if !music.favorites.isEmpty {
                        Text("Lieblingssongs").font(.title3.weight(.semibold)).padding(.leading, 80)
                        VStack(spacing: 12) {
                            ForEach(Array(music.favorites.enumerated()), id: \.offset) { i, s in
                                TVSongRow(song: s) { music.play(music.favorites, index: i) }
                            }
                        }.tvPage()
                    }
                    Text("Musik-Playlists").font(.title3.weight(.semibold)).padding(.leading, 80)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(music.playlists, id: \.id) { p in
                            NavigationLink(value: p.id) {
                                Text("\(p.name) · \(p.itemCount)").font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            }.buttonStyle(.card)
                        }
                        Button { Task { let n = "Playlist \(music.playlists.count + 1)"; _ = await library.musicPlaylistId(named: n); await music.reloadPlaylists() } } label: {
                            Label("Neue Playlist", systemImage: "plus").padding(10)
                        }
                    }.padding(.horizontal, 80)
                    if continueWatching.isEmpty && watchLater.isEmpty && subs.isEmpty && music.favorites.isEmpty && music.playlists.isEmpty {
                        Text("Noch nichts gespeichert. Auf Karten lange drücken: „Später ansehen“.").foregroundStyle(.secondary).tvPage()
                    }
                }
                .padding(.vertical, 30)
            }
            .navigationDestination(for: Int64.self) { id in TVLocalPlaylistView(playlistId: id).environmentObject(music) }
            .task {
                await reload()
                if let json = try? await app.env.innerTube.browse(browseId: InnerTubeService.browseHistory) {
                    history = Array(InnerTubeParser.parseFeed(json, defaultShelfTitle: "Verlauf").shelves.flatMap(\.items).prefix(30))
                }
                await music.reloadFavorites(); await music.reloadPlaylists()
                for await _ in await library.updates() { await reload() }
            }
        }
    }

    private func reload() async {
        continueWatching = await library.continueWatching()
        watchLater = await library.watchLaterItems()
        subs = await library.subscriptions()
    }
}

/// Eigene Musik-Playlist: abspielen, Titel entfernen (langes Drücken), Playlist löschen.
struct TVLocalPlaylistView: View {
    @EnvironmentObject var music: MusicModel
    @Environment(\.dismiss) private var dismiss
    let playlistId: Int64
    @State private var songs: [MusicSong] = []
    private let library = AppEnvironment.shared.library

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button { music.play(songs, index: 0) } label: { Label("Alle abspielen", systemImage: "play.fill").padding(10) }.disabled(songs.isEmpty)
                    Button("Playlist löschen", role: .destructive) { Task { await library.deletePlaylist(playlistId); await music.reloadPlaylists(); dismiss() } }
                }
                if songs.isEmpty { Text("Leer. Auf einem Song lange drücken → „Zu Playlist“.").foregroundStyle(.secondary) }
                ForEach(Array(songs.enumerated()), id: \.offset) { i, s in
                    TVSongRow(song: s, action: { music.play(songs, index: i) }, removeFromPlaylist: {
                        Task { await library.remove(videoId: s.videoId, from: playlistId); await reload(); await music.reloadPlaylists() }
                    })
                }
            }.tvPage().padding(.vertical, 30)
        }
        .task { await reload() }
    }

    private func reload() async {
        songs = await library.items(in: playlistId).map {
            MusicSong(videoId: $0.videoId, title: $0.title, artists: $0.channelName, album: nil, thumbnailUrl: $0.thumbnailUrl, durationSeconds: $0.durationSeconds)
        }
    }
}
