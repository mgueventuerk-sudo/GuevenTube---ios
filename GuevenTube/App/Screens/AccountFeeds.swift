import SwiftUI
import GuevenCore

/// Verlauf des angemeldeten Kontos (`FEhistory`), mit Nachladen.
struct HistoryView: View {
    @EnvironmentObject var app: AppModel
    @State private var videos: [VideoItem] = []
    @State private var continuation: String?
    @State private var loading = false
    @State private var error: String?
    /// Jedes `first()` zählt hoch: ein noch laufendes `more()` der alten Liste verwirft sein Ergebnis.
    @State private var generation = 0

    var body: some View {
        List {
            if let error { Text(error).font(.subheadline).foregroundStyle(GT.secondaryText) }
            ForEach(videos, id: \.videoId) { v in
                VideoRow(item: v)
                    .onAppear { if v.videoId == videos.last?.videoId { Task { await more() } } }
            }
            // Rückfall, falls mehrere Seiten nacheinander nur Dubletten brachten (dann gibt es keine neue letzte Zeile).
            if continuation != nil, !loading, !videos.isEmpty { Button("Mehr laden") { Task { await more() } } }
        }
        .gtList()
        .overlay { if loading && videos.isEmpty { ProgressView() } }
        .navigationTitle("Verlauf")
        .refreshable { await first() }
        .task { if videos.isEmpty { await first() } }
    }

    private func first() async {
        generation += 1; let gen = generation
        loading = true; defer { if gen == generation { loading = false } }
        do {
            let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: InnerTubeService.browseHistory), defaultShelfTitle: "Verlauf")
            guard gen == generation else { return }
            videos = dedupe(page.shelves.flatMap(\.items)); continuation = page.continuation
            error = videos.isEmpty ? "Kein Verlauf gefunden (Anmeldung nötig?)." : nil
        } catch { if gen == generation { self.error = GTError.text(error) } }
    }

    /// Seiten, die nach dem Entfernen der Dubletten nichts Neues bringen, werden gleich übersprungen (höchstens 4 je Aufruf).
    private func more() async {
        guard continuation != nil, !loading else { return }
        let gen = generation
        loading = true; defer { if gen == generation { loading = false } }
        var tries = 0
        while tries < 4, let c = continuation {
            tries += 1
            do {
                let page = InnerTubeParser.parseFeed(try await app.env.innerTube.browse(browseId: nil, continuation: c), defaultShelfTitle: "Verlauf")
                guard gen == generation else { return }
                let before = videos.count
                videos = dedupe(videos + page.shelves.flatMap(\.items)); continuation = page.continuation == c ? nil : page.continuation
                if videos.count > before { return }
            } catch { if gen == generation { continuation = nil }; return }   // Weiterladen scheitert still: bisherige Liste bleibt.
        }
    }

    private func dedupe(_ items: [VideoItem]) -> [VideoItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.videoId).inserted }
    }
}

/// Abonnierte Kanäle (`FEsubscriptions`) und lokale Abos; Antippen öffnet die Kanalseite.
struct SubscriptionsView: View {
    @EnvironmentObject var app: AppModel
    @State private var channels: [SubscribedChannel] = []
    @State private var localChannels: [LocalSubscription] = []
    @ObservedObject private var groups = ChannelGroupsStore.shared
    /// Gewählte Gruppe; `nil` = alle.
    @State private var group: String?
    /// Kanal, für den gerade eine neue Gruppe benannt wird.
    @State private var newGroupChannel: String?
    @State private var newGroupName = ""
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        List {
            if !groups.content.groups.isEmpty {
                Picker("Gruppe", selection: $group) {
                    Text("Alle").tag(String?.none)
                    ForEach(groups.content.groups, id: \.name) { Text($0.name).tag(String?.some($0.name)) }
                }
                if let group { Button("Gruppe „\(group)“ löschen", role: .destructive) { groups.change { $0.delete(group) }; self.group = nil } }
            }
            if !localChannels.filter({ inGroup($0.channelId) }).isEmpty {
                Section("Auf diesem Gerät") {
                    ForEach(localChannels.filter { inGroup($0.channelId) }, id: \.channelId) { c in
                        Button { app.channelRoute = ChannelRef(channelId: c.channelId, name: c.name, avatarUrl: c.avatarUrl) } label: { Text(c.name) }.buttonStyle(.plain)
                            .contextMenu { groupMenu(c.channelId) }
                            .swipeActions { Button("Entfernen", role: .destructive) { Task { await AppEnvironment.shared.library.unsubscribe(c.channelId); await loadLocal() } } }
                    }
                }
            }
            if let error { Text(error).font(.subheadline).foregroundStyle(GT.secondaryText) }
            ForEach(channels.filter { inGroup($0.channelId) }, id: \.channelId) { c in
                Button { app.channelRoute = ChannelRef(channelId: c.channelId, name: c.name, avatarUrl: c.avatarUrl) } label: { HStack(spacing: 12) {
                    AsyncImage(url: c.avatarUrl.flatMap(URL.init(string:))) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                        .frame(width: 40, height: 40).clipShape(Circle())
                    Text(c.name)
                    Spacer()
                    if c.hasNewContent { Circle().fill(.blue).frame(width: 8, height: 8).accessibilityLabel("Neue Inhalte") }
                } }.buttonStyle(.plain)
                    .contextMenu { groupMenu(c.channelId) }
            }
        }
        .alert("Neue Gruppe", isPresented: Binding(get: { newGroupChannel != nil }, set: { if !$0 { newGroupChannel = nil } })) {
            TextField("Name", text: $newGroupName)
            Button("Anlegen") {
                if let id = newGroupChannel {
                    let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !groups.content.contains(id, in: name) { groups.change { $0.toggle(id, in: name) } }
                }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .gtList()
        .overlay {
            if loading && channels.isEmpty { ProgressView() }
            else if channels.isEmpty && localChannels.isEmpty && error == nil {
                ContentUnavailableView("Keine Abos", systemImage: "person.2",
                                       description: Text("Mit Google-Konto anmelden (Konto) oder auf einer Kanalseite „Abonnieren“ tippen."))
            }
        }
        .navigationTitle("Abos")
        .refreshable { await load() }
        .task { await loadLocal(); if channels.isEmpty { await load() } }
    }

    private func inGroup(_ channelId: String) -> Bool {
        // Gelöschte oder leer gewordene Gruppe: wieder alle zeigen.
        guard let group, groups.content.groups.contains(where: { $0.name == group }) else { return true }
        return groups.content.contains(channelId, in: group)
    }

    @ViewBuilder private func groupMenu(_ channelId: String) -> some View {
        ForEach(groups.content.groups, id: \.name) { g in
            Button { groups.change { $0.toggle(channelId, in: g.name) } } label: {
                Label(g.name, systemImage: groups.content.contains(channelId, in: g.name) ? "checkmark" : "folder")
            }
        }
        Button("Neue Gruppe …", systemImage: "folder.badge.plus") { newGroupName = ""; newGroupChannel = channelId }
    }

    private func loadLocal() async { localChannels = await AppEnvironment.shared.library.subscriptions() }

    private func load() async {
        loading = true; defer { loading = false }
        guard await app.env.innerTube.hasAccount() else { error = nil; return }
        do {
            channels = InnerTubeParser.parseSubscriptionChannels(try await app.env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions))
            error = channels.isEmpty && localChannels.isEmpty ? "Keine Abos gefunden." : nil
        } catch { self.error = GTError.text(error) }
    }
}
