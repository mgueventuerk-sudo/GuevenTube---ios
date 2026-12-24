import Foundation

/// Kindermodus „Nur Freigegebenes“: freigegebene Kanäle und Playlists. Gemeinsame Prüfung für iOS und tvOS
/// (`AppSettings.kidsRestriction` / `kidsAllows`). Im Zweifel gesperrt: ohne Kanal-ID zählt nur die Video-ID.
public struct KidsAllowlist: Codable, Equatable, Sendable {
    public struct Channel: Codable, Equatable, Hashable, Sendable {
        public var channelId: String
        public var name: String
        public init(channelId: String, name: String) { self.channelId = channelId; self.name = name }
    }
    /// Stand der Playlist bei der Freigabe: später hinzugefügte Videos sind NICHT freigegeben.
    public struct Playlist: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var videos: [VideoItem]
        public init(id: String, title: String, videos: [VideoItem]) { self.id = id; self.title = title; self.videos = videos }
    }

    public var channels: [Channel] = []
    public var playlists: [Playlist] = []
    public init() {}

    public func allowsChannel(_ channelId: String?) -> Bool { channels.contains { $0.channelId == channelId } }

    public func allows(_ video: VideoItem) -> Bool {
        allowsChannel(video.channelId) || playlists.contains { $0.videos.contains { $0.videoId == video.videoId } }
    }

    public func filter(_ videos: [VideoItem]) -> [VideoItem] { videos.filter(allows) }

    /// Videos der Kanalseite eines freigegebenen Kanals: Kacheln ohne Kanal-ID bekommen sie ergänzt (sonst wären sie gesperrt),
    /// erkennbar fremde Videos entfallen. Nicht freigegebener Kanal → leer.
    public func videos(_ items: [VideoItem], fromChannel channelId: String) -> [VideoItem] {
        guard let channel = channels.first(where: { $0.channelId == channelId }) else { return [] }
        return items.compactMap { v in
            if let id = v.channelId { return id == channelId ? v : allows(v) ? v : nil }
            if let name = v.channelName, name != channel.name { return allows(v) ? v : nil }
            var own = v
            own.channelId = channelId
            own.channelName = channel.name
            return own
        }
    }

    public mutating func toggle(_ channel: Channel) {
        if allowsChannel(channel.channelId) { channels.removeAll { $0.channelId == channel.channelId } } else { channels.append(channel) }
    }

    public mutating func toggle(_ playlist: Playlist) {
        if playlists.contains(where: { $0.id == playlist.id }) { playlists.removeAll { $0.id == playlist.id } } else { playlists.append(playlist) }
    }
}

extension AppSettings {
    /// `nil` = keine Einschränkung.
    public var kidsRestriction: KidsAllowlist? { kidsMode && kidsAllowedOnly ? kidsAllowlist : nil }
    public func kidsAllows(_ video: VideoItem) -> Bool { kidsRestriction?.allows(video) ?? true }
}
