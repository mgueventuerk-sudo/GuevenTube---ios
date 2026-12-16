import SwiftUI
import GuevenCore

struct TVChannelView: View {
    @EnvironmentObject var app: AppModel
    let channel: ChannelRef
    @State private var shelves: [Shelf] = []
    @State private var loading = false
    @State private var error: String?
    @State private var subscribed = false
    private let library = AppEnvironment.shared.library

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text(channel.name).font(.title.bold())
                    Spacer()
                    Button { Task { await toggle() } } label: {
                        Label(subscribed ? "Abonniert" : "Abonnieren", systemImage: subscribed ? "checkmark" : "bell").padding(8)
                    }
                    Button("Schließen") { app.channelRoute = nil }
                }
                .padding(.horizontal, 80).padding(.top, 40)
                if let error { Text(error).foregroundStyle(.secondary).tvPage() }
                ForEach(Array(shelves.enumerated()), id: \.offset) { _, s in TVShelfRow(title: s.title, items: s.items) }
            }
        }
        // fullScreenCover ist auf tvOS durchsichtig: ohne eigenen Hintergrund scheint die Seite darunter (Abos, Leiste) durch.
        .background(TVBackdrop())
        .overlay { if loading && shelves.isEmpty { ProgressView() } }
        .onExitCommand { app.channelRoute = nil }
        .task {
            subscribed = await library.isSubscribed(channel.channelId)
            loading = true; defer { loading = false }
            do {
                let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: channel.channelId), defaultShelfTitle: "Videos")
                shelves = page.shelves
            } catch { self.error = GTError.text(error) }
        }
    }

    private func toggle() async {
        if subscribed { await library.unsubscribe(channel.channelId) }
        else { await library.subscribe(channelId: channel.channelId, name: channel.name, avatarUrl: channel.avatarUrl) }
        subscribed = await library.isSubscribed(channel.channelId)
    }
}
