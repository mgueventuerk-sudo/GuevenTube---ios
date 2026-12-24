import Foundation

/// Lokal ausgeblendete Videos und Kanäle der Startseite („Nicht interessiert“, „Kanal ausblenden“).
public struct HiddenContent: Codable, Equatable, Sendable {
    public struct Video: Codable, Equatable, Sendable {
        public var videoId: String
        public var title: String
    }
    public struct Channel: Codable, Equatable, Hashable, Sendable {
        public var channelId: String?
        public var name: String
    }

    public private(set) var videos: [Video] = []
    public private(set) var channels: [Channel] = []
    public init() {}

    public mutating func hide(_ video: VideoItem) {
        guard !videos.contains(where: { $0.videoId == video.videoId }) else { return }
        videos.insert(Video(videoId: video.videoId, title: video.title), at: 0)
    }

    /// Ohne Kanalnamen (z. B. Shorts) passiert nichts.
    public mutating func hideChannel(of video: VideoItem) {
        guard let name = video.channelName, !name.isEmpty, !hidesChannel(of: video) else { return }
        channels.insert(Channel(channelId: video.channelId, name: name), at: 0)
    }

    public mutating func unhide(videoId: String) { videos.removeAll { $0.videoId == videoId } }
    public mutating func unhide(_ channel: Channel) { channels.removeAll { $0 == channel } }

    /// Ergänzt fehlende Einträge (Import).
    public mutating func merge(_ other: HiddenContent) {
        videos += other.videos.filter { v in !videos.contains { $0.videoId == v.videoId } }
        channels += other.channels.filter { !channels.contains($0) }
    }

    public func hides(_ video: VideoItem) -> Bool { videos.contains { $0.videoId == video.videoId } || hidesChannel(of: video) }

    /// Nach Kanal-ID; der Name zählt nur, wenn einer Seite die ID fehlt.
    private func hidesChannel(of video: VideoItem) -> Bool {
        channels.contains { c in
            if let a = c.channelId, let b = video.channelId { return a == b }
            return c.name == video.channelName
        }
    }
}

/// Filter und Reihenfolge der Startseite.
public enum HomeFilter {
    /// Ab diesem angesehenen Anteil gilt ein Video als gesehen.
    public static let watchedFraction: Float = 0.9
    public static let subscriptionsTitle = "Neu von deinen Abos"

    /// [watched]: angesehener Anteil je Video (leer = nichts ausblenden). [maxMinutes]: Zeitbudget; Videos ohne Dauer fallen dann weg.
    /// Bliebe nur wegen „Gesehenes ausblenden“ nichts übrig, wird Gesehenes doch gezeigt. Leere Reihen entfallen.
    public static func apply(_ shelves: [Shelf], watched: [String: Float] = [:], hidden: HiddenContent = HiddenContent(),
                             maxMinutes: Int? = nil) -> [Shelf] {
        let base = filter(shelves) { v in
            if hidden.hides(v) { return false }
            guard let maxMinutes else { return true }
            guard !v.isLive, let seconds = v.durationSeconds else { return false }
            return seconds <= Int64(maxMinutes) * 60
        }
        let unwatched = filter(base) { (watched[$0.videoId] ?? 0) < watchedFraction }
        return unwatched.isEmpty ? base : unwatched
    }

    /// Stellt die neuesten Abo-Videos als eigene Reihe voran; dieselben Videos entfallen in den übrigen Reihen.
    public static func subscriptionsFirst(_ videos: [VideoItem], before shelves: [Shelf], limit: Int = 10) -> [Shelf] {
        var seen = Set<String>()
        let top = Array(videos.filter { seen.insert($0.videoId).inserted }.prefix(limit))
        guard !top.isEmpty else { return shelves }
        let shown = Set(top.map(\.videoId))
        return [Shelf(title: subscriptionsTitle, items: top)] + filter(shelves) { !shown.contains($0.videoId) }
    }

    private static func filter(_ shelves: [Shelf], _ keep: (VideoItem) -> Bool) -> [Shelf] {
        shelves.compactMap { shelf in
            var s = shelf
            s.items = shelf.items.filter(keep)
            return s.items.isEmpty ? nil : s
        }
    }
}
