import Foundation

/// Teilbare Web-Links zu einem Video oder Musiktitel (öffnen sich auch in dieser App, siehe `DeepLink`).
public enum ShareURL {
    public static func video(_ videoId: String) -> URL? { make("www.youtube.com", videoId) }
    public static func music(_ videoId: String) -> URL? { make("music.youtube.com", videoId) }

    private static func make(_ host: String, _ videoId: String) -> URL? {
        guard DeepLink.validId(videoId) != nil else { return nil }
        return URL(string: "https://\(host)/watch?v=\(videoId)")
    }
}
