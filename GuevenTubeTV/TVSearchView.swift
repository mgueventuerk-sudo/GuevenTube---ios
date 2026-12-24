import SwiftUI
import GuevenCore

struct TVSearchView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    enum Scope: String, CaseIterable, Identifiable { case all = "Alle", videos = "Videos", music = "Musik"; var id: String { rawValue } }
    @State private var scope: Scope = UserDefaults.standard.string(forKey: TVWorld.key) == "music" ? .music : .all
    @AppStorage(TVWorld.key) private var world = "video"
    @State private var query = ""
    @State private var videos: [VideoItem] = []
    @State private var songs: [MusicSong] = []
    @State private var recent: [String] = []
    @State private var loading = false
    @State private var searched = false
    @State private var error: String?
    @State private var generation = 0
    @State private var debounce: Task<Void, Never>?
    /// „Zuletzt gesucht“ sucht sofort: die dadurch geänderte Eingabe nicht nach der Tipp-Pause ein zweites Mal suchen.
    @State private var alreadySearching: String?
    private let library = AppEnvironment.shared.library
    @ObservedObject private var gate = TVKidsGate.shared
    /// Kindermodus „Nur Freigegebenes“: keine Musiktreffer, Videos nur aus Freigaben.
    private var shownSongs: [MusicSong] { gate.restriction == nil ? songs : [] }
    private var shownVideos: [VideoItem] { gate.restriction?.filter(videos) ?? videos }
    private let columns = [GridItem(.adaptive(minimum: 420), spacing: 40)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    if let error { Text(error).font(.callout).foregroundStyle(.secondary) }
                    if !searched, query.isEmpty, !recent.isEmpty {
                        Text("Zuletzt gesucht").tvSection()
                        ForEach(recent, id: \.self) { r in
                            Button { alreadySearching = r; query = r; debounce?.cancel(); Task { await run(r, record: true) } } label: { Label(r, systemImage: "clock.arrow.circlepath").frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                                .buttonStyle(TVRowStyle())
                        }
                    }
                    if scope != .videos, !shownSongs.isEmpty {
                        let shown = scope == .all ? Array(shownSongs.prefix(8)) : shownSongs
                        Text("Musik").tvSection().accessibilityIdentifier("suche.musik")
                        ForEach(Array(shown.enumerated()), id: \.offset) { i, s in
                            TVSongRow(song: s) { music.play(shown, index: i) }
                        }
                    }
                    if scope != .music, !shownVideos.isEmpty {
                        Text("Videos").tvSection().accessibilityIdentifier("suche.videos")
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 40) {
                            ForEach(shownVideos, id: \.videoId) { TVVideoCard(item: $0) }
                        }
                    }
                    if searched, !loading, error == nil,
                       (scope == .videos ? shownVideos.isEmpty : scope == .music ? shownSongs.isEmpty : shownVideos.isEmpty && shownSongs.isEmpty) {
                        Text("Keine Ergebnisse.").foregroundStyle(.secondary)
                    }
                }
                .tvPage().padding(.vertical, 30)
            }
            .overlay { if loading && videos.isEmpty && songs.isEmpty { ProgressView() } }
            .searchable(text: $query, prompt: "Videos und Musik suchen")
            .searchScopes($scope) { ForEach(Scope.allCases) { Text($0.rawValue).tag($0) } }
            .onSubmit(of: .search) { debounce?.cancel(); Task { await run(query, record: true) } }
            .onChange(of: query) { _, new in
                debounce?.cancel()
                if new == alreadySearching { alreadySearching = nil; return }
                alreadySearching = nil
                if new.isEmpty { generation += 1; videos = []; songs = []; error = nil; searched = false; loading = false; return }
                // Die tvOS-Tastatur löst oft kein „Suchen“ aus: nach kurzer Tipp-Pause von selbst suchen.
                debounce = Task {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard !Task.isCancelled, query == new else { return }
                    await run(new, record: false)
                }
            }
            .onChange(of: world) { _, w in scope = w == "music" ? .music : .all }
            .task {
                recent = await library.recentSearches()
                // Startargument `-screenshotQuery …` (nur CI-Tests/Bildschirmfotos): Suche automatisch auslösen.
                if query.isEmpty, let q = UserDefaults.standard.string(forKey: "screenshotQuery"), !q.isEmpty { query = q }
            }
        }
    }

    private func run(_ text: String, record: Bool) async {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        generation += 1; let gen = generation
        loading = true; error = nil; videos = []; songs = []
        defer { if gen == generation { loading = false } }
        if record { Task { await library.addSearch(q) } }
        Task {
            let items = (try? await music.quickSearch(q)) ?? []
            let found = items.compactMap { item -> MusicSong? in if case .song(let s) = item { return s }; return nil }
            if gen == generation { songs = found; searched = true }
        }
        do {
            let page = InnerTubeParser.parseSearch(try await app.env.innerTube.search(query: q, params: nil))
            guard gen == generation else { return }
            var found: [VideoItem] = []
            for r in page.results {
                switch r {
                case .video(let v): found.append(v)
                case .row(_, let items, _): found += items
                default: break
                }
            }
            videos = found; searched = true
        } catch { guard gen == generation, !Task.isCancelled else { return }; self.error = GTError.text(error); searched = true }
    }
}
