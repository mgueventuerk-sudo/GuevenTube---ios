import SwiftUI
import GuevenCore

/// Start im Kindermodus „Nur Freigegebenes“ (statt der YouTube-Startseite).
struct KidsHomeView: View {
    @ObservedObject private var gate = KidsGate.shared

    var body: some View {
        NavigationStack {
            List {
                let list = gate.restriction ?? KidsAllowlist()
                if list.channels.isEmpty && list.playlists.isEmpty {
                    Text("Noch nichts freigegeben. Freigaben: Konto → Einstellungen → Kindermodus.").foregroundStyle(GT.secondaryText)
                }
                if !list.channels.isEmpty {
                    Section("Kanäle") {
                        ForEach(list.channels, id: \.channelId) { c in
                            NavigationLink(c.name) { ChannelView(channel: ChannelRef(channelId: c.channelId, name: c.name)) }
                        }
                    }
                }
                if !list.playlists.isEmpty {
                    Section("Playlists") {
                        ForEach(list.playlists, id: \.id) { p in NavigationLink(p.title) { KidsPlaylistView(playlist: p) } }
                    }
                }
            }
            .gtList()
            .navigationTitle("Start")
            .modeToolbar(picker: false)
        }
    }
}

private struct KidsPlaylistView: View {
    @EnvironmentObject var app: AppModel
    let playlist: KidsAllowlist.Playlist

    var body: some View {
        List {
            Button { app.playQueue(playlist.videos) } label: { Label("Alle abspielen", systemImage: "play.fill") }
            ForEach(playlist.videos, id: \.videoId) { VideoRow(item: $0) }
        }
        .gtList()
        .navigationTitle(playlist.title)
    }
}

/// Eltern wählen aus lokalen Abos, Konto-Abos und eigenen Video-Playlists, was im Kindermodus erlaubt ist.
struct KidsAllowlistView: View {
    @StateObject private var model = SettingsModel()
    @State private var channels: [KidsAllowlist.Channel] = []
    @State private var playlists: [KidsAllowlist.Playlist] = []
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
        List {
            Section {
                if allChannels.isEmpty { Text("Auf einer Kanalseite „Abonnieren“ tippen, dann hier freigeben.").foregroundStyle(.secondary) }
                ForEach(allChannels, id: \.channelId) { c in
                    row(c.name, list.allowsChannel(c.channelId)) { model.change { $0.kidsAllowlist.toggle(c) } }
                }
            } header: { Text("Kanäle") }
            Section {
                ForEach(allPlaylists, id: \.id) { p in
                    row(p.title, list.playlists.contains { $0.id == p.id }) { model.change { $0.kidsAllowlist.toggle(p) } }
                }
            } header: { Text("Playlists") } footer: {
                Text("Freigegeben wird der jetzige Inhalt. Nach Änderungen an der Playlist neu freigeben.")
            }
        }
        .navigationTitle("Freigaben")
        .task { await load() }
        // Die PIN-Sperre der Einstellungen gilt nach dem Hintergrund wieder.
        .onChange(of: scenePhase) { _, phase in if phase == .background { dismiss() } }
    }

    private func row(_ title: String, _ on: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if on { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.contentShape(Rectangle())
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func load() async {
        await model.load()
        let env = AppEnvironment.shared
        channels = await env.library.subscriptions().map { .init(channelId: $0.channelId, name: $0.name) }
        for p in await env.library.playlists() where !p.isMusic && p.name != LocalLibrary.musicHistory && p.itemCount > 0 {
            let videos = await env.library.items(in: p.id).prefix(200).map {
                VideoItem(videoId: $0.videoId, title: $0.title, channelName: $0.channelName, thumbnailUrl: $0.thumbnailUrl, durationSeconds: $0.durationSeconds)
            }
            playlists.append(.init(id: "local-\(p.id)", title: p.name, videos: Array(videos)))
        }
        if await env.innerTube.hasAccount(), let json = try? await env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions) {
            channels += InnerTubeParser.parseSubscriptionChannels(json).map { .init(channelId: $0.channelId, name: $0.name) }
        }
    }
}
