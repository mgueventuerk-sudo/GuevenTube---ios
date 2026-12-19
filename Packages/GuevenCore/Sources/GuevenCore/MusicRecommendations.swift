import Foundation

/// Persönliche Startseite aus dem eigenen Geschmack: je Lieblingssong ein Abschnitt mit dessen Radio-Titeln.
public enum MusicRecommendations {
    /// [radios] gehört index-gleich zu [seeds]. Bereits gemochte Titel ([excluding]) und Titel aus früheren Abschnitten entfallen;
    /// leere Abschnitte werden nicht ausgegeben.
    public static func sections(seeds: [MusicSong], radios: [[MusicSong]], excluding: Set<String>, perSection: Int = 20) -> [MusicSection] {
        var seen = excluding.union(seeds.map(\.videoId))
        var out: [MusicSection] = []
        for (seed, radio) in zip(seeds, radios) {
            let fresh = radio.filter { seen.insert($0.videoId).inserted }.prefix(perSection)
            if fresh.isEmpty { continue }
            out.append(MusicSection(title: "Weil du „\(seed.title)“ magst", items: fresh.map(MusicItem.song)))
        }
        return out
    }
}
