import SwiftUI
import GuevenCore

/// Sehzeit für den Wochenbericht: alle 15 s gezählt, solange etwas spielt. Nur auf diesem Gerät.
@MainActor
final class WatchStatsStore: ObservableObject {
    static let shared = WatchStatsStore()
    private static let key = "gt.stats.watch"
    @Published private(set) var stats: WatchStats
    private var loop: Task<Void, Never>?

    private init() {
        stats = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(WatchStats.self, from: $0) } ?? WatchStats()
    }

    /// Eigener Task statt `.task` einer View: zählt auch hinter dem Vollbild-Player und bei Hintergrundwiedergabe.
    func start(app: AppModel) {
        guard loop == nil else { return }
        loop = Task { [weak self, weak app] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self, let app else { return }
                guard app.player.state == .playing, let video = app.current else { continue }
                self.stats.add(seconds: 15, channel: video.channelName, day: KidsTimeGuard.dayKey(Int64(Date().timeIntervalSince1970 * 1000)))
                if let data = try? JSONEncoder().encode(self.stats) { UserDefaults.standard.set(data, forKey: Self.key) }
            }
        }
    }
}

@MainActor
final class ChannelGroupsStore: ObservableObject {
    static let shared = ChannelGroupsStore()
    private static let key = "gt.subs.groups"
    @Published private(set) var content: ChannelGroups

    private init() {
        content = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ChannelGroups.self, from: $0) } ?? ChannelGroups()
    }

    func change(_ block: (inout ChannelGroups) -> Void) {
        block(&content)
        if let data = try? JSONEncoder().encode(content) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
