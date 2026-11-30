import Foundation
import GuevenCore

// MARK: Fehlertexte

enum GTError {
    /// Deutsche, handlungsorientierte Meldung statt `String(describing:)` (kein englischer Fehlertext im Bildschirm).
    static func text(_ error: Error) -> String {
        if error is CancellationError { return "Abgebrochen." }
        if let url = error as? URLError {
            switch url.code {
            case .notConnectedToInternet, .networkConnectionLost: return "Keine Internetverbindung. Prüfe WLAN oder Mobilfunk und ziehe zum Neuladen nach unten."
            case .timedOut: return "Zeitüberschreitung. Ziehe zum Neuladen nach unten."
            default: return "Netzwerkfehler (\(url.code.rawValue)). Ziehe zum Neuladen nach unten."
            }
        }
        if let e = error as? PlaybackUnavailableError { return e.message }
        let ns = error as NSError
        return "Das hat nicht geklappt (\(ns.domain) \(ns.code)). Ziehe zum Neuladen nach unten."
    }
}
