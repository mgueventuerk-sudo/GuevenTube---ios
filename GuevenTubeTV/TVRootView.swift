import SwiftUI
import GuevenCore

struct TVRootView: View {
    @StateObject private var app: AppModel
    @StateObject private var music: MusicModel
    private static let sharedApp = AppModel()

    init() {
        let a = Self.sharedApp
        _app = StateObject(wrappedValue: a)
        _music = StateObject(wrappedValue: MusicModel(app: a))
    }

    var body: some View {
        TabView {
            TVHomeView().tabItem { Label("Start", systemImage: "house") }
            TVSearchView().tabItem { Label("Suche", systemImage: "magnifyingglass") }
            TVMusicView().tabItem { Label("Musik", systemImage: "music.note") }
            TVLibraryView().tabItem { Label("Mediathek", systemImage: "books.vertical") }
            TVAccountView().tabItem { Label("Konto", systemImage: "person.crop.circle") }
        }
        .environmentObject(app)
        .environmentObject(music)
        .fullScreenCover(isPresented: $app.showPlayer) {
            TVPlayerView(player: app.player).environmentObject(app).environmentObject(music)
        }
        .fullScreenCover(item: Binding(get: { app.showPlayer ? nil : app.channelRoute }, set: { app.channelRoute = $0 })) { c in
            TVChannelView(channel: c).environmentObject(app).environmentObject(music)
        }
        .overlay(alignment: .bottom) { TVMiniPlayer().environmentObject(app).environmentObject(music) }
    }
}

/// Läuft Musik im Hintergrund (Player geschlossen), zeigt eine schmale Leiste den Titel; Select öffnet den Player.
struct TVMiniPlayer: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel
    var body: some View {
        if let v = app.current, !app.showPlayer {
            Button { app.showPlayer = true } label: {
                HStack(spacing: 16) {
                    Image(systemName: "waveform").foregroundStyle(GT.accent)
                    Text(music.queue.current?.title ?? v.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(music.queue.current?.artists ?? v.channelName ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Text("Player öffnen").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24).padding(.vertical, 10)
            }
            .buttonStyle(.card).padding(.horizontal, 80).padding(.bottom, 12)
        }
    }
}
