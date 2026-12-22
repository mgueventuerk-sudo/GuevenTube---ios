import SwiftUI
import GuevenCore

/// Transkript aus den Untertiteln mit Suche; Tippen auf eine Zeile springt im Video dorthin.
struct TranscriptView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var lines: [TranscriptLine] = []
    @State private var query = ""
    @State private var loading = false
    @State private var error: String?
    @State private var copied = false

    private var shown: [TranscriptLine] { query.trimmingCharacters(in: .whitespaces).count >= 2 ? Transcript.search(lines, query) : lines }

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.secondary) }
                // Zwei Zeilen können dieselbe Startzeit haben: Position als Kennung.
                ForEach(Array(shown.enumerated()), id: \.offset) { _, l in
                    Button { app.player.seek(toMs: l.startMs); dismiss() } label: {
                        HStack(alignment: .top) {
                            Text(VideoRow.format(l.startMs / 1000)).font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                            Text(l.text)
                        }
                    }.buttonStyle(.plain)
                }
            }
            .gtList()
            .searchable(text: $query, prompt: "Im Video suchen")
            .overlay { if loading { ProgressView() } }
            .navigationTitle("Transkript")
            .navigationBarTitleDisplayMode(.inline)
            .doneToolbar { dismiss() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { copyAll() } label: { Label(copied ? "Kopiert" : "Alles kopieren", systemImage: copied ? "checkmark" : "doc.on.doc") }
                        .disabled(lines.isEmpty)
                        .accessibilityLabel("Transkript kopieren")
                }
            }
            // Videowechsel bei offenem Blatt: neu laden (die Untertitel kommen erst nach der Auflösung).
            .task(id: "\(app.current?.videoId ?? "")|\(app.captions.count)") { await load() }
        }
    }

    private func copyAll() {
        UIPasteboard.general.string = Transcript.plainText(lines)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        copied = true
        Task { try? await Task.sleep(nanoseconds: 2_000_000_000); copied = false }
    }

    private func load() async {
        lines = []; error = nil
        guard let track = Transcript.pickTrack(app.captions, preferredLanguage: Locale.current.language.languageCode?.identifier),
              let url = Transcript.json3URL(track) else { error = "Für dieses Video gibt es keine Untertitel."; return }
        loading = true; defer { loading = false }
        do {
            let response = try await app.env.transport.send(HTTPRequest(url: url))
            guard !Task.isCancelled else { return }
            guard response.isSuccessful else { error = "Untertitel nicht abrufbar (HTTP \(response.code))."; return }
            lines = Transcript.parseJson3(response.text)
            if lines.isEmpty { error = "Das Transkript ist leer." }
        } catch { if !Task.isCancelled { self.error = "Untertitel nicht abrufbar." } }
    }
}
