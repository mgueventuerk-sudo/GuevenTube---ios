import Foundation

/// Sehzeit je Tag und Kanal, nur auf dem Gerät. Tagesschlüssel wie `KidsTimeGuard.dayKey`.
public struct WatchStats: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        public var seconds: Int64 = 0
        public var channels: [String: Int64] = [:]
    }
    public struct ChannelTime: Equatable, Sendable {
        public var name: String
        public var seconds: Int64
    }
    static let keptDays = 35

    public private(set) var days: [Int: Day] = [:]
    public init() {}

    public mutating func add(seconds: Int64, channel: String?, day: Int) {
        var d = days[day] ?? Day()
        d.seconds += seconds
        if let channel, !channel.isEmpty { d.channels[channel, default: 0] += seconds }
        days[day] = d
        while days.count > Self.keptDays, let oldest = days.keys.min() { days[oldest] = nil }
    }

    /// Meistgesehene Kanäle in den Tagen [keys].
    public func topChannels(days keys: [Int], limit: Int = 5) -> [ChannelTime] {
        var sum: [String: Int64] = [:]
        for key in keys { for (name, s) in days[key]?.channels ?? [:] { sum[name, default: 0] += s } }
        return Array(sum.map { ChannelTime(name: $0.key, seconds: $0.value) }
            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name < $1.name }.prefix(limit))
    }
}
