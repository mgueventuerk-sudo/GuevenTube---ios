import Foundation

/// Lokale Abo-Gruppen zum Filtern der Abo-Liste.
public struct ChannelGroups: Codable, Equatable, Sendable {
    public struct Group: Codable, Equatable, Sendable {
        public var name: String
        public var channelIds: [String]
    }

    public private(set) var groups: [Group] = []
    public init() {}

    public func contains(_ channelId: String, in name: String) -> Bool { groups.first { $0.name == name }?.channelIds.contains(channelId) == true }

    /// Legt die Gruppe bei Bedarf an; eine leer gewordene Gruppe entfällt.
    public mutating func toggle(_ channelId: String, in name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !channelId.isEmpty else { return }
        guard let i = groups.firstIndex(where: { $0.name == name }) else { groups.append(Group(name: name, channelIds: [channelId])); return }
        if let j = groups[i].channelIds.firstIndex(of: channelId) { groups[i].channelIds.remove(at: j) } else { groups[i].channelIds.append(channelId) }
        if groups[i].channelIds.isEmpty { groups.remove(at: i) }
    }

    public mutating func delete(_ name: String) { groups.removeAll { $0.name == name } }

    /// Ergänzt fehlende Gruppen und Kanäle (Import).
    public mutating func merge(_ other: ChannelGroups) {
        for g in other.groups { for id in g.channelIds where !contains(id, in: g.name.trimmingCharacters(in: .whitespacesAndNewlines)) { toggle(id, in: g.name) } }
    }
}
