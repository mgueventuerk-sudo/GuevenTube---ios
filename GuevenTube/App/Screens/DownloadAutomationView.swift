import SwiftUI
import GuevenCore

/// Einstellungen der Download-Automatik (Speicherbudget und neue Videos laden).
struct DownloadAutomationView: View {
    @State private var settings = DownloadAutomation.load(AppEnvironment.shared.values)
    @State private var channels: [(id: String, name: String)] = []
    @State private var loading = true
    @ObservedObject private var gate = KidsGate.shared

    var body: some View {
        List {
            if gate.active {
                Text("Im Kindermodus ist die Download-Automatik ausgesetzt.").foregroundStyle(.secondary)
            }
            Section {
                Toggle("Gesehene Downloads löschen", isOn: $settings.deleteWatched)
                if settings.deleteWatched {
                    Picker("Erst ab", selection: $settings.budgetGB) {
                        Text("Sofort").tag(0)
                        ForEach([2, 5, 10, 20, 50], id: \.self) { Text("\($0) GB").tag($0) }
                    }
                }
            } footer: {
                Text("Gelöscht werden nur Videos, die du nach dem Laden in der App zu Ende gesehen hast. Ton-Downloads bleiben.")
            }
            Section {
                Toggle("Neue Videos automatisch laden", isOn: $settings.autoDownload)
            } footer: {
                Text("Nur im WLAN, höchstens \(DownloadAutomation.maxPerRun) Videos je Lauf in 720p. Wann die App im Hintergrund läuft, entscheidet iOS; spätestens beim nächsten Start wird nachgeholt.")
            }
            if settings.autoDownload {
                Section("Kanäle (höchstens \(DownloadAutomation.maxChannels))") {
                    if loading { ProgressView() }
                    else if channels.isEmpty { Text("Keine Abos gefunden.").foregroundStyle(.secondary) }
                    ForEach(channels, id: \.id) { c in
                        Toggle(c.name, isOn: Binding(
                            get: { settings.channels[c.id] != nil },
                            set: { settings.channels[c.id] = $0 ? c.name : nil }))
                        .disabled(settings.channels[c.id] == nil && settings.channels.count >= DownloadAutomation.maxChannels)
                    }
                }
            }
        }
        .navigationTitle("Download-Automatik")
        .onChange(of: settings) { old, new in apply(old, new) }
        .task { await loadChannels() }
    }

    private func apply(_ old: DownloadAutomation, _ new: DownloadAutomation) {
        new.save(AppEnvironment.shared.values)
        if new.autoDownload { NewVideosService.schedule() }
        Task {
            if new.deleteWatched { await DownloadAutomationService.cleanUp() }
            // Neu gewählte Kanäle: Stand merken, damit erst künftige Videos geladen werden.
            if new.autoDownload, new.channels != old.channels || !old.autoDownload { await DownloadAutomationService.loadNewVideos() }
        }
    }

    private func loadChannels() async {
        let env = AppEnvironment.shared
        var names = settings.channels
        for c in await env.library.subscriptions() { names[c.channelId] = c.name }
        if await env.innerTube.hasAccount(), let json = try? await env.innerTube.browse(browseId: InnerTubeService.browseSubscriptions) {
            for c in InnerTubeParser.parseSubscriptionChannels(json) { names[c.channelId] = c.name }
        }
        channels = names.map { (id: $0.key, name: $0.value) }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        loading = false
    }
}
