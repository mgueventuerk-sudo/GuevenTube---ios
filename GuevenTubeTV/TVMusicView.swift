import SwiftUI
import GuevenCore

struct TVMusicView: View {
    @EnvironmentObject var music: MusicModel
    @EnvironmentObject var app: AppModel
    @State private var path: [MusicCollection] = []
    @State private var query = ""

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    // Eigenes Suchfeld statt `.searchable`: Das System-Suchfeld ließ sich aus der oberen Leiste per „Runter“ nicht verlassen.
                    TextField("Musik suchen", text: $query).onSubmit { Task { await music.search(query) } }
                    if query.isEmpty && music.searchQuery.isEmpty {
                        NavigationLink { TVLikedSongsView() } label: {
                            Label("Lieblingssongs", systemImage: "heart.fill").padding(10)
                        }
                    }
                    if !query.isEmpty || !music.searchQuery.isEmpty {
                        Picker("Filter", selection: Binding(get: { music.filter }, set: { f in Task { await music.setFilter(f) } })) {
                            ForEach(MusicModel.SearchFilter.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    Button { Task { if music.searchQuery.isEmpty { await music.loadHome() } else { await music.search(music.searchQuery) } } } label: {
                        Label("Aktualisieren", systemImage: "arrow.clockwise").padding(10)
                    }
                    if let e = music.error { Text(e).foregroundStyle(.secondary) }
                    TVMusicSectionsView(sections: music.sections)
                    if music.continuation != nil {
                        Button { Task { await music.loadMore() } } label: {
                            HStack { if music.loadingMore { ProgressView() }; Text("Mehr laden").padding(10) }
                        }                        // Lazy: erscheint erst beim Scrollen ans Ende, dann lädt es von selbst wie bei YouTube.
                        .onAppear { Task { await music.loadMore() } }
                    }
                }
                .tvPage().padding(.vertical, 30)
            }
            .overlay { if music.loading && music.sections.isEmpty { ProgressView() } }
            .onChange(of: query) { _, new in if new.isEmpty, !music.searchQuery.isEmpty { Task { await music.loadHome() } } }
            .navigationDestination(for: MusicCollection.self) { TVMusicDetailView(collection: $0) }
            // Nach einem Weltwechsel ist die Ansicht neu, die Suche im Modell aber noch aktiv: Feld wieder füllen.
            .onAppear { if query.isEmpty { query = music.searchQuery } }
            .task { if music.sections.isEmpty { await music.loadHome() } }
        }
        .environment(\.tvOpenCollection) { path.append($0) }
    }
}

/// Lieblingssongs aus YouTube Music („Gefällt mir“), nicht die lokale Herz-Liste.
struct TVLikedSongsView: View {
    @EnvironmentObject var music: MusicModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Lieblingssongs").font(.title2.bold())
                switch music.likedState {
                case .idle, .loading: ProgressView()
                case .signedOut: Text("Nicht angemeldet. Melde dich im Konto-Tab mit YouTube an.").foregroundStyle(.secondary)
                case .failed(let message): Text("Lieblingssongs konnten nicht geladen werden: \(message)").foregroundStyle(.secondary)
                case .loaded:
                    if music.liked.isEmpty {
                        Text("Keine Lieblingssongs in YouTube Music gefunden.").foregroundStyle(.secondary)
                    } else {
                        HStack {
                            Button { music.play(music.liked, index: 0) } label: { Label("Alle abspielen", systemImage: "play.fill").padding(10) }
                            Button { music.play(music.liked, index: 0); music.toggleShuffle() } label: { Label("Zufällig", systemImage: "shuffle").padding(10) }
                        }
                        ForEach(Array(music.liked.enumerated()), id: \.offset) { i, s in
                            TVSongRow(song: s) { music.play(music.liked, index: i) }
                        }
                    }
                }
            }
            .tvPage().padding(.vertical, 30)
        }
        .task { await music.loadLiked() }
        .tvSubpage()
    }
}

struct TVMusicDetailView: View {
    @EnvironmentObject var music: MusicModel
    let collection: MusicCollection
    @State private var detail: MusicDetail?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(detail?.title.isEmpty == false ? detail!.title : collection.title).font(.title2.bold())
                if let error { Text(error).foregroundStyle(.secondary) }
                if let d = detail {
                    if !d.tracks.isEmpty {
                        HStack {
                            Button { music.play(d.tracks, index: 0) } label: { Label("Alle abspielen", systemImage: "play.fill").padding(10) }
                            Button { music.play(d.tracks, index: 0); music.toggleShuffle() } label: { Label("Zufällig", systemImage: "shuffle").padding(10) }
                        }
                        ForEach(Array(d.tracks.enumerated()), id: \.offset) { i, s in
                            TVSongRow(song: s) { music.play(d.tracks, index: i) }
                        }
                    }
                    TVMusicSectionsView(sections: d.sections)
                } else if error == nil { ProgressView() }
            }
            .tvPage().padding(.vertical, 30)
        }
        .task {
            do { detail = try await music.detail(collection.browseId) } catch { self.error = GTError.text(error) }
        }
        .tvSubpage()
    }
}
