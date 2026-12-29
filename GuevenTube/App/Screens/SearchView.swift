import SwiftUI
import GuevenCore

struct SearchView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    enum Scope: String, CaseIterable, Identifiable { case all = "Alle", videos = "Videos", music = "Musik"; var id: String { rawValue } }
    @State private var scope: Scope = .all
    @State private var musicItems: [MusicItem] = []
    @State private var query = ""
    @State private var results: [SearchResult] = []
    @State private var continuation: String?
    @State private var correction: SearchCorrection?
    @State private var activeQuery = ""
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?
    /// Zählt jede neue Suche hoch: eine späte Antwort einer älteren Suche wird verworfen.
    @State private var generation = 0
    @StateObject private var downloads = DownloadsModel()
    @State private var recent: [String] = []
    /// Läuft gerade `open(playlist)`: weitere Tipps starten die Wiedergabe nicht mehrfach.
    @State private var openingPlaylist = false
    @ObservedObject private var gate = KidsGate.shared
    private let library = AppEnvironment.shared.library

    var body: some View {
        NavigationStack {
            List {
                if !searched, results.isEmpty, musicItems.isEmpty, !loading, query.isEmpty, !recent.isEmpty {
                    Section {
                        ForEach(recent.prefix(12), id: \.self) { r in
                            Button { query = r; Task { await run(r) } } label: { Label(r, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary) }
                                .listRowBackground(GT.background)
                        }
                    } header: {
                        HStack {
                            Text("Zuletzt gesucht")
                            Spacer()
                            Button("Löschen") { Task { await library.clearSearches(); recent = [] } }.font(.footnote)
                        }
                    }
                }
                if let error { Text(error).font(.subheadline).foregroundStyle(GT.secondaryText).listRowBackground(GT.background) }
                if let c = correction, scope != .music { correctionRow(c) }
                if scope != .videos, gate.restriction == nil, !musicItems.isEmpty {
                    let shown = scope == .all ? Array(musicItems.prefix(6)) : musicItems
                    let songs = shown.compactMap { item -> MusicSong? in if case .song(let s) = item { return s }; return nil }
                    Section(scope == .all ? "Musik" : "") {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, item in musicRow(item, songs: songs) }
                    }
                }
                if scope != .music {
                    let shown = shownResults
                    let lastKey = shown.last?.key
                    ForEach(shown, id: \.key) { r in
                        resultRow(r)
                            .onAppear { if r.key == lastKey { Task { await more() } } }
                    }
                }
                // Rückfall, falls mehrere Seiten nacheinander nichts Neues brachten (dann gibt es keine neue letzte Zeile).
                if scope != .music, continuation != nil, !loading, !results.isEmpty {
                    Button("Mehr laden") { Task { await more() } }.listRowBackground(GT.background)
                }
                if loading && !results.isEmpty { ProgressView().frame(maxWidth: .infinity).listRowBackground(GT.background) }
            }
            .gtList()
            .overlay {
                if loading && results.isEmpty && musicItems.isEmpty { ProgressView() }
                else if searched && visibleEmpty && error == nil { Text("Keine Ergebnisse.").foregroundStyle(GT.secondaryText) }
            }
            .downloadNotice(downloads)
            .navigationTitle("Suche")
            .modeToolbar(picker: false)
            .task {
                recent = await library.recentSearches(limit: 30)
                // Startargument `-screenshotQuery …` (nur CI-Bildschirmfotos): Suche automatisch ausführen.
                if query.isEmpty, let q = UserDefaults.standard.string(forKey: "screenshotQuery"), !q.isEmpty { query = q; await run(q) }
            }
            .navigationDestination(for: MusicCollection.self) { MusicDetailView(collection: $0) }
            .searchable(text: $query, prompt: "Videos & Musik suchen")
            .searchSuggestions {
                ForEach(suggestions, id: \.self) { r in
                    Button { query = r; Task { await run(r) } } label: { Label(r, systemImage: "clock.arrow.circlepath") }
                }
            }
            .searchScopes($scope) { ForEach(Scope.allCases) { Text($0.rawValue).tag($0) } }
            .onAppear { if query.isEmpty { scope = UserDefaults.standard.string(forKey: AppMode.key) == "music" ? .music : .all } }
            .onSubmit(of: .search) { Task { await run(query) } }
            .shortcutSearch { q in query = q; Task { await run(q) } }
            .onChange(of: query) { _, new in
                if new.isEmpty { generation += 1; results = []; musicItems = []; continuation = nil; correction = nil; error = nil; searched = false; loading = false
                    Task { recent = await library.recentSearches(limit: 30) } }
            }
        }
    }

    /// Passende frühere Suchen beim Tippen; keine mehr, sobald genau diese Eingabe gesucht wurde.
    private var suggestions: [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q != activeQuery else { return [] }
        return Array(recent.filter { $0 != q && $0.localizedCaseInsensitiveContains(q) }.prefix(6))
    }

    /// Kindermodus „Nur Freigegebenes“: nur freigegebene Videos und Kanäle, keine Playlists und keine Musik.
    private var shownResults: [SearchResult] {
        guard let allow = gate.restriction else { return results }
        return results.compactMap { r -> SearchResult? in
            switch r {
            case .video(let v): return allow.allows(v) ? r : nil
            case .channel(let c): return allow.allowsChannel(c.channelId) ? r : nil
            case .playlist: return nil
            case .row(let title, let items, let isShorts):
                let ok = allow.filter(items)
                return ok.isEmpty ? nil : .row(title: title, items: ok, isShorts: isShorts)
            }
        }
    }

    private var visibleEmpty: Bool {
        if gate.restriction != nil { return shownResults.isEmpty }
        return switch scope { case .videos: results.isEmpty; case .music: musicItems.isEmpty; case .all: results.isEmpty && musicItems.isEmpty }
    }

    @ViewBuilder private func musicRow(_ item: MusicItem, songs: [MusicSong]) -> some View {
        switch item {
        case .song(let s):
            HStack(spacing: 0) {
                Button { music.play(songs, index: songs.firstIndex(of: s) ?? 0) } label: { MusicSongRow(song: s) }.buttonStyle(.plain)
                Menu {
                    SongQueueActions(song: s, music: music)
                    if !gate.active { Button { downloads.enqueue(songs: [s]) } label: { Label("Herunterladen", systemImage: "arrow.down.circle") } }
                } label: { MoreIcon() }
            }
                .listRowBackground(GT.background)
                .contextMenu {
                    SongQueueActions(song: s, music: music)
                    if !gate.active { Button { downloads.enqueue(songs: [s]) } label: { Label("Herunterladen", systemImage: "arrow.down.circle") } }
                }
        case .collection(let c):
            NavigationLink(value: c) {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: item.thumbnailUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                        .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading) {
                        Text(item.title).lineLimit(1)
                        if let t = item.subtitle { Text(t).font(.caption).foregroundStyle(GT.secondaryText).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
            }
            .listRowBackground(GT.background)
            .contextMenu { collectionDownload(c, downloads: downloads, music: music) }
        }
    }

    @ViewBuilder private func resultRow(_ r: SearchResult) -> some View {
        switch r {
        case .video(let v):
            VideoRow(item: v, style: .card)
        case .channel(let c):
            Button { app.channelRoute = ChannelRef(channelId: c.channelId, name: c.name, avatarUrl: c.avatarUrl) } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: c.avatarUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                        .frame(width: 56, height: 56).clipShape(Circle())
                    VStack(alignment: .leading) {
                        Text(c.name).font(.subheadline.weight(.semibold))
                        if let s = c.subscriberText { Text(s).font(.caption).foregroundStyle(GT.secondaryText) }
                    }
                    Spacer()
                }
            }.buttonStyle(.plain).listRowBackground(GT.background)
                .contextMenu {
                    if !gate.active { DownloadQualityMenu(title: "Videos herunterladen (erste Seite)") { downloads.enqueue(channelId: c.channelId, quality: $0, using: app.env.innerTube) } }
                }
        case .playlist(let p):
            Button { Task { await open(p) } } label: {
                HStack(spacing: 12) {
                    AsyncImage(url: URL(string: p.thumbnailUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                        .frame(width: 120, height: 68).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Text([p.isMix ? "Mix" : "Playlist", p.ownerName, p.videoCountText].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(GT.secondaryText).lineLimit(1)
                    }
                    Spacer()
                }
            }.buttonStyle(.plain).disabled(openingPlaylist).listRowBackground(GT.background)
                .contextMenu {
                    if gate.active {
                    } else if p.isMix {
                        DownloadQualityMenu(title: "Mix-Auswahl herunterladen") { downloads.enqueue(mix: p, quality: $0, using: app.env.innerTube) }
                    } else if p.browseId != nil {
                        DownloadQualityMenu(title: "Alle herunterladen") { downloads.enqueue(playlist: p, quality: $0, using: app.env.innerTube) }
                    }
                }
        case .row(let title, let items, _):
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).padding(.horizontal, GT.Metric.page).padding(.top, 8)
                ForEach(items, id: \.videoId) { VideoRow(item: $0, style: .compact, swipeToSave: false).padding(.horizontal, GT.Metric.page) }
            }
            .listRowInsets(EdgeInsets()).listRowBackground(GT.background)
        }
    }

    private func correctionRow(_ c: SearchCorrection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if c.autoCorrected {
                Text("Ergebnisse für „\(c.correctedQuery)“").font(.subheadline.weight(.semibold))
                if let o = c.originalQuery {
                    Button("Stattdessen suchen nach „\(o)“") { Task { await run(o, params: c.originalQueryParams) } }.font(.subheadline)
                }
            } else {
                Button("Meintest du: „\(c.correctedQuery)“") { query = c.correctedQuery; Task { await run(c.correctedQuery) } }.font(.subheadline)
            }
        }.listRowBackground(GT.background)
    }

    private func run(_ text: String, params: String? = nil) async {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        generation += 1; let gen = generation
        Task { await library.addSearch(q); recent = await library.recentSearches(limit: 30) }
        activeQuery = q; loading = true; error = nil; results = []; musicItems = []; continuation = nil; correction = nil
        defer { if gen == generation { loading = false } }
        // Musik parallel; ein Fehler dort darf die Videosuche nicht stören.
        Task { let items = (try? await music.quickSearch(q)) ?? []; if gen == generation { musicItems = items; searched = true } }
        do {
            let page = InnerTubeParser.parseSearch(try await app.env.innerTube.search(query: q, params: params))
            guard gen == generation else { return }
            results = page.results; continuation = page.continuation; correction = page.correction; searched = true
        } catch { guard gen == generation else { return }; self.error = GTError.text(error); searched = true }
    }

    /// Lädt weiter, solange Seiten ohne neue Treffer kommen (Werbung/Shorts-Reihen), damit die Liste nicht abbricht.
    private func more() async {
        guard continuation != nil, !loading else { return }
        let gen = generation
        loading = true; defer { if gen == generation { loading = false } }
        var added = 0, tries = 0
        while added == 0, tries < 4, let c = continuation, gen == generation {
            tries += 1
            do {
                let page = InnerTubeParser.parseSearch(try await app.env.innerTube.search(query: nil, continuation: c))
                guard gen == generation else { return }
                let known = Set(results.map(\.key))
                let fresh = page.results.filter { !known.contains($0.key) }
                results += fresh; added = fresh.count; continuation = page.continuation == c ? nil : page.continuation
            } catch { guard gen == generation else { return }; self.error = GTError.text(error); return }
        }
    }

    private func open(_ p: PlaylistItem) async {
        if p.isMix, let id = p.firstVideoId { app.play(VideoItem(videoId: id, title: p.title, channelName: p.ownerName, thumbnailUrl: p.thumbnailUrl ?? InnerTubeParser.fallbackThumbnail(id))); return }
        guard let browseId = p.browseId, !openingPlaylist else { return }
        openingPlaylist = true; defer { openingPlaylist = false }
        do {
            let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: browseId), defaultShelfTitle: p.title)
            let items = page.shelves.flatMap(\.items)
            if items.isEmpty { error = "Die Playlist ist leer oder nicht abrufbar." } else { app.playQueue(items) }
        } catch { self.error = GTError.text(error) }
    }
}
