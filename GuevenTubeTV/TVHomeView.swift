import SwiftUI
import GuevenCore

struct TVHomeView: View {
    @EnvironmentObject var app: AppModel
    @State private var shelves: [Shelf] = []
    @State private var loading = false
    @State private var error: String?
    @State private var signedIn = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !signedIn { Text("Tipp: Unter „Konto“ per Gerätecode anmelden – ohne Anmeldung ist die Wiedergabe auf Apple TV weniger zuverlässig.").font(.callout).foregroundStyle(.secondary).tvPage() }
                    if let error { Text(error).font(.callout).foregroundStyle(.secondary).tvPage() }
                    ForEach(Array(shelves.enumerated()), id: \.offset) { _, shelf in
                        TVShelfRow(title: shelf.title, items: shelf.items)
                    }
                }
            }
            .overlay { if loading && shelves.isEmpty { ProgressView() } }
            .task {
                signedIn = !(await app.env.accounts.allAccounts()).isEmpty
                guard shelves.isEmpty else { return }
                if let cached = await Task.detached(operation: { FeedDiskCache.load() }).value, shelves.isEmpty { shelves = cached }
                await load()
            }
        }
    }

    private func load() async {
        loading = true; defer { loading = false }
        do {
            let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: "default"), defaultShelfTitle: "Empfohlen")
            shelves = page.shelves
            let toSave = page
            Task.detached { FeedDiskCache.save(toSave) }
            error = page.shelves.isEmpty ? "Keine Videos erhalten." : nil
        } catch { self.error = GTError.text(error) }
    }
}
