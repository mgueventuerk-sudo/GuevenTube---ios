import SwiftUI
import Combine
import GuevenCore

/// Marke als eigenes Objekt: Eine leere Listenzeile bekäme kein `onAppear` und lüde sie nie.
@MainActor
final class SleepReturn: ObservableObject {
    static let shared = SleepReturn()
    @Published private(set) var marker: SleepMarker?
    private var observers: [AnyCancellable] = []

    private init() {
        for name in [SleepTimer.markerSaved, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.reload() } }.store(in: &observers)
        }
        reload()
    }

    private func reload() {
        marker = SleepMarker.load(AppEnvironment.shared.values, nowMs: Int64(Date().timeIntervalSince1970 * 1000))
    }

    func clear() { SleepMarker.clear(AppEnvironment.shared.values); marker = nil }
}

/// „Eingeschlafen?“: zurück zur letzten Bedienung vor Ablauf des Schlaf-Timers.
struct SleepReturnRow: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var store = SleepReturn.shared

    var body: some View {
        if let marker = store.marker {
            HStack(spacing: 12) {
                Button { resume(marker) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Eingeschlafen? Zurück zu \(Self.clock(marker.atMs)), Minute \(marker.positionMs / 60_000)", systemImage: "moon.zzz")
                            .font(.subheadline.weight(.semibold))
                        Text(marker.title).font(.caption).foregroundStyle(GT.secondaryText).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: GT.Metric.touch, alignment: .leading).contentShape(Rectangle())
                }
                Button { store.clear() } label: { Image(systemName: "xmark").frame(width: GT.Metric.touch, height: GT.Metric.touch) }
                    .accessibilityLabel("Hinweis schließen")
            }
            .buttonStyle(.plain)
            .listRowBackground(GT.background)
        }
    }

    private func resume(_ marker: SleepMarker) {
        let item = VideoItem(videoId: marker.videoId, title: marker.title, channelName: marker.channelName, thumbnailUrl: marker.thumbnailUrl)
        app.play(item, audioOnly: marker.audioOnly, startAtMs: marker.positionMs, context: marker.music ? .music : .video)
        store.clear()
    }

    private static func clock(_ ms: Int64) -> String {
        Date(timeIntervalSince1970: Double(ms) / 1000).formatted(date: .omitted, time: .shortened)
    }
}
