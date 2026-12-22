import SwiftUI
import GuevenCore

struct TVHomeView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.tvSelectTab) private var selectTab
    @Environment(\.tvAccountId) private var accountId
    @State private var loadedFor: String?
    @State private var shelves: [Shelf] = []
    @State private var loading = false
    @State private var error: String?
    @State private var signedIn = true
    @State private var continuation: String?
    @State private var loadingMore = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if !signedIn {
                        Button { selectTab(4) } label: {
                            Label("Anmelden: ohne Konto ist die Wiedergabe auf Apple TV weniger zuverlässig", systemImage: "person.crop.circle.badge.plus").font(.callout).padding(.horizontal, 8)
                        }
                        .buttonStyle(TVRowStyle()).tvPage()
                    }
                    if let error {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(error).font(.callout).foregroundStyle(.secondary)
                            Button { Task { await load() } } label: { Label("Erneut laden", systemImage: "arrow.clockwise").padding(.horizontal, 8) }
                                .buttonStyle(TVRowStyle())
                        }.tvPage()
                    }
                    ForEach(Array(shelves.enumerated()), id: \.offset) { idx, shelf in
                        TVShelfRow(title: shelf.title, items: shelf.items)
                            .onAppear { if idx >= shelves.count - 2 { Task { await more() } } }
                        // Nach dem ersten Abschnitt: der Fokus startet so beim ersten Video, „Aktualisieren“ liegt eine Zeile darunter.
                        if idx == 0 {
                            Button { Task { await load() } } label: { Label("Aktualisieren", systemImage: "arrow.clockwise").padding(.horizontal, 8) }
                                .buttonStyle(TVRowStyle()).tvPage()
                        }
                    }
                    if loadingMore { ProgressView().frame(maxWidth: .infinity).padding() }
                }
            }
            .overlay { if loading && shelves.isEmpty { ProgressView() } }
            .task(id: accountId) {
                guard let accountId else { return }
                signedIn = !(await app.env.accounts.allAccounts()).isEmpty
                if loadedFor == accountId, !shelves.isEmpty { return }
                // Nach einem Kontowechsel gehört der Zwischenspeicher noch zum alten Konto.
                let reload = loadedFor != nil
                loadedFor = accountId
                if reload { shelves = []; continuation = nil; error = nil }
                else if let cached = await Task.detached(operation: { FeedDiskCache.load() }).value, shelves.isEmpty { shelves = cached }
                await load()
            }
        }
    }

    /// Lädt die nächste Seite der Startseite nach (YouTube liefert sie in Abschnitten), ohne Dubletten.
    private func more() async {
        guard let c = continuation, !loadingMore, !loading else { return }
        loadingMore = true; defer { loadingMore = false }
        do {
            let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: nil, continuation: c), defaultShelfTitle: "Mehr")
            guard c == continuation else { return } // inzwischen neu geladen (Kontowechsel, Aktualisieren)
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
            let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: "default"), defaultShelfTitle: "Empfohlen")
            guard !Task.isCancelled else { return }
            shelves = page.shelves; continuation = page.continuation
            let toSave = page
            Task.detached { FeedDiskCache.save(toSave) }
            error = page.shelves.isEmpty ? "Keine Videos erhalten." : nil
        } catch { if !Task.isCancelled { self.error = GTError.text(error) } }
    }
}
