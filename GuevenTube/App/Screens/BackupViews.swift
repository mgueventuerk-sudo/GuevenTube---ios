import SwiftUI
import UniformTypeIdentifiers
import GuevenCore

private struct BackupDocument: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Einstellungen → Sicherung. Im Kindermodus gar nicht angeboten.
struct BackupSection: View {
    /// Nach dem Import: Anzeige neu laden.
    let onImported: () async -> Void
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        Section {
            Button("Sicherung exportieren") { Task { await export() } }
                .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "GuevenTube-Sicherung") { result in
                    if case .success = result { message = "Gesichert." }
                }
            Button("Sicherung importieren") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                    if case .success(let url) = result { Task { await restore(url) } }
                }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Sicherung") } footer: {
            Text("Ohne Konten und PIN. Der Import ergänzt, was auf dem Gerät ist.")
        }
    }

    private func export() async {
        let env = AppEnvironment.shared
        let backup = await Backup.make(settings: await env.settings.current(), library: env.library,
                                       hidden: HiddenStore.shared.content, groups: ChannelGroupsStore.shared.content)
        guard let data = try? backup.encoded() else { message = "Export fehlgeschlagen."; return }
        document = BackupDocument(data: data); exporting = true
    }

    private func restore(_ url: URL) async {
        let env = AppEnvironment.shared
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Größe vor dem Einlesen prüfen.
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 5_000_000,
              let data = try? Data(contentsOf: url), let backup = try? Backup.decode(data) else {
            message = "Keine gültige Sicherung."; return
        }
        // Der Kindermodus kann inzwischen eingeschaltet worden sein.
        guard await !env.settings.current().kidsMode else { message = "Im Kindermodus nicht möglich."; return }
        await env.settings.update { $0 = backup.applying(to: $0) }
        await backup.restore(into: env.library)
        HiddenStore.shared.change { $0.merge(backup.hidden) }
        ChannelGroupsStore.shared.change { $0.merge(backup.groups) }
        await onImported()
        message = "Importiert."
    }
}
