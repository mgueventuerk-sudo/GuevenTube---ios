import SwiftUI
import GuevenCore

struct StartView: View {
    @EnvironmentObject var app: AppModel
    @State private var shelves: [Shelf] = []
    @State private var loading = false
    @State private var error: String?
    @State private var continuation: String?
    @State private var loadingMore = false
    @State private var moreFailed = false
    /// Jedes `load()` zählt hoch: ein noch laufendes `more()` einer älteren Liste verwirft sein Ergebnis.
    @State private var generation = 0
    @State private var watched: [String: Float] = [:]
    @State private var hideWatched = true
    @State private var subsFirst: Bool?
    /// Zeitbudget in Minuten; `nil` = alle Längen.
    @State private var maxMinutes: Int?
    @ObservedObject private var hidden = HiddenStore.shared

    /// Gefiltert wird erst bei der Anzeige: Schalter und Rücknahmen wirken ohne neues Laden.
    private var visible: [Shelf] {
        HomeFilter.apply(shelves, watched: hideWatched ? watched : [:], hidden: hidden.content, maxMinutes: maxMinutes)
    }

    var body: some View {
        NavigationStack {
            List {
                let shown = visible
                let lastIndex = shown.count - 1
                SleepReturnRow()
                if let error { Text(error).font(.subheadline).foregroundStyle(GT.secondaryText).listRowBackground(GT.background) }
                if let maxMinutes {
                    Button("Nur bis \(maxMinutes) Min. – alle zeigen") { self.maxMinutes = nil }.listRowBackground(GT.background)
                    if shown.isEmpty, !shelves.isEmpty { Text("Keine passenden Videos.").foregroundStyle(GT.secondaryText).listRowBackground(GT.background) }
                }
                ForEach(Array(shown.enumerated()), id: \.element.stableId) { idx, shelf in
                    Section(shelf.title) {
                        ForEach(shelf.items, id: \.videoId) { v in
                            VideoRow(item: v, style: .card, canHide: true)
                                .onAppear { if idx >= lastIndex, v.videoId == shelf.items.last?.videoId, !moreFailed { Task { await more() } } }
                        }
                    }
                }
                if loadingMore { HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(GT.background) }
                if moreFailed {
                    Button("Weitere Videos konnten nicht geladen werden – erneut versuchen") { Task { await more() } }
                        .listRowBackground(GT.background)
                }
                // Rückfall, falls mehrere Seiten nacheinander nur Dubletten brachten (dann gibt es keine neue letzte Zeile).
                if continuation != nil, !loading, !loadingMore, !moreFailed, !shelves.isEmpty {
                    Button("Mehr laden") { Task { await more() } }.listRowBackground(GT.background)
                }
            }
            .gtList()
            .overlay { if loading && shelves.isEmpty { ProgressView() } }
            .navigationTitle("Start")
            .modeToolbar()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Zeitbudget", selection: $maxMinutes) {
                            Text("Alle Längen").tag(Int?.none)
                            ForEach([5, 15, 30], id: \.self) { Text("Bis \($0) Min.").tag(Int?.some($0)) }
                        }
                    } label: { Image(systemName: maxMinutes == nil ? "clock" : "clock.fill") }
                    .accessibilityLabel("Zeitbudget")
                }
            }
            .onAppear { Task { watched = await app.env.library.progressMap() } }
            .onChange(of: app.showPlayer) { _, shown in if !shown { Task { watched = await app.env.library.progressMap() } } }
            .task {
                for await s in await app.env.settings.updates() {
                    hideWatched = s.hideWatched
                    if let old = subsFirst, old != s.homeSubscriptionsFirst { Task { await load() } }
                    subsFirst = s.homeSubscriptionsFirst
                }
            }
            .refreshable { await load() }
            .onReceive(NotificationCenter.default.publisher(for: AccountModel.activeAccountChanged)) { _ in
                shelves = []; continuation = nil
                Task { await load() }
            }
            .task {
                guard shelves.isEmpty else { return }
                // Zuletzt gesehene Startseite sofort zeigen (Lesen abseits des Hauptthreads), dann aktualisieren.
                if let cached = await Task.detached(operation: { FeedDiskCache.load() }).value, shelves.isEmpty { shelves = cached }
                await load()
            }
        }
    }

    /// YouTube liefert die Startseite in Abschnitten: beim Erreichen des Endes die Fortsetzung laden, ohne Dubletten.
    /// Seiten, die nach dem Entfernen der Dubletten nichts Neues bringen, werden gleich übersprungen (höchstens 4 je Aufruf).
    private func more() async {
        guard continuation != nil, !loadingMore, !loading else { return }
        let gen = generation
        loadingMore = true; moreFailed = false; defer { if gen == generation { loadingMore = false } }
        var tries = 0
        while tries < 4, let c = continuation {
            tries += 1
            do {
                let json = try await app.env.innerTube.browse(browseId: nil, continuation: c)
                let page = await offMain { InnerTubeParser.parseFeed(json, defaultShelfTitle: "Mehr") }
                guard gen == generation else { return }
                var seen = Set(shelves.flatMap { $0.items.map(\.videoId) })
                let fresh = page.shelves.compactMap { s -> Shelf? in
                    let items = s.items.filter { seen.insert($0.videoId).inserted }
                    guard !items.isEmpty else { return nil }
                    var kept = s; kept.items = items
                    return kept
                }
                shelves += fresh
                continuation = (page.continuation == c || fresh.isEmpty && page.continuation == nil) ? nil : page.continuation
                if !fresh.isEmpty { return }
            } catch { if gen == generation { moreFailed = true }; return }
        }
    }

    private func load() async {
        generation += 1; loadingMore = false; moreFailed = false
        let gen = generation
        loading = true; defer { if gen == generation { loading = false } }
        async let subscriptions = subscriptionVideos()
        do {
            let json = try await app.env.innerTube.browse(browseId: "default")
            var page = await offMain { InnerTubeParser.parseFeed(json, defaultShelfTitle: "Empfohlen") }
            page.shelves = HomeFilter.subscriptionsFirst(await subscriptions, before: page.shelves)
            guard gen == generation else { return }
            shelves = page.shelves; continuation = page.continuation
            let toSave = page
            Task.detached { FeedDiskCache.save(toSave) }
            error = page.shelves.isEmpty ? "Keine Videos erhalten." : nil
        } catch {
            guard gen == generation else { return }
            self.error = GTError.text(error)
        }
    }

    /// Abo-Feed des Kontos für „Abos zuerst“; ohne Konto oder bei Fehlern leer (die Startseite bleibt wie sie ist).
    private func subscriptionVideos() async -> [VideoItem] {
        guard await app.env.settings.current().homeSubscriptionsFirst, await app.env.innerTube.hasAccount(),
              let json = try? await app.env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions) else { return [] }
        return InnerTubeParser.parseFeed(json, defaultShelfTitle: HomeFilter.subscriptionsTitle).shelves.flatMap(\.items)
    }
}

private extension Shelf {
    /// Stabile Zeilenidentität (Titel + erstes Video): Videos sind über alle Abschnitte dedupliziert, die Kennung ist damit eindeutig.
    var stableId: String { title + "|" + (items.first?.videoId ?? "") }
}
