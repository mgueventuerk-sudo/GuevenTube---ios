import SwiftUI
import GuevenCore

/// Ausgeblendetes, nur auf diesem Gerät.
@MainActor
final class HiddenStore: ObservableObject {
    static let shared = HiddenStore()
    private static let key = "gt.home.hidden"
    @Published private(set) var content: HiddenContent

    private init() {
        content = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(HiddenContent.self, from: $0) } ?? HiddenContent()
    }

    func change(_ block: (inout HiddenContent) -> Void) {
        block(&content)
        if let data = try? JSONEncoder().encode(content) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// Liste in den Einstellungen: „Nicht interessiert“ und ausgeblendete Kanäle zurücknehmen.
struct HiddenContentView: View {
    @ObservedObject private var store = HiddenStore.shared

    var body: some View {
        List {
            if store.content.videos.isEmpty && store.content.channels.isEmpty { Text("Nichts ausgeblendet.").foregroundStyle(.secondary) }
            if !store.content.channels.isEmpty {
                Section("Kanäle") {
                    ForEach(store.content.channels, id: \.self) { c in
                        row(c.name) { store.change { $0.unhide(c) } }
                    }
                }
            }
            if !store.content.videos.isEmpty {
                Section("Videos") {
                    ForEach(store.content.videos, id: \.videoId) { v in
                        row(v.title) { store.change { $0.unhide(videoId: v.videoId) } }
                    }
                }
            }
        }
        .navigationTitle("Ausgeblendet")
    }

    private func row(_ title: String, restore: @escaping () -> Void) -> some View {
        HStack {
            Text(title).lineLimit(2)
            Spacer()
            Button("Einblenden", action: restore).buttonStyle(.borderless)
        }
    }
}
