import SwiftUI
import GuevenCore

struct TVLibraryView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    @Environment(\.tvAccountId) private var accountId
    @State private var loadedFor: String?
    @State private var continueWatching: [VideoItem] = []
    @State private var watchLater: [VideoItem] = []
    @State private var subs: [LocalSubscription] = []
    @State private var accountSubs: [SubscribedChannel] = []
    /// Hinweis statt stillem Ausblenden, wenn die Konto-Abos nicht geladen werden konnten oder leer sind.
    @State private var subsNote: String?
    @State private var history: [VideoItem] = []
    private let library = AppEnvironment.shared.library
    @ObservedObject private var gate = TVKidsGate.shared
    private var shownSubs: [SubRow] { gate.restriction.map { allow in allSubs.filter { allow.allowsChannel($0.channelId) } } ?? allSubs }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !continueWatching.isEmpty { TVShelfRow(title: "Weiterschauen", items: continueWatching) }
                    if !watchLater.isEmpty { TVShelfRow(title: "Später ansehen", items: watchLater) }
                    Text("Abos").tvSection().padding(.leading, 80)
                    if shownSubs.isEmpty {
                        Text(subsNote ?? "Keine Abos gefunden. Kanal öffnen → Abonnieren.").foregroundStyle(.secondary).padding(.horizontal, 80)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 30) {
                                ForEach(shownSubs, id: \.channelId) { c in
                                    Button { app.channelRoute = ChannelRef(channelId: c.channelId, name: c.name, avatarUrl: c.avatarUrl) } label: {
                                        HStack(spacing: 10) {
                                            Text(c.name).font(.callout.weight(.semibold)).lineLimit(1)
                                            if c.isNew { Circle().fill(GT.accent).frame(width: 12, height: 12) }
                                        }.padding(20).frame(width: 300)
                                    }.buttonStyle(TVRowStyle())
                                }
                            }.padding(.horizontal, 80).padding(.vertical, 20)
                        }
                    }
                    if !history.isEmpty { TVShelfRow(title: "Verlauf (YouTube)", items: history) }
                    if gate.restriction == nil, !music.favorites.isEmpty {
                        Text("Lieblingssongs").tvSection().padding(.leading, 80)
                        VStack(spacing: 12) {
                            ForEach(Array(music.favorites.enumerated()), id: \.offset) { i, s in
                                TVSongRow(song: s) { music.play(music.favorites, index: i) }
                            }
                        }.tvPage()
                    }
                    // Musik hat keine Freigaben: im Kindermodus „Nur Freigegebenes“ ausgeblendet.
                    if gate.restriction == nil {
                    Text("Musik-Playlists").tvSection().padding(.leading, 80)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(music.playlists, id: \.id) { p in
                            NavigationLink(value: p.id) {
                                Text("\(p.name) · \(p.itemCount)").font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            }.buttonStyle(TVRowStyle())
                        }
                        Button { Task { let n = tvNewPlaylistName(music.playlists.map(\.name)); _ = await library.musicPlaylistId(named: n); await music.reloadPlaylists() } } label: {
                            Label("Neue Playlist", systemImage: "plus").padding(10)
                        }
                    }.padding(.horizontal, 80)
                    }
                    if continueWatching.isEmpty && watchLater.isEmpty && allSubs.isEmpty && music.favorites.isEmpty && music.playlists.isEmpty {
                        Text("Noch nichts gespeichert. Auf Karten lange drücken: „Später ansehen“.").foregroundStyle(.secondary).tvPage()
                    }
                    // Audit F3: Die lokale Mediathek liegt auf tvOS in Caches (kein dauerhafter Speicher ohne Signierung/iCloud).
                    Text("Hinweis: Lokale Abos, Verlauf und Playlists liegen im Zwischenspeicher des Apple TV. tvOS kann ihn bei knappem Speicher leeren. Mit angemeldetem Konto bleiben Abos und Playlists bei YouTube erhalten.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 80)
                }
                .padding(.vertical, 30)
            }
            .navigationDestination(for: Int64.self) { id in TVLocalPlaylistView(playlistId: id).environmentObject(music) }
            .task(id: accountId) {
                guard let accountId else { return }
                if let loadedFor, loadedFor != accountId { accountSubs = []; subsNote = nil; history = [] }
                loadedFor = accountId
                await reload()
                await loadAccountSubs()
                if let json = try? await app.env.innerTube.browse(browseId: InnerTubeService.browseHistory), !Task.isCancelled {
                    history = Array(InnerTubeParser.parseFeed(json, defaultShelfTitle: "Verlauf").shelves.flatMap(\.items).prefix(30))
                }
                await music.reloadFavorites(); await music.reloadPlaylists()
                for await _ in await library.updates() { await reload() }
            }
        }
    }

    /// Abos des angemeldeten Kontos (wie auf dem iPhone) und lokale Abos dieses Geräts, ohne Doppelte.
    private var allSubs: [SubRow] {
        var seen = Set<String>()
        let rows = accountSubs.map { SubRow(channelId: $0.channelId, name: $0.name, avatarUrl: $0.avatarUrl, isNew: $0.hasNewContent) }
            + subs.map { SubRow(channelId: $0.channelId, name: $0.name, avatarUrl: $0.avatarUrl, isNew: false) }
        return rows.filter { seen.insert($0.channelId).inserted }
    }

    private struct SubRow { let channelId: String; let name: String; let avatarUrl: String?; let isNew: Bool }

    private func loadAccountSubs() async {
        guard await app.env.innerTube.hasAccount() else { subsNote = "Nicht angemeldet. Unter Konto anmelden, um deine Abos zu sehen."; return }
        do {
            let json = try await app.env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions)
            guard !Task.isCancelled else { return }
            accountSubs = InnerTubeParser.parseSubscriptionChannels(json)
            subsNote = accountSubs.isEmpty ? "Keine Abos im Konto gefunden." : nil
        } catch { if !Task.isCancelled { subsNote = GTError.text(error) } }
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
    @State private var confirmDelete = false
    private let library = AppEnvironment.shared.library

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button { music.play(songs, index: 0) } label: { Label("Alle abspielen", systemImage: "play.fill").padding(10) }.disabled(songs.isEmpty)
                    Button("Playlist löschen", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("Playlist wirklich löschen?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Löschen", role: .destructive) { Task { await library.deletePlaylist(playlistId); await music.reloadPlaylists(); dismiss() } }
                            Button("Abbrechen", role: .cancel) {}
                        }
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
        .tvSubpage()
    }

    private func reload() async {
        songs = await library.items(in: playlistId).map {
            MusicSong(videoId: $0.videoId, title: $0.title, artists: $0.channelName, album: nil, thumbnailUrl: $0.thumbnailUrl, durationSeconds: $0.durationSeconds)
        }
    }
}
