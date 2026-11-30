import SwiftUI
import GuevenCore

struct TVLibraryView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    @State private var continueWatching: [VideoItem] = []
    @State private var watchLater: [VideoItem] = []
    @State private var subs: [LocalSubscription] = []
    @State private var history: [VideoItem] = []
    @State private var playlists: [LocalPlaylistWithCount] = []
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
                    if !playlists.isEmpty {
                        Text("Playlists").font(.title3.weight(.semibold)).padding(.leading, 80)
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(playlists, id: \.id) { p in
                                Text("\(p.name) · \(p.itemCount)").font(.callout).padding(.leading, 80)
                            }
                        }
                    }
                    if continueWatching.isEmpty && watchLater.isEmpty && subs.isEmpty && music.favorites.isEmpty && playlists.isEmpty {
                        Text("Noch nichts gespeichert. Auf Karten lange drücken: „Später ansehen“.").foregroundStyle(.secondary).tvPage()
                    }
                }
                .padding(.vertical, 30)
            }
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
        playlists = await library.playlists().filter { !$0.isMusic }
    }
}
