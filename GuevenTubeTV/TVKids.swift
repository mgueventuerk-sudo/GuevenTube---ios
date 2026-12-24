import SwiftUI
import GuevenCore

/// Kindermodus „Nur Freigegebenes“ für die Ansichten; `nil` = keine Einschränkung.
@MainActor
final class TVKidsGate: ObservableObject {
    static let shared = TVKidsGate()
    @Published private(set) var restriction: KidsAllowlist?
    private init() {
        Task {
            for await s in await AppEnvironment.shared.settings.updates() { restriction = s.kidsRestriction }
        }
    }
}

/// Start im Kindermodus „Nur Freigegebenes“ (statt der YouTube-Startseiten).
struct TVKidsHomeView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject private var gate = TVKidsGate.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                let list = gate.restriction ?? KidsAllowlist()
                if list.channels.isEmpty && list.playlists.isEmpty {
                    Text("Noch nichts freigegeben. Freigaben: Konto → Kindermodus.").foregroundStyle(.secondary).tvPage()
                }
                if !list.channels.isEmpty {
                    Text("Kanäle").tvSection().tvPage()
                    VStack(spacing: 12) {
                        ForEach(list.channels, id: \.channelId) { c in
                            Button { app.channelRoute = ChannelRef(channelId: c.channelId, name: c.name) } label: {
                                Text(c.name).frame(maxWidth: .infinity, alignment: .leading).padding(14)
                            }.buttonStyle(TVRowStyle())
                        }
                    }.tvPage()
                }
                ForEach(list.playlists, id: \.id) { p in TVShelfRow(title: p.title, items: p.videos) }
            }
            .padding(.vertical, 30)
        }
    }
}

/// Eltern wählen aus lokalen Abos, Konto-Abos und eigenen Video-Playlists, was im Kindermodus erlaubt ist.
struct TVKidsAllowlistView: View {
    @StateObject private var model = SettingsModel()
    @State private var channels: [KidsAllowlist.Channel] = []
    @State private var playlists: [KidsAllowlist.Playlist] = []
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    private var list: KidsAllowlist { model.settings.kidsAllowlist }

    /// Auch Freigegebenes, das nicht mehr abonniert oder gelöscht ist, bleibt abwählbar.
    private var allChannels: [KidsAllowlist.Channel] {
        var seen = Set<String>()
        return (list.channels + channels).filter { seen.insert($0.channelId).inserted }.sorted { $0.name < $1.name }
    }
    private var allPlaylists: [KidsAllowlist.Playlist] {
        var seen = Set<String>()
        return (list.playlists + playlists).filter { seen.insert($0.id).inserted }.sorted { $0.title < $1.title }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Freigaben").font(.title2.bold())
                Text("Kanäle").tvSection()
                if allChannels.isEmpty { Text("Auf einer Kanalseite „Abonnieren“ wählen, dann hier freigeben.").foregroundStyle(.secondary) }
                ForEach(allChannels, id: \.channelId) { c in
                    row(c.name, list.allowsChannel(c.channelId)) { model.change { $0.kidsAllowlist.toggle(c) } }
                }
                if !allPlaylists.isEmpty {
                    Text("Playlists").tvSection().padding(.top, 20)
                    ForEach(allPlaylists, id: \.id) { p in
                        row(p.title, list.playlists.contains { $0.id == p.id }) { model.change { $0.kidsAllowlist.toggle(p) } }
                    }
                    Text("Freigegeben wird der jetzige Inhalt. Nach Änderungen an der Playlist neu freigeben.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .tvPage().padding(.vertical, 30)
        }
        .task { await load() }
        // Die PIN-Freigabe endet beim Verlassen des Reiters oder der App.
        .onChange(of: isEnabled) { _, on in if !on { dismiss() } }
        .onChange(of: scenePhase) { _, phase in if phase == .background { dismiss() } }
        .tvSubpage()
    }

    private func row(_ title: String, _ on: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack {
                Text(title)
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(GT.accent) }
            }.padding(14)
        }
        .buttonStyle(TVRowStyle())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async {
        await model.load()
        let env = AppEnvironment.shared
        channels = await env.library.subscriptions().map { .init(channelId: $0.channelId, name: $0.name) }
        var local: [KidsAllowlist.Playlist] = []
        for p in await env.library.playlists() where !p.isMusic && p.name != LocalLibrary.musicHistory && p.itemCount > 0 {
            let videos = await env.library.items(in: p.id).prefix(200).map {
                VideoItem(videoId: $0.videoId, title: $0.title, channelName: $0.channelName, thumbnailUrl: $0.thumbnailUrl, durationSeconds: $0.durationSeconds)
            }
            local.append(.init(id: "local-\(p.id)", title: p.name, videos: Array(videos)))
        }
        playlists = local
        if await env.innerTube.hasAccount(), let json = try? await env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions) {
            channels += InnerTubeParser.parseSubscriptionChannels(json).map { .init(channelId: $0.channelId, name: $0.name) }
        }
    }
}
