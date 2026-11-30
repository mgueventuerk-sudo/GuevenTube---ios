import SwiftUI
import GuevenCore

struct StartView: View {
    @EnvironmentObject var app: AppModel
    @State private var shelves: [Shelf] = []
    @State private var loading = false
    @State private var error: String?
    @State private var continuation: String?
    @State private var loadingMore = false

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).font(.subheadline).foregroundStyle(GT.secondaryText).listRowBackground(GT.background) }
                ForEach(Array(shelves.enumerated()), id: \.offset) { idx, shelf in
                    Section(shelf.title) {
                        ForEach(shelf.items, id: \.videoId) { v in
                            VideoRow(item: v, style: .card)
                                .onAppear { if idx >= shelves.count - 1, v.videoId == shelf.items.last?.videoId { Task { await more() } } }
                        }
                    }
                }
                if loadingMore { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(GT.background) }
            }
            .gtList()
            .overlay { if loading && shelves.isEmpty { ProgressView() } }
            .navigationTitle("Start")
            .modeToolbar()
            .refreshable { await load() }
            .task {
                guard shelves.isEmpty else { return }
                // Zuletzt gesehene Startseite sofort zeigen (Lesen abseits des Hauptthreads), dann aktualisieren.
                if let cached = await Task.detached(operation: { FeedDiskCache.load() }).value, shelves.isEmpty { shelves = cached }
                await load()
            }
        }
    }

    /// YouTube liefert die Startseite in Abschnitten: beim Erreichen des Endes die Fortsetzung laden, ohne Dubletten.
    private func more() async {
        guard let c = continuation, !loadingMore, !loading else { return }
        loadingMore = true; defer { loadingMore = false }
        do {
            let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: nil, continuation: c), defaultShelfTitle: "Mehr")
            var seen = Set(shelves.flatMap { $0.items.map(\.videoId) })
            let fresh = page.shelves.compactMap { s -> Shelf? in
                let items = s.items.filter { seen.insert($0.videoId).inserted }
                guard !items.isEmpty else { return nil }
                var kept = s; kept.items = items
                return kept
            }
            shelves += fresh
            continuation = (page.continuation == c || fresh.isEmpty && page.continuation == nil) ? nil : page.continuation
        } catch { continuation = nil }
    }

    private func load() async {
        loading = true; defer { loading = false }
        do {
            let json = try await app.env.innerTube.browse(browseId: "default")
            let page = InnerTubeParser.parseFeed(json, defaultShelfTitle: "Empfohlen")
            if !page.shelves.isEmpty {
                shelves = page.shelves; continuation = page.continuation
                let toSave = page
                Task.detached { FeedDiskCache.save(toSave) }
                error = nil
            } else {
                error = shelves.isEmpty ? "Keine Videos erhalten." : "Aktuelle Videos nicht erhalten – gespeicherter Stand wird gezeigt."
            }
        } catch {
            self.error = GTError.text(error)
        }
    }
}
