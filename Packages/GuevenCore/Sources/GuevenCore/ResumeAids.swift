import Foundation

/// Nach längerer Pause ein Stück zurückspringen, damit der Satzanfang nicht fehlt.
public enum SmartResume {
    public static func rewindMs(pausedMs: Int64) -> Int64 {
        pausedMs < 30_000 ? 0 : pausedMs < 3_600_000 ? 3_000 : 10_000
    }
}

/// Stelle der letzten Bedienung vor dem Ablauf des Schlaf-Timers („Eingeschlafen? Zurück zu …“).
public struct SleepMarker: Codable, Equatable, Sendable {
    public var videoId: String
    public var title: String
    public var channelName: String?
    public var thumbnailUrl: String
    public var positionMs: Int64
    public var audioOnly: Bool
    public var music: Bool
    public var atMs: Int64

    public init(videoId: String, title: String, channelName: String?, thumbnailUrl: String, positionMs: Int64,
                audioOnly: Bool, music: Bool, atMs: Int64) {
        self.videoId = videoId; self.title = title; self.channelName = channelName; self.thumbnailUrl = thumbnailUrl
        self.positionMs = positionMs; self.audioOnly = audioOnly; self.music = music; self.atMs = atMs
    }

    public static let storeKey = "sleep.marker"
    public static let maxAgeMs: Int64 = 24 * 60 * 60 * 1000

    public static func load(_ store: StringValueStore, nowMs: Int64) -> SleepMarker? {
        guard let text = store.string(storeKey), let marker = try? JSONDecoder().decode(SleepMarker.self, from: Data(text.utf8)),
              nowMs - marker.atMs < maxAgeMs else { return nil }
        return marker
    }

    public func save(_ store: StringValueStore) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        store.setString(String(decoding: data, as: UTF8.self), for: Self.storeKey)
    }

    public static func clear(_ store: StringValueStore) { store.setString("", for: storeKey) }
}
