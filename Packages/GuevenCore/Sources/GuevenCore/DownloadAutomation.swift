import Foundation

/// Automatik für Downloads: gesehene löschen und neue Videos ausgewählter Kanäle laden. Alles standardmäßig aus.
public struct DownloadAutomation: Codable, Equatable, Sendable {
    static let key = "download.automation"
    /// Je Lauf höchstens so viele neue Videos (kurze Hintergrundzeit, Schutz vor Sperren).
    public static let maxPerRun = 3
    public static let maxChannels = 10

    public var deleteWatched = false
    /// Gesehene erst löschen, wenn die Downloads mehr belegen; `0` = sofort.
    public var budgetGB = 0
    public var autoDownload = false
    /// Ausgewählte Kanäle: ID → Name.
    public var channels: [String: String] = [:]

    public init() {}

    public static func load(_ store: StringValueStore) -> DownloadAutomation {
        store.string(key).flatMap { try? JSONDecoder().decode(DownloadAutomation.self, from: Data($0.utf8)) } ?? DownloadAutomation()
    }

    public func save(_ store: StringValueStore) {
        if let data = try? JSONEncoder().encode(self) { store.setString(String(decoding: data, as: UTF8.self), for: Self.key) }
    }

    /// Welche Downloads dürfen weg? Nur fertige Videos, die NACH dem Laden zu Ende gesehen wurden (wer ein schon
    /// gesehenes Video lädt, will es behalten). Älteste zuerst, bei [budgetBytes] > 0 nur bis zum Budget.
    public static func watchedToDelete(_ records: [DownloadRecord], progress: [WatchProgressEntry], budgetBytes: Int64) -> [DownloadRecord] {
        var watchedAt: [String: Int64] = [:]
        for e in progress where e.durationMs > 0 && e.positionMs >= e.durationMs * LocalLibrary.finishedPercent / 100 {
            watchedAt[e.videoId] = max(e.updatedAt, watchedAt[e.videoId] ?? 0)
        }
        let done = records.filter { $0.status == .done }
        var used = done.reduce(Int64(0)) { $0 + ($1.fileSizeBytes ?? 0) }
        var result: [DownloadRecord] = []
        for r in done.sorted(by: { $0.createdAt < $1.createdAt }) where r.kind == .video {
            guard let seen = watchedAt[r.videoId], seen >= r.createdAt else { continue }
            if budgetBytes > 0, used <= budgetBytes { break }
            result.append(r)
            used -= r.fileSizeBytes ?? 0
        }
        return result
    }

    /// Neue Videos eines Kanals (ohne Shorts und Livestreams). Der erste Lauf merkt sich nur den Stand.
    public static func newVideos(channelId: String, feed: [VideoItem], store: StringValueStore) -> [VideoItem] {
        let own = feed.filter { !$0.isLive && ($0.channelId == nil || $0.channelId == channelId) }
        return NewVideoTracker(store: PrefixedStore(base: store, prefix: "autodl.\(channelId).")).process(own)
    }

    /// Eigener Stand je Kanal, getrennt von den Benachrichtigungen.
    private struct PrefixedStore: StringValueStore {
        let base: StringValueStore
        let prefix: String
        func string(_ key: String) -> String? { base.string(prefix + key) }
        func setString(_ value: String, for key: String) { base.setString(value, for: prefix + key) }
    }
}
