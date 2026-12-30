import Foundation

extension PlaybackSourcePlanner {
    /// Plan für eine fertig heruntergeladene Datei: keine Auflösung, keine Notwege.
    public static func offlinePlan(file: URL, audio: Bool, label: String) -> PlaybackPlan {
        PlaybackPlan(source: audio ? .audioOnly(url: file.absoluteString) : .progressive(url: file.absoluteString, height: nil),
                     qualityLabel: "Offline · \(label)", userAgent: "", throttled: false, isLive: false)
    }
}

/// Liegt der gewünschte Titel schon als fertiger Download vor, wird er statt des Stroms benutzt.
public enum OfflinePreference {
    /// „Nur Ton“: immer (Ton- vor Videodatei). Mit Bild: nur unterwegs, im Datensparmodus oder offline, weil die Datei
    /// kleiner auflösen kann als der Strom und keine Untertitel mitbringt.
    public static func record(videoId: String, audioOnly: Bool, metered: Bool, in records: [DownloadRecord]) -> DownloadRecord? {
        let done = records.filter { $0.videoId == videoId && $0.status == .done && $0.fileLocation != nil }
        let video = done.first { $0.kind == .video }
        if audioOnly { return done.first { $0.kind == .audio } ?? video }
        return metered ? video : nil
    }
}
