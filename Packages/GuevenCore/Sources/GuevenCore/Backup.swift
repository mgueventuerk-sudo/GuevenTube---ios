import Foundation

/// Sicherung als JSON-Datei: Einstellungen, lokale Abos, Playlists, Fortschritt, Ausgeblendetes und Abo-Gruppen.
/// Nie enthalten: Konten/Tokens, PIN, Schlüssel. Kinder- und Geräte-Sperren sowie Server-Adressen werden weder
/// exportiert noch importiert.
public struct Backup: Codable, Equatable, Sendable {
    public struct Playlist: Codable, Equatable, Sendable {
        public var name: String
        public var isMusic: Bool
        public var items: [LocalPlaylistItem]
    }
    public struct Invalid: Error, Equatable {}

    static let format = "gueventube-backup"
    static let maxBytes = 5_000_000
    static let excludedSettings: Set<String> = [
        SettingsKey.kidsMode, SettingsKey.kidsAllowedOnly, SettingsKey.kidsAllowlist, SettingsKey.kidsLimit, SettingsKey.kidsBedtime,
        SettingsKey.deviceLock, SettingsKey.newVideoNotifications, SettingsKey.clientProfilesUrl, SettingsKey.remoteConfigUrl,
    ]

    var format: String = Backup.format
    var version = 1
    public var settings: [String: String] = [:]
    public var subscriptions: [LocalSubscription] = []
    public var playlists: [Playlist] = []
    public var progress: [WatchProgressEntry] = []
    public var hidden = HiddenContent()
    public var groups = ChannelGroups()

    public static func make(settings: AppSettings, library: LocalLibrary, hidden: HiddenContent, groups: ChannelGroups) async -> Backup {
        var b = Backup()
        b.settings = SettingsStore.serialize(settings).filter { !excludedSettings.contains($0.key) }
        b.subscriptions = await library.subscriptions()
        for p in await library.playlists() {
            b.playlists.append(Playlist(name: p.name, isMusic: p.isMusic, items: await library.items(in: p.id)))
        }
        b.progress = await library.recentProgress(limit: 500)
        b.hidden = hidden
        b.groups = groups
        return b
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }

    /// Prüft Format und Größe und verwirft ungültige Einträge.
    public static func decode(_ data: Data) throws -> Backup {
        guard data.count <= maxBytes, var b = try? JSONDecoder().decode(Backup.self, from: data),
              b.format == format, b.version == 1 else { throw Invalid() }
        func isId(_ s: String) -> Bool { !s.isEmpty && s.count <= 64 && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } }
        func https(_ s: String?) -> String? { s.flatMap { $0.hasPrefix("https://") ? $0 : nil } }
        b.subscriptions = b.subscriptions.filter { isId($0.channelId) }.prefix(1000).map { var s = $0; s.avatarUrl = https(s.avatarUrl); return s }
        b.playlists = b.playlists.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 200 }.prefix(100).map { p in
            var p = p
            p.items = p.items.filter { isId($0.videoId) }.prefix(500).map { item in
                var i = item
                i.thumbnailUrl = https(i.thumbnailUrl) ?? InnerTubeParser.fallbackThumbnail(i.videoId)
                return i
            }
            return p
        }
        b.progress = b.progress.filter { isId($0.videoId) }.prefix(500).map { var e = $0; e.thumbnailUrl = https(e.thumbnailUrl); return e }
        return b
    }

    /// Übernimmt die Einstellungen; ausgeschlossene Schlüssel behalten den Wert aus [current].
    public func applying(to current: AppSettings) -> AppSettings {
        var raw = SettingsStore.serialize(current).filter { Self.excludedSettings.contains($0.key) }
        for (k, v) in settings where !Self.excludedSettings.contains(k) { raw[k] = v }
        return SettingsStore.parse(raw)
    }

    /// Ergänzt die Bibliothek; Vorhandenes wird nicht gelöscht.
    public func restore(into library: LocalLibrary) async {
        for s in subscriptions { await library.subscribe(channelId: s.channelId, name: s.name, avatarUrl: s.avatarUrl) }
        for p in playlists {
            let id: Int64
            if LocalLibrary.reservedNames.contains(p.name) { id = await library.playlistId(named: p.name) }
            else if p.isMusic { guard let music = await library.musicPlaylistId(named: p.name) else { continue }; id = music }
            else {
                if await library.playlists().contains(where: { $0.name == p.name && $0.isMusic }) { continue }
                id = await library.playlistId(named: p.name)
            }
            for i in p.items.reversed() {
                if await library.contains(videoId: i.videoId, in: id) { continue }
                await library.add(VideoItem(videoId: i.videoId, title: i.title, channelName: i.channelName,
                                            thumbnailUrl: i.thumbnailUrl, durationSeconds: i.durationSeconds), to: id)
            }
        }
        await library.mergeProgress(progress)
    }
}
