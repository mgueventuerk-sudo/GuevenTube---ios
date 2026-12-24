import SwiftUI
import UIKit
import GuevenCore

/// Wiedergabe-Diagnose: welcher Weg zuletzt funktioniert hat und warum andere scheiterten. Zeigt und kopiert keine
/// persönlichen Daten (die Einträge sind schon in `ResolveDiagnostics` bereinigt).
struct DiagnosticsView: View {
    @State private var entries: [ResolveLogEntry] = []
    @State private var tokenStatus = "–"
    @State private var copied = false

    var body: some View {
        List {
            Section("Build") {
                ForEach(Self.buildFlags, id: \.name) { LabeledContent($0.name, value: $0.present ? "ja" : "nein") }
                LabeledContent("PO-Token-Erzeuger", value: tokenStatus)
            }
            Section("Letzte Auflösungen") {
                if entries.isEmpty { Text("Noch keine seit dem App-Start.").foregroundStyle(.secondary) }
                ForEach(entries) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.headline(e)).font(.subheadline.bold()).foregroundStyle(e.success ? Color.primary : Color.red)
                        Text((["PO-Token: \(e.poToken)"] + e.lines).joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Diagnose")
        .toolbar {
            Button(copied ? "Kopiert" : "Bericht kopieren") {
                UIPasteboard.general.string = report()
                copied = true
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        entries = AppEnvironment.shared.resolver.diagnostics.entries
        tokenStatus = ResolveDiagnostics.sanitizeTokenStatus(await AppEnvironment.shared.poTokens.status)
        copied = false
    }

    private static var buildFlags: [(name: String, present: Bool)] {
        [("OAuth-Client-ID", !BuildSecrets.ytTvClientId.isEmpty),
         ("OAuth-Client-Secret", !BuildSecrets.ytTvClientSecret.isEmpty),
         ("Web-API-Schlüssel", !BuildSecrets.ytWebApiKey.isEmpty)]
    }

    private static func headline(_ e: ResolveLogEntry) -> String {
        "\(e.date.formatted(date: .abbreviated, time: .standard)) · \(e.durationMs) ms · \(e.route ?? "fehlgeschlagen")"
    }

    private func report() -> String {
        let info = Bundle.main.infoDictionary
        var out = ["GuevenTube \(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))",
                   "iOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                   "PO-Token-Erzeuger: \(tokenStatus)"]
        out += Self.buildFlags.map { "\($0.name): \($0.present ? "ja" : "nein")" }
        for e in entries { out += ["", Self.headline(e), "PO-Token: \(e.poToken)"] + e.lines }
        return out.joined(separator: "\n")
    }
}
