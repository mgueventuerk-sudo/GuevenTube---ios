import Foundation

/// Eine Stream-Auflösung für die Diagnose-Seite. Enthält bewusst keine Video-ID, Titel, Adressen, Tokens oder Kontonamen.
public struct ResolveLogEntry: Sendable, Equatable, Identifiable {
    public var id: Int
    public var date: Date
    public var durationMs: Int64
    public var success: Bool
    /// Weg, der funktioniert hat; `nil` bei Fehlschlag.
    public var route: String?
    /// Art des verwendeten PO-Tokens (nie der Wert).
    public var poToken: String
    /// Je Abspielweg eine bereinigte Zeile.
    public var lines: [String]
}

/// Die letzten Auflösungen, nur im Arbeitsspeicher (nach App-Neustart leer).
public final class ResolveDiagnostics: @unchecked Sendable {
    public static let capacity = 30

    private let lock = NSLock()
    private var items: [ResolveLogEntry] = []
    private var nextId = 0

    public init() {}

    /// Neueste zuerst.
    public var entries: [ResolveLogEntry] { lock.withLock { Array(items.reversed()) } }

    func record(date: Date, durationMs: Int64, success: Bool, route: String?, tokens: PoTokens?, attempts: [ClientAttempt]) {
        let lines = attempts.map { ClientAttempt(label: $0.label, outcome: $0.outcome, detail: Self.sanitize($0.detail)).displayLine() }
        let poToken: String
        if let tokens { poToken = (tokens.hasPlayerToken ? "Video und Stream" : "nur Stream") + (tokens.generated ? " (erzeugt)" : " (eingetragen)") }
        else { poToken = "keiner" }
        lock.withLock {
            nextId += 1
            items.append(ResolveLogEntry(id: nextId, date: date, durationMs: durationMs, success: success, route: route, poToken: poToken, lines: lines))
            if items.count > Self.capacity { items.removeFirst(items.count - Self.capacity) }
        }
    }

    /// Positivliste: nur eigene, feste Texte und der Statuscode bleiben. Freitext vom Server oder aus dem Player-Skript
    /// (kann Titel, Kanalnamen oder Adressen enthalten) wird nie übernommen.
    public static func sanitize(_ detail: String) -> String {
        if let dash = detail.range(of: " – ") {
            let status = String(detail[..<dash.lowerBound])
            if isStatusCode(status) {
                let reason: String
                switch FailureKind.of(status: status, message: detail) {
                case .botCheck: reason = "Bot-Prüfung"
                case .sabrOnly: reason = "nur SABR"
                case .content: reason = "Sperre durch den Inhalt"
                case .technical: reason = "technisch"
                }
                return "\(status) (\(reason))"
            }
        }
        // Erfolgs- und Drosselzeilen: die Klammer dahinter ist Freitext des Entschlüsslers.
        if let mark = detail.range(of: "n-Parameter NICHT entschlüsselt") { return sanitizeSummary(String(detail[..<mark.upperBound])) }
        if detail.first?.isNumber == true && detail.contains(" Formate") { return sanitizeSummary(detail) }
        let fixed = ["keine Stream-URLs (nur SABR)", "keine Formate in der Antwort", "signatureCipher ohne url oder s",
                     "Signatur nicht entschlüsselt", "signatureTimestamp nicht ermittelbar", "Zeitüberschreitung", "Netzwerkfehler",
                     "Abgebrochen", "Fehler"]
        if let known = fixed.first(where: { detail.hasPrefix($0) }) { return known }
        let parts = detail.split(separator: " ")
        if parts.count == 2, parts[0] == "HTTP", Int(parts[1]) != nil { return detail }
        return isStatusCode(detail) ? detail : "anderer Fehler"
    }

    /// Status des PO-Token-Erzeugers: hinter „Fehler:“ kann beliebiger Text aus dem WebView stehen.
    public static func sanitizeTokenStatus(_ status: String) -> String {
        String(status.prefix { $0 != ":" })
    }

    private static func sanitizeSummary(_ s: String) -> String {
        let known: Set<String> = ["HLS", "ohne Player-Skript", "Entschlüssler EJS", "Signatur entschlüsselt",
                                  "n-Parameter entschlüsselt", "n-Parameter NICHT entschlüsselt"]
        return s.components(separatedBy: ", ").filter { part in
            if known.contains(part) { return true }
            let words = part.split(separator: " ")
            return words.count == 2 && Int(words[0]) != nil && words[1] == "Formate"
        }.joined(separator: ", ")
    }

    private static func isStatusCode(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 40 && s.allSatisfy { $0 == "_" || ("A"..."Z").contains($0) }
    }
}
