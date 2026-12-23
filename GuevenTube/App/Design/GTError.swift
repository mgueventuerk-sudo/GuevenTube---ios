import Foundation
import GuevenCore

// MARK: Fehlertexte

enum GTError {
    /// Deutsche, handlungsorientierte Meldung statt `String(describing:)` (kein englischer Fehlertext im Bildschirm).
    static func text(_ error: Error) -> String {
        if error is CancellationError { return "Abgebrochen." }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost: return "Keine Internetverbindung. " + offlineHint
            case .timedOut: return "Zeitüberschreitung. " + retryHint
            default: return "Netzwerkfehler (\(url.code.rawValue)). " + retryHint
            }
        }
        if let e = error as? PlaybackUnavailableError { return e.message }
        let ns = error as NSError
        return "Das hat nicht geklappt (\(ns.domain) \(ns.code)). " + retryHint
    }

    // Auf Apple TV gibt es kein Ziehen zum Neuladen.
    #if os(tvOS)
    private static let offlineHint = "Prüfe die Netzwerkverbindung und versuche es erneut."
    private static let retryHint = "Bitte erneut versuchen."
    #else
    private static let offlineHint = "Prüfe WLAN oder Mobilfunk und ziehe zum Neuladen nach unten."
    private static let retryHint = "Ziehe zum Neuladen nach unten."
    #endif
}
