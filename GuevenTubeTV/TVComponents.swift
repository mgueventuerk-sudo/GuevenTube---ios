import SwiftUI
import GuevenCore

/// Videokarte für die Fernbedienung: Fokus hebt die Karte an (`.card`), Select spielt ab, langes Drücken öffnet das Menü.
struct TVVideoCard: View {
    @EnvironmentObject private var app: AppModel
    let item: VideoItem

    var body: some View {
        Button { app.play(item) } label: {
            VStack(alignment: .leading, spacing: 10) {
                AsyncImage(url: URL(string: item.thumbnailUrl)) { phase in
                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { GT.surface }
                }
                .aspectRatio(16 / 9, contentMode: .fit).clipped()
                .overlay(alignment: .bottomTrailing) { badge.padding(8) }
                Text(item.title).font(.callout.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                Text([item.channelName, item.viewCountText, item.publishedText].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.bottom, 8)
        }
        .buttonStyle(.card)
        .frame(width: 420)
        .contextMenu {
            Button("Später ansehen", systemImage: "clock") { Task { await AppEnvironment.shared.library.addToWatchLater(item) } }
            if let id = item.channelId, let name = item.channelName {
                Button("Kanal „\(name)“", systemImage: "person.crop.circle") { app.channelRoute = ChannelRef(channelId: id, name: name) }
            }
        }
    }

    @ViewBuilder private var badge: some View {
        if item.isLive {
            Text("LIVE").font(.caption2.bold()).padding(6).background(GT.live, in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white)
        } else if let d = item.durationSeconds {
            Text(Self.format(d)).font(.caption2.weight(.semibold)).monospacedDigit().padding(6)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white)
        }
    }

    static func format(_ seconds: Int64) -> String {
        let h = seconds / 3600, m = seconds % 3600 / 60, s = seconds % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Eine Reihe wie auf dem Apple-TV-Startbildschirm: Titel, darunter waagerecht scrollbare Karten.
struct TVShelfRow: View {
    let title: String
    let items: [VideoItem]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title3.weight(.semibold)).padding(.leading, 80)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 40) {
                    ForEach(items, id: \.videoId) { TVVideoCard(item: $0) }
                }
                .padding(.horizontal, 80).padding(.vertical, 30)
            }
        }
    }
}

/// Zeile für einen Musiktitel.
struct TVSongRow: View {
    let song: MusicSong
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 24) {
                AsyncImage(url: URL(string: song.thumbnailUrl ?? "")) { phase in
                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { GT.surface }
                }
                .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.title).font(.headline).lineLimit(1)
                    if let a = song.artists { Text(a).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
            }
            .padding(12)
        }
        .buttonStyle(.card)
    }
}

extension View {
    /// Seitenrand für Listen und Raster auf dem Fernseher.
    func tvPage() -> some View { padding(.horizontal, 80) }
}
