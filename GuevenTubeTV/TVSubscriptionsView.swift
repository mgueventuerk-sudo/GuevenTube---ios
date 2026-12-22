import SwiftUI
import GuevenCore

/// Reiter „Abos“ wie bei YouTube auf dem Fernseher: links die Liste der abonnierten Kanäle, rechts die Videos.
/// Fokus auf „Alle Abos“ zeigt den Abo-Feed des Kontos (`FEsubscriptions`), Fokus auf einen Kanal dessen Videos; Drücken öffnet die Kanalseite.
/// Ohne Konto stehen hier nur die lokalen Abos dieses Geräts.
struct TVSubscriptionsView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.tvSelectTab) private var selectTab
    @Environment(\.tvAccountId) private var accountId
    @State private var loadedFor: String?
    @State private var channels: [Row] = []
    @State private var feed: [VideoItem] = []
    @State private var channelVideos: [String: [VideoItem]] = [:]
    @State private var selected: String?
    @State private var note: String?
    @State private var channelNote: String?
    @State private var loading = false
    @FocusState private var focused: String?
    private let library = AppEnvironment.shared.library
    private static let allId = "__all__"

    private struct Row: Hashable { let channelId: String; let name: String; let avatarUrl: String?; let isNew: Bool }

    private var visible: [VideoItem] {
        var seen = Set<String>()
        return (selected.map { channelVideos[$0] ?? [] } ?? feed).filter { seen.insert($0.videoId).inserted }
    }

    var body: some View {
        NavigationStack {
            HStack(alignment: .top, spacing: 0) {
                sidebar.frame(width: 440).focusSection()
                content.frame(maxWidth: .infinity, alignment: .topLeading).focusSection()
            }
            .overlay { if loading && channels.isEmpty && feed.isEmpty { ProgressView() } }
            .task(id: accountId) {
                guard let accountId else { return }
                if let loadedFor, loadedFor != accountId { channels = []; feed = []; channelVideos = [:]; selected = nil; note = nil; channelNote = nil }
                loadedFor = accountId
                await load()
            }
            // Wie bei YouTube folgt die Videoliste dem Fokus; die kurze Pause verhindert Anfragen beim Durchblättern.
            .task(id: focused) {
                guard let id = focused else { return }
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                await show(id)
            }
        }
    }

    private var sidebar: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Button { selected = nil } label: {
                    HStack(spacing: 16) {
                        Image(systemName: "play.square.stack").font(.title3).frame(width: 64, height: 64)
                        Text("Alle Abos").font(.callout.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                    }.padding(.horizontal, 14).padding(.vertical, 8)
                }
                .buttonStyle(TVRowStyle()).focused($focused, equals: Self.allId)
                ForEach(channels, id: \.channelId) { c in
                    Button { app.channelRoute = ChannelRef(channelId: c.channelId, name: c.name, avatarUrl: c.avatarUrl) } label: { row(c) }
                        .buttonStyle(TVRowStyle()).focused($focused, equals: c.channelId)
                        .accessibilityLabel(c.name)
                }
            }
            .padding(.leading, 60).padding(.trailing, 20).padding(.vertical, 30)
        }
    }

    private func row(_ c: Row) -> some View {
        HStack(spacing: 16) {
            AsyncImage(url: URL(string: c.avatarUrl ?? "")) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.white.opacity(0.12) }
            }
            .frame(width: 64, height: 64).clipShape(Circle())
            Text(c.name).font(.callout.weight(.semibold)).lineLimit(1)
            Spacer(minLength: 0)
            if c.isNew { Circle().fill(GT.accent).frame(width: 16, height: 16) }
        }.padding(.horizontal, 14).padding(.vertical, 8)
    }

    @ViewBuilder private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Text(selected.flatMap { id in channels.first { $0.channelId == id }?.name } ?? "Neue Videos").tvSection()
                if let text = selected == nil ? note : channelNote {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(text).font(.callout).foregroundStyle(.secondary)
                        if selected == nil, note?.hasPrefix("Nicht angemeldet") == true {
                            Button { selectTab(4) } label: { Label("Zum Konto", systemImage: "person.crop.circle").padding(.horizontal, 8) }
                                .buttonStyle(TVRowStyle())
                        }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(420), spacing: 40, alignment: .top), count: 3), alignment: .leading, spacing: 40) {
                    ForEach(visible, id: \.videoId) { TVVideoCard(item: $0) }
                }
            }
            .padding(.leading, 40).padding(.trailing, 60).padding(.vertical, 30)
        }
    }

    private func show(_ id: String) async {
        if id == Self.allId { selected = nil; return }
        selected = id
        channelNote = nil
        if channelVideos[id] != nil { return }
        do {
            let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: id), defaultShelfTitle: "Videos")
            let items = page.shelves.flatMap(\.items)
            channelVideos[id] = items
            if items.isEmpty { channelNote = "Keine Videos gefunden." }
        } catch is CancellationError {
        } catch { if selected == id { channelNote = GTError.text(error) } }
    }

    private func load() async {
        loading = true; defer { loading = false }
        let local = await library.subscriptions().map { Row(channelId: $0.channelId, name: $0.name, avatarUrl: $0.avatarUrl, isNew: false) }
        channels = local
        guard await app.env.innerTube.hasAccount() else {
            note = "Nicht angemeldet. Unter Konto anmelden, um deine Abos und ihre neuen Videos zu sehen."; return
        }
        do {
            let json = try await app.env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions)
            guard !Task.isCancelled else { return }
            let account = InnerTubeParser.parseSubscriptionChannels(json).map { Row(channelId: $0.channelId, name: $0.name, avatarUrl: $0.avatarUrl, isNew: $0.hasNewContent) }
            var seen = Set<String>()
            channels = (account + local).filter { seen.insert($0.channelId).inserted }
            feed = InnerTubeParser.parseFeed(json, defaultShelfTitle: "Neue Videos").shelves.flatMap(\.items)
            if channels.isEmpty { note = "Keine Abos im Konto gefunden." }
            else if feed.isEmpty { note = "Neue Videos konnten nicht geladen werden (Kanäle links sind abrufbar)." }
            else { note = nil }
        } catch { if !Task.isCancelled { note = GTError.text(error) } }
    }
}
