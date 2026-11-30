import SwiftUI
import GuevenCore

/// Videokarte für die Fernbedienung: Fokus hebt die Karte an (`.card`), Select spielt ab, langes Drücken öffnet das Menü.
struct TVVideoCard: View {
    @EnvironmentObject private var app: AppModel
    let item: VideoItem

    var body: some View {
        Button { app.play(item) } label: {
            VStack(alignment: .leading, spacing: 10) {
                AsyncImage(url: URL(string: item.thumbnailUrl)) { phase in
                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { GT.surface }
                }
                .aspectRatio(16 / 9, contentMode: .fit).clipped()
                .overlay(alignment: .bottomTrailing) { badge.padding(8) }
                Text(item.title).font(.callout.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text([item.channelName, item.viewCountText, item.publishedText].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.bottom, 8)
        }
        .buttonStyle(.card)
        .frame(width: 420)
        .contextMenu {
            Button("Später ansehen", systemImage: "clock") { Task { await AppEnvironment.shared.library.addToWatchLater(item) } }
            if let id = item.channelId, let name = item.channelName {
                Button("Kanal „\(name)“", systemImage: "person.crop.circle") { app.channelRoute = ChannelRef(channelId: id, name: name) }
            }
        }
    }

    @ViewBuilder private var badge: some View {
        if item.isLive {
            Text("LIVE").font(.caption2.bold()).padding(6).background(GT.live, in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white)
        } else if let d = item.durationSeconds {
            Text(Self.format(d)).font(.caption2.weight(.semibold)).monospacedDigit().padding(6)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white)
        }
    }

    static func format(_ seconds: Int64) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Eine Reihe wie auf dem Apple-TV-Startbildschirm: Titel, darunter waagerecht scrollbare Karten.
struct TVShelfRow: View {
    let title: String
    let items: [VideoItem]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title3.weight(.semibold)).padding(.leading, 80)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(items, id: \.videoId) { TVVideoCard(item: $0) }
                }
                .padding(.horizontal, 80).padding(.vertical, 30)
            }
        }
    }
}

/// Zeile für einen Musiktitel.
private struct TVOpenCollectionKey: EnvironmentKey { static let defaultValue: ((MusicCollection) -> Void)? = nil }
extension EnvironmentValues {
    /// Wird von Seiten mit eigenem Navigationspfad gesetzt (Musik), damit „Zum Interpreten/Album“ im Menü funktioniert.
    var tvOpenCollection: ((MusicCollection) -> Void)? {
        get { self[TVOpenCollectionKey.self] }
        set { self[TVOpenCollectionKey.self] = newValue }
    }
}

/// Songzeile: Select spielt ab, langes Drücken öffnet das Menü (Favorit, Als Nächstes, Warteschlange, Radio, Playlist, Interpret/Album).
struct TVSongRow: View {
    @EnvironmentObject private var music: MusicModel
    @Environment(\.tvOpenCollection) private var open
    let song: MusicSong
    let action: () -> Void
    var removeFromPlaylist: (() -> Void)? = nil

    var body: some View {
        Button(action: action) {
            HStack(spacing: 24) {
                AsyncImage(url: URL(string: song.thumbnailUrl ?? "")) { phase in
                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { GT.surface }
                }
                .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title).font(.headline).lineLimit(1)
                    if let a = song.artists { Text(a).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                if music.isFavorite(song) { Image(systemName: "heart.fill").foregroundStyle(GT.accent) }
            }
            .padding(12)
        }
        .buttonStyle(.card)
        .contextMenu {
            Button(music.isFavorite(song) ? "Aus Favoriten entfernen" : "Zu Favoriten", systemImage: music.isFavorite(song) ? "heart.slash" : "heart") { music.toggleFavorite(song) }
            Button("Als Nächstes spielen", systemImage: "text.insert") { music.playNext(song) }
            Button("In Warteschlange", systemImage: "text.append") { music.enqueue(song) }
            Button("Radio starten", systemImage: "dot.radiowaves.left.and.right") { music.play([song]) }
            Menu("Zu Playlist", systemImage: "music.note.list") {
                ForEach(music.playlists, id: \.id) { p in Button(p.name) { music.add(song, toPlaylist: p.id) } }
                Button("Neue Playlist", systemImage: "plus") {
                    Task {
                        let name = "Playlist \(music.playlists.count + 1)"
                        if let id = await AppEnvironment.shared.library.musicPlaylistId(named: name) { music.add(song, toPlaylist: id) }
                    }
                }
            }
            if let open {
                if let id = song.artistBrowseId { Button("Zum Interpreten", systemImage: "person") { open(MusicCollection(browseId: id, kind: .artist, title: song.artists ?? "Interpret", subtitle: nil, thumbnailUrl: nil)) } }
                if let id = song.albumBrowseId { Button("Zum Album", systemImage: "square.stack") { open(MusicCollection(browseId: id, kind: .album, title: song.album ?? "Album", subtitle: nil, thumbnailUrl: song.thumbnailUrl)) } }
            }
            if let removeFromPlaylist { Button("Aus Playlist entfernen", systemImage: "trash", role: .destructive, action: removeFromPlaylist) }
        }
    }
}

/// Abschnitte der Musikseiten (Startseite, Suche, Interpret): Kacheln für Alben/Playlists/Interpreten, Zeilen für Songs.
struct TVMusicSectionsView: View {
    @EnvironmentObject var music: MusicModel
    let sections: [MusicSection]

    var body: some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
            let songs = section.items.compactMap { item -> MusicSong? in if case .song(let s) = item { return s }; return nil }
            let collections = section.items.compactMap { item -> MusicCollection? in if case .collection(let c) = item { return c }; return nil }
            if !section.title.isEmpty { Text(section.title).font(.title3.weight(.semibold)) }
            if !collections.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 36) {
                        ForEach(collections, id: \.browseId) { c in
                            NavigationLink(value: c) {
                                VStack(alignment: .leading, spacing: 8) {
                                    AsyncImage(url: URL(string: c.thumbnailUrl ?? "")) { phase in
                                        if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { GT.surface }
                                    }
                                    .frame(width: 260, height: 260).clipped()
                                    Text(c.title).font(.callout.weight(.semibold)).lineLimit(1).frame(width: 260, alignment: .leading)
                                }
                            }
                            .buttonStyle(.card)
                        }
                    }
                    .padding(.vertical, 30)
                }
            }
            ForEach(Array(songs.enumerated()), id: \.offset) { i, s in
                TVSongRow(song: s) { music.play(songs, index: i) }
            }
        }
    }
}

extension View {
    /// Seitenrand für Listen und Raster auf dem Fernseher.
    func tvPage() -> some View { padding(.horizontal, 80) }
}
