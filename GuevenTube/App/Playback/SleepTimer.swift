import SwiftUI
import GuevenCore

/// Schlaf-Timer (Logik wie `TVSleepTimer`): pausiert nach der gewählten Zeit oder am Ende des laufenden Videos/Titels.
@MainActor
final class SleepTimer: ObservableObject {
    static let shared = SleepTimer()
    @Published private(set) var endsAt: Date?
    @Published private(set) var atEnd = false
    private var task: Task<Void, Never>?
    /// Liefert den laufenden Titel samt Stelle; `pending` wird erst beim Ablauf gespeichert.
    var snapshot: (() -> SleepMarker?)?
    private var pending: SleepMarker?
    static let markerSaved = Notification.Name("gt.sleepMarkerSaved")

    /// Jede Bedienung bei laufendem Timer verschiebt die Rückkehr-Stelle.
    func touch() {
        guard isActive, let marker = snapshot?() else { return }
        pending = marker
    }

    private func commit() {
        guard let pending else { return }
        pending.save(AppEnvironment.shared.values)
        self.pending = nil
        NotificationCenter.default.post(name: Self.markerSaved, object: nil)
    }

    var isActive: Bool { endsAt != nil || atEnd }

    /// `nil` = aus (bzw. nur „am Ende“, wenn [atEnd] gesetzt ist).
    func set(minutes: Int?, atEnd: Bool = false, player: PlayerManager) {
        task?.cancel(); endsAt = nil; pending = nil
        self.atEnd = atEnd
        player.onUserControl = { [weak self] in self?.touch() }
        player.onSleepAtEnd = atEnd ? { [weak self] in self?.commit(); self?.atEnd = false } : nil
        if let minutes { endsAt = Date().addingTimeInterval(Double(minutes) * 60) }
        touch()
        guard let minutes else { return }
        task = Task { [weak self, weak player] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            // Erst speichern und den Timer beenden, sonst zählt die eigene Pause als Bedienung.
            self?.commit(); self?.endsAt = nil; player?.pause()
        }
    }
}

/// Auswahl im Video-Player (`chip`) und im Musik-Player (nur Symbol).
struct SleepTimerMenu: View {
    let player: PlayerManager
    var chip = false
    @ObservedObject private var sleep = SleepTimer.shared

    private var status: String? {
        if let end = sleep.endsAt { return "Pause um \(end.formatted(date: .omitted, time: .shortened))" }
        return sleep.atEnd ? "Pause am Ende" : nil
    }

    var body: some View {
        Menu {
            ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) Minuten") { sleep.set(minutes: m, player: player) } }
            Button(chip ? "Ende des Videos" : "Ende des Titels") { sleep.set(minutes: nil, atEnd: true, player: player) }
            if sleep.isActive { Button("Aus", role: .destructive) { sleep.set(minutes: nil, player: player) } }
        } label: {
            if chip {
                ChipLabel(title: status ?? "Schlaf-Timer", systemImage: sleep.isActive ? "moon.zzz.fill" : "moon.zzz")
            } else {
                Image(systemName: sleep.isActive ? "moon.zzz.fill" : "moon.zzz").font(.title3)
                    .foregroundStyle(sleep.isActive ? GT.accent : GT.secondaryText).frame(width: 44, height: 44)
            }
        }
        .frame(minHeight: GT.Metric.touch)
        .accessibilityLabel("Schlaf-Timer").accessibilityValue(status ?? "Aus")
    }
}
