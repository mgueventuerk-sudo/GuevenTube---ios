import Foundation
import Network
import GuevenCore

/// Führt die Download-Automatik aus: beim App-Start und im Hintergrundabruf (`NewVideosService`).
@MainActor
enum DownloadAutomationService {
    private static var loading = false

    private static var settings: DownloadAutomation { DownloadAutomation.load(AppEnvironment.shared.values) }

    /// Gesehene Downloads löschen (im Kindermodus nie: dort schaut nicht, wer geladen hat).
    static func cleanUp() async {
        let env = AppEnvironment.shared
        let s = settings
        guard s.deleteWatched, !(await env.settings.current().kidsMode) else { return }
        let doomed = DownloadAutomation.watchedToDelete(await env.downloadStore.all(), progress: await env.library.recentProgress(limit: .max),
                                                        budgetBytes: Int64(s.budgetGB) * 1_000_000_000)
        for r in doomed { await env.downloads.delete(r) }
    }

    /// Neue Videos der ausgewählten Kanäle laden – nur im WLAN, nie im Kindermodus.
    static func loadNewVideos() async {
        let env = AppEnvironment.shared
        let s = settings
        guard s.autoDownload, !s.channels.isEmpty, !loading else { return }
        loading = true; defer { loading = false }
        // Ohne WLAN gar nicht erst abrufen: Die Videos gelten dann beim nächsten Lauf noch als neu.
        guard !(await env.settings.current().kidsMode), await onWifi() else { return }
        var have = Set(await env.downloadStore.all().filter { $0.kind == .video }.map(\.videoId))
        var items: [DownloadRequestItem] = []
        for (id, name) in s.channels.sorted(by: { $0.key < $1.key }) {
            if Task.isCancelled || items.count >= DownloadAutomation.maxPerRun { break }
            guard let json = try? await env.innerTube.browse(browseId: id) else { continue }
            let feed = InnerTubeParser.parseFeed(json, defaultShelfTitle: name).shelves.flatMap(\.items)
            for v in DownloadAutomation.newVideos(channelId: id, feed: feed, store: env.values) where have.insert(v.videoId).inserted {
                items.append(DownloadRequestItem(videoId: v.videoId, title: v.title, channelName: v.channelName ?? name, thumbnailUrl: v.thumbnailUrl, channelId: v.channelId ?? id))
            }
        }
        if !items.isEmpty { await env.downloads.enqueue(Array(items.prefix(DownloadAutomation.maxPerRun)), quality: .hd, wifiOnly: true) }
    }

    private nonisolated static func onWifi() async -> Bool {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        return await withCheckedContinuation { c in
            monitor.pathUpdateHandler = { [weak monitor] path in
                monitor?.pathUpdateHandler = nil // nur die erste Meldung
                c.resume(returning: path.status == .satisfied && !path.isExpensive && !path.isConstrained)
            }
            monitor.start(queue: DispatchQueue(label: "gt.autodownload.path"))
        }
    }
}
