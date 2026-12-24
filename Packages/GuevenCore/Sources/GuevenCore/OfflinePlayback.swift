import Foundation

extension PlaybackSourcePlanner {
    /// Plan für eine fertig heruntergeladene Datei: keine Auflösung, keine Notwege.
    public static func offlinePlan(file: URL, audio: Bool, label: String) -> PlaybackPlan {
        PlaybackPlan(source: audio ? .audioOnly(url: file.absoluteString) : .progressive(url: file.absoluteString, height: nil),
                     qualityLabel: "Offline · \(label)", userAgent: "", throttled: false, isLive: false)
    }
}
