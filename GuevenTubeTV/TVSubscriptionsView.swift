import SwiftUI
import GuevenCore

/// Reiter „Abos“ wie bei YouTube: oben die runden Kanal-Avatare (rot markiert bei Neuem), darunter die neuesten Videos der Abos.
/// Quelle ist `FEsubscriptions` des Kontos; ohne Konto stehen hier nur die lokalen Abos dieses Geräts.
struct TVSubscriptionsView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.tvSelectTab) private var selectTab
    @State private var channels: [Row] = []
    @State private var shelves: [Shelf] = []
    @State private var note: String?
    @State private var loading = false
    private let library = AppEnvironment.shared.library

    private struct Row: Hashable { let channelId: String; let name: String; let avatarUrl: String?; let isNew: Bool }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 24) {
                    if let note {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(note).font(.callout).foregroundStyle(.secondary)
                            Button { selectTab(4) } label: { Label("Zum Konto", systemImage: "person.crop.circle").padding(.horizontal, 8) }
                                .buttonStyle(TVRowStyle())
                        }.tvPage()
                    }
                    if !channels.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: 36) {
                                ForEach(channels, id: \.channelId) { c in
                                    Button { app.channelRoute = ChannelRef(channelId: c.channelId, name: c.name, avatarUrl: c.avatarUrl) } label: { avatar(c) }
                                        .buttonStyle(TVRowStyle())
                                        .accessibilityLabel(c.name)
                                }
                            }.padding(.horizontal, 80).padding(.vertical, 20)
                        }
                    }
                    ForEach(Array(shelves.enumerated()), id: \.offset) { _, shelf in
                        TVShelfRow(title: shelf.title, items: shelf.items)
                    }
                }
                .padding(.vertical, 30)
            }
            .overlay { if loading && channels.isEmpty && shelves.isEmpty { ProgressView() } }
            .task { await load() }
        }
    }

    private func avatar(_ c: Row) -> some View {
        VStack(spacing: 10) {
            AsyncImage(url: URL(string: c.avatarUrl ?? "")) { phase in
                if let image = phase.image { image.resizable().scaledToFill() } else { Color.white.opacity(0.12) }
            }
            .frame(width: 120, height: 120).clipShape(Circle())
            .overlay(alignment: .topTrailing) { if c.isNew { Circle().fill(GT.accent).frame(width: 22, height: 22) } }
            Text(c.name).font(.footnote.weight(.semibold)).lineLimit(1).frame(width: 150)
        }.padding(16)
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
            let account = InnerTubeParser.parseSubscriptionChannels(json).map { Row(channelId: $0.channelId, name: $0.name, avatarUrl: $0.avatarUrl, isNew: $0.hasNewContent) }
            var seen = Set<String>()
            channels = (account + local).filter { seen.insert($0.channelId).inserted }
            shelves = InnerTubeParser.parseFeed(json, defaultShelfTitle: "Neue Videos").shelves
            if channels.isEmpty { note = "Keine Abos im Konto gefunden." }
            else if shelves.isEmpty { note = "Neue Videos konnten nicht geladen werden (Kanäle oben sind abrufbar)." }
            else { note = nil }
        } catch { note = GTError.text(error) }
    }
}
