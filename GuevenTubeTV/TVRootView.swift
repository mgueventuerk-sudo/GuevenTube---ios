import SwiftUI
import GuevenCore

/// Gemeinsamer Schlüssel der gewählten Welt ("video" oder "music"); gleich wie `AppMode.key` auf dem iPhone.
enum TVWorld { static let key = "appMode" }

/// Auswahl der Welt über der Reiterleiste (wie „Video | Musik“ auf dem iPhone).
struct TVWorldBar: View {
    @Binding var world: String
    var body: some View {
        HStack(spacing: 24) {
            chip("Video", tag: "video", icon: "play.rectangle.fill")
            chip("Musik", tag: "music", icon: "music.note")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 24).padding(.bottom, 4)
        .focusSection()
    }
    private func chip(_ title: String, tag: String, icon: String) -> some View {
        let on = world == tag
        return Button { world = tag } label: {
            Label(title, systemImage: on ? "checkmark" : icon)
                .font(.system(size: 30, weight: .semibold))
                .padding(.horizontal, 28).padding(.vertical, 6)
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
        }
        .buttonStyle(TVRowStyle())
        .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct TVRootView: View {
    @StateObject private var app: AppModel
    @StateObject private var music: MusicModel
    @StateObject private var kids = KidsModel()
    private static let sharedApp = AppModel()

    init() {
        let a = Self.sharedApp
        _app = StateObject(wrappedValue: a)
        _music = StateObject(wrappedValue: MusicModel(app: a))
    }

    /// Startreiter; `-tab N` und `-appMode music` sind Startargumente der CI für Bildschirmfotos.
    @State private var tab = UserDefaults.standard.integer(forKey: "tab")
    /// Zwei Welten, ganz oben wählbar: Video oder Musik. Start, Suche, Mediathek und Konto bleiben gleich;
    /// Start zeigt die Startseite der gewählten Welt.
    @AppStorage(TVWorld.key) private var world = "video"

    var body: some View {
        VStack(spacing: 0) {
            TVWorldBar(world: $world)
            TabView(selection: $tab) {
                Group { if world == "music" { TVMusicView() } else { TVHomeView() } }
                    .tabItem { Label("Start", systemImage: "house") }.tag(0)
                TVSearchView().tabItem { Label("Suche", systemImage: "magnifyingglass") }.tag(1)
                TVLibraryView().tabItem { Label("Mediathek", systemImage: "books.vertical") }.tag(3)
                TVAccountView().tabItem { Label("Konto", systemImage: "person.crop.circle") }.tag(4)
            }
        }
        .environment(\.tvSelectTab, { tab = $0 })
        .environmentObject(app)
        .environmentObject(music)
        .background(TVBackdrop())
        .tint(GT.accent)
        .preferredColorScheme(.dark)
        .fullScreenCover(isPresented: $app.showPlayer) {
            TVPlayerView(player: app.player).environmentObject(app).environmentObject(music)
        }
        .fullScreenCover(item: Binding(get: { app.showPlayer ? nil : app.channelRoute }, set: { app.channelRoute = $0 })) { c in
            TVChannelView(channel: c).environmentObject(app).environmentObject(music)
        }
        // Player zu (Zurück, Menü-Taste, Schließen): Video aus, nur Musik darf weiterlaufen.
        .onChange(of: app.showPlayer) { old, new in
            guard old, !new else { return }
            let isMusic = music.queue.current != nil && music.queue.current?.videoId == app.current?.videoId
            if !isMusic { app.closePlayer() }
        }
        .overlay { TVKidsLock().environmentObject(kids) }
        .task { kids.start(player: app.player); await kids.refreshPin() }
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
                    Text("Player öffnen").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24).padding(.vertical, 10)
            }
            .buttonStyle(TVRowStyle()).padding(.horizontal, 80).padding(.bottom, 12)
        }
    }
}

/// Sperrbild bei Tageslimit/Schlafenszeit; Entsperren mit der Profil-PIN (30 Minuten).
struct TVKidsLock: View {
    @EnvironmentObject var kids: KidsModel
    @State private var pin = ""
    @State private var error: String?
    var body: some View {
        if let block = kids.block {
            ZStack {
                Color.black.opacity(0.95).ignoresSafeArea()
                VStack(spacing: 24) {
                    Image(systemName: "lock.fill").font(.system(size: 80))
                    Text(block.reason).font(.title2).multilineTextAlignment(.center)
                    if kids.hasPin {
                        SecureField("PIN", text: $pin).frame(width: 400)
                        Button("Entsperren") { Task { error = await kids.unlock(pin: pin); pin = "" } }
                    } else {
                        Text("Keine PIN gesetzt. Setze sie auf dem iPhone.").foregroundStyle(.secondary)
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
        }
    }
}
