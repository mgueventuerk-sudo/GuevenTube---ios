import Foundation

/// Eine Stelle für alle Qualitätsgrenzen: Einstellung, Datensparmodus und unsichtbares Bild.
public enum QualityPolicy {
    public static let constrainedMaxHeight = 480
    /// Ohne sichtbares Bild (minimiert oder im Hintergrund ohne Bild-in-Bild).
    public static let hiddenMaxHeight = 360
    public static let hiddenPeakBitRate = 1_000_000.0

    public struct Limits: Equatable, Sendable {
        /// `nil` = unbegrenzt.
        public var maxHeight: Int?
        /// 0 = unbegrenzt (wie `AVPlayerItem.preferredPeakBitRate`).
        public var peakBitRate: Double
    }

    /// Obergrenze beim Auflösen: Datensparmodus deckelt, außer die Einstellung ist noch strenger.
    public static func maxHeight(setting: Int?, isConstrained: Bool) -> Int? {
        isConstrained ? min(setting ?? constrainedMaxHeight, constrainedMaxHeight) : setting
    }

    /// Grenzen für das laufende Item.
    public static func limits(maxHeight: Int?, audioOnly: Bool, videoVisible: Bool) -> Limits {
        guard audioOnly || !videoVisible else { return Limits(maxHeight: maxHeight, peakBitRate: 0) }
        return Limits(maxHeight: min(maxHeight ?? hiddenMaxHeight, hiddenMaxHeight), peakBitRate: hiddenPeakBitRate)
    }

    /// Kantenlänge für `preferredMaximumResolution` (quadratisch, damit Hochformat nicht an der Höhe scheitert), aufgerundet.
    public static func maxEdge(height: Int) -> Int { (height * 16 + 8) / 9 }
}
