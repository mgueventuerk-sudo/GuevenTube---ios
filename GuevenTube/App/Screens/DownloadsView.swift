import SwiftUI
import GuevenCore

struct DownloadsView: View {
    @StateObject private var model = DownloadsModel()
    /// `nil`: alle (Konto); sonst nur Video oder nur Ton (Mediathek).
    let kind: DownloadKind?
    @State private var deleting: DownloadRecord?
    @ObservedObject private var gate = KidsGate.shared
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var kids: KidsModel
    init(kind: DownloadKind? = nil) { self.kind = kind }
    private var records: [DownloadRecord] { model.records.filter { kind == nil || $0.kind == kind } }

    var body: some View {
        List {
            if records.isEmpty { Text("Noch keine Downloads.").foregroundStyle(.secondary) }
            ForEach(records) { r in
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.title).lineLimit(2)
                    Text(statusLine(r)).font(.caption).foregroundStyle(r.status == .failed ? .red : .secondary)
                    if r.status == .running { ProgressView(value: Double(max(r.progressPercent, 0)), total: 100) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .onTapGesture { play(r) }
                .accessibilityAddTraits(r.status == .done ? .isButton : [])
                .swipeActions {
                    Button("Löschen") { deleting = r }.tint(.red)
                    if r.status == .failed, !gate.active { Button("Wiederholen") { model.retry(r) }.tint(.blue) }
                }
            }
        }
        .navigationTitle("Downloads")
        .confirmationDialog("Download löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { r in
            Button("„\(r.title)“ löschen", role: .destructive) { model.delete(r) }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }

    private func play(_ r: DownloadRecord) {
        guard r.status == .done, kids.block == nil else { return }
        // Offline-Blatt erst schließen, sonst kann das Player-Cover nicht erscheinen.
        let dismissed = !app.showPlayer && RootView.dismissSheets()
        Task {
            if dismissed { try? await Task.sleep(nanoseconds: 300_000_000) }
            if kids.block == nil { app.playDownload(r) }
        }
    }

    private func statusLine(_ r: DownloadRecord) -> String {
        switch r.status {
        case .queued: return "Wartet · \(r.qualityLabel)"
        case .running: return "\(r.stage ?? "Läuft") · \(r.progressPercent) %"
        case .done: return "Fertig · \(r.qualityLabel)" + (gate.active ? "" : " · in „Dateien“ unter GuevenTube/Downloads")
        case .failed: return "Fehlgeschlagen: \(r.errorMessage ?? "unbekannt")"
        }
    }
}
