import SwiftUI
import GuevenCore

/// Sehzeit der letzten sieben Tage und meistgesehene Kanäle.
struct WeeklyReportView: View {
    @ObservedObject private var store = WatchStatsStore.shared

    private var days: [(key: Int, date: Date)] {
        (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }
            .map { (KidsTimeGuard.dayKey(Int64($0.timeIntervalSince1970 * 1000)), $0) }
    }

    var body: some View {
        let week = days
        let top = store.stats.topChannels(days: week.map(\.key))
        List {
            Section("Letzte 7 Tage") {
                LabeledContent("Gesamt", value: time(week.reduce(0) { $0 + (store.stats.days[$1.key]?.seconds ?? 0) }))
                ForEach(week, id: \.key) { day in
                    LabeledContent(day.date.formatted(.dateTime.weekday(.wide)), value: time(store.stats.days[day.key]?.seconds ?? 0))
                }
            }
            if !top.isEmpty {
                Section("Meistgesehen") {
                    ForEach(top, id: \.name) { LabeledContent($0.name, value: time($0.seconds)) }
                }
            }
            Section { Text("Nur auf diesem Gerät gezählt, ohne den eingebetteten Player.").font(.footnote).foregroundStyle(.secondary) }
        }
        .navigationTitle("Wochenbericht")
    }

    private func time(_ seconds: Int64) -> String {
        let minutes = seconds / 60
        return minutes >= 60 ? "\(minutes / 60) Std. \(minutes % 60) Min." : "\(minutes) Min."
    }
}
