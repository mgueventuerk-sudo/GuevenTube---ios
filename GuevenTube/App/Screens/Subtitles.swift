import Combine
import SwiftUI
import GuevenCore

/// Untertitel-Wahl: Ein/Aus lokal, Sprache und Größe in den Einstellungen.
@MainActor
final class SubtitleModel: ObservableObject {
    static let shared = SubtitleModel()
    private static let onKey = "subtitlesOn"
    @Published var isOn = UserDefaults.standard.bool(forKey: onKey) { didSet { UserDefaults.standard.set(isOn, forKey: Self.onKey) } }
    @Published private(set) var language: String?
    @Published private(set) var size = SubtitleSize.normal

    func refresh() async {
        let s = await AppEnvironment.shared.settings.current()
        language = s.subtitleLanguage; size = s.subtitleSize
    }

    func update(_ change: @escaping @Sendable (inout AppSettings) -> Void) {
        Task { await AppEnvironment.shared.settings.update(change); await refresh() }
    }

    func track(in captions: [CaptionTrack]) -> CaptionTrack? {
        Transcript.pickTrack(captions, preferredLanguage: language ?? Locale.current.language.languageCode?.identifier)
    }
}

/// Untertitel über dem Video (nicht im Bild-in-Bild-Fenster).
struct SubtitleOverlay: View {
    let captions: [CaptionTrack]
    let player: PlayerManager
    @ObservedObject private var model = SubtitleModel.shared
    @State private var lines: [TranscriptLine] = []
    @State private var text: String?

    var body: some View {
        GeometryReader { geo in
            VStack {
                Spacer()
                if let text, model.isOn {
                    Text(text)
                        .font(.system(size: max(12, CGFloat(model.size.fractionalTextSize) * geo.size.height * 1.3), weight: .medium))
                        .foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            // Unten Platz für die Zeitleiste des System-Players.
            .frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.bottom, 44)
        }
        .allowsHitTesting(false)
        .onReceive(player.clock.$positionMs.map { [lines] ms in Transcript.cue(lines, at: ms) }.removeDuplicates()) { text = $0 }
        .task { await model.refresh() }
        .task(id: model.isOn ? model.track(in: captions)?.baseUrl : nil) { await load() }
    }

    private func load() async {
        lines = []; text = nil
        guard model.isOn, let track = model.track(in: captions), let url = Transcript.json3URL(track),
              let response = try? await AppEnvironment.shared.transport.send(HTTPRequest(url: url)),
              !Task.isCancelled, response.isSuccessful else { return }
        lines = Transcript.parseJson3(response.text)
    }
}

/// Chip „Untertitel“: Aus, Sprache, Größe.
struct SubtitleMenu: View {
    let captions: [CaptionTrack]
    @ObservedObject private var model = SubtitleModel.shared

    /// Je Sprache ein Eintrag (die von Hand erstellte Spur hat beim Auswählen Vorrang).
    private var languages: [CaptionTrack] {
        var seen = Set<String>()
        return captions.filter { seen.insert($0.languageCode).inserted }
    }

    var body: some View {
        Menu {
            Button { model.isOn = false } label: { choice("Aus", !model.isOn) }
            ForEach(languages, id: \.languageCode) { track in
                Button {
                    let code = track.languageCode
                    model.isOn = true; model.update { $0.subtitleLanguage = code }
                } label: { choice(track.name, model.isOn && model.track(in: captions)?.languageCode == track.languageCode) }
            }
            Menu("Größe") {
                ForEach(SubtitleSize.allCases, id: \.self) { size in
                    Button { model.update { $0.subtitleSize = size } } label: {
                        choice(size == .small ? "Klein" : size == .normal ? "Normal" : "Groß", model.size == size)
                    }
                }
            }
        } label: { ChipLabel(title: "Untertitel", systemImage: model.isOn ? "captions.bubble.fill" : "captions.bubble") }
        .frame(minHeight: GT.Metric.touch)
        .accessibilityValue(model.isOn ? "Ein" : "Aus")
        .task { await model.refresh() }
    }

    @ViewBuilder private func choice(_ title: String, _ selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}
