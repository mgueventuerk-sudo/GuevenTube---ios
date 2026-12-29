import Combine
import SwiftUI
import GuevenCore

/// Kapitel unter dem Video: zugeklappt steht das aktuelle da, Antippen eines Eintrags springt hin.
struct ChapterList: View {
    let chapters: [Chapter]
    /// Kein `@ObservedObject`: neu gezeichnet wird nur beim Kapitelwechsel, nicht bei jedem Positions-Tick.
    let player: PlayerManager
    @State private var current: Int?
    @State private var expanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(chapters.enumerated()), id: \.offset) { i, chapter in
                    Button { player.seek(toMs: chapter.startMs) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(Self.time(chapter.startMs)).monospacedDigit().foregroundStyle(i == current ? GT.accent : GT.secondaryText)
                            Text(chapter.title).fontWeight(i == current ? .semibold : .regular).foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }
                        .font(.subheadline).frame(minHeight: GT.Metric.touch).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(i == current ? .isSelected : [])
                }
            }
        } label: {
            Text(current.flatMap { chapters.indices.contains($0) ? "Kapitel: \(chapters[$0].title)" : nil } ?? "Kapitel")
                .font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .onReceive(player.clock.$positionMs.map { ms in chapters.lastIndex { $0.startMs <= ms } }.removeDuplicates()) { current = $0 }
    }

    private static func time(_ ms: Int64) -> String {
        let s = ms / 1000
        return s >= 3600 ? String(format: "%d:%02d:%02d", Int(s / 3600), Int(s / 60 % 60), Int(s % 60)) : String(format: "%d:%02d", Int(s / 60), Int(s % 60))
    }
}
