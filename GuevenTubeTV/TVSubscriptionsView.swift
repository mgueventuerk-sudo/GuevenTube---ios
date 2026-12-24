import SwiftUI
import GuevenCore

/// Reiter „Abos“ wie bei YouTube auf dem Fernseher: links die Liste der abonnierten Kanäle, rechts die Videos.
/// Fokus auf „Alle Abos“ zeigt den Abo-Feed des Kontos (`FEsubscriptions`), Fokus auf einen Kanal dessen Videos; Drücken öffnet die Kanalseite.
/// Ohne Konto stehen hier nur die lokalen Abos dieses Geräts.
struct TVSubscriptionsView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.tvSelectTab) private var selectTab
    @Environment(\.tvAccountId) private var accountId
    @Environment(\.scenePhase) private var scenePhase
    @State private var wasInBackground = false
    @State private var accountChannels: [Row] = []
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

    @ObservedObject private var gate = TVKidsGate.shared

    private var visible: [VideoItem] {
        var seen = Set<String>()
        var items = selected.map { channelVideos[$0] ?? [] } ?? feed
        if let allow = gate.restriction { items = selected.map { allow.videos(items, fromChannel: $0) } ?? allow.filter(items) }
        return items.filter { seen.insert($0.videoId).inserted }
    }

    private var shownChannels: [Row] { gate.restriction.map { allow in channels.filter { allow.allowsChannel($0.channelId) } } ?? channels }

    var body: some View {
        NavigationStack {
            HStack(alignment: .top, spacing: 0) {
                sidebar.frame(width: 440).focusSection()
                    // Von rechts zurück: auf dem gewählten Kanal landen, sonst wechselt die Liste.
                    .defaultFocus($focused, selected ?? Self.allId, priority: .userInitiated)
                content.frame(maxWidth: .infinity, alignment: .topLeading).focusSection()
            }
            // Seitenleiste + drei Spalten sind breiter als die Safe-Area; die eigenen 60-pt-Ränder bleiben.
            .ignoresSafeArea(.container, edges: .horizontal)
            .overlay { if loading && channels.isEmpty && feed.isEmpty { ProgressView() } }
            .task(id: accountId) {
                guard let accountId else { return }
                if let loadedFor, loadedFor != accountId { channels = []; accountChannels = []; feed = []; channelVideos = [:]; selected = nil; note = nil; channelNote = nil }
                loadedFor = accountId
                // Vor dem Laden anmelden, damit keine Änderung verloren geht (Abo auf der Kanalseite).
                let updates = await library.updates()
                await load()
                for await _ in updates { await mergeChannels() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { wasInBackground = true }
                else if phase == .active, wasInBackground {
                    wasInBackground = false
                    guard loadedFor != nil else { return }
                    Task {
                        channelVideos = [:]
                        await load()
                        if let id = selected { await show(id) }
                    }
                }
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
                ForEach(shownChannels, id: \.channelId) { c in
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
                        } else {
                            Button {
                                Task {
                                    if let id = selected { channelVideos[id] = nil; await show(id) } else { await load() }
                                }
                            } label: { Label("Erneut laden", systemImage: "arrow.clockwise").padding(.horizontal, 8) }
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

    /// Konto- und lokale Abos ohne Doppelte; auch nach Änderungen an den lokalen Abos.
    private func mergeChannels() async {
        let local = await library.subscriptions().map { Row(channelId: $0.channelId, name: $0.name, avatarUrl: $0.avatarUrl, isNew: false) }
        var seen = Set<String>()
        channels = (accountChannels + local).filter { seen.insert($0.channelId).inserted }
        if let id = selected, !seen.contains(id) { selected = nil }
    }

    private func load() async {
        loading = true; defer { loading = false }
        let owner = loadedFor
        await mergeChannels()
        guard await app.env.innerTube.hasAccount() else {
            accountChannels = []
            await mergeChannels()
            note = "Nicht angemeldet. Unter Konto anmelden, um deine Abos und ihre neuen Videos zu sehen."; return
        }
        do {
            let json = try await app.env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions)
            guard !Task.isCancelled, owner == loadedFor else { return }
            accountChannels = InnerTubeParser.parseSubscriptionChannels(json).map { Row(channelId: $0.channelId, name: $0.name, avatarUrl: $0.avatarUrl, isNew: $0.hasNewContent) }
            await mergeChannels()
            feed = InnerTubeParser.parseFeed(json, defaultShelfTitle: "Neue Videos").shelves.flatMap(\.items)
            if channels.isEmpty { note = "Keine Abos im Konto gefunden." }
            else if feed.isEmpty { note = "Neue Videos konnten nicht geladen werden (Kanäle links sind abrufbar)." }
            else { note = nil }
        } catch { if !Task.isCancelled, owner == loadedFor { note = GTError.text(error) } }
    }
}
