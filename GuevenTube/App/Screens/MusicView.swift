import SwiftUI
import AVKit
import GuevenCore

struct MusicView: View {
    @EnvironmentObject var music: MusicModel
    @EnvironmentObject var app: AppModel
    @ObservedObject private var gate = KidsGate.shared
    @StateObject private var downloads = DownloadsModel()

    var body: some View {
        NavigationStack {
            List {
                SleepReturnRow()
                if !gate.active, let song = music.resumableSong {
                    Button { music.resumeSession() } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Weiter hören", systemImage: "play.circle.fill").font(.subheadline.weight(.semibold))
                            Text([song.title, song.artists].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(GT.secondaryText).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: GT.Metric.touch, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink { FavoriteSongsView() } label: {
                    Label("Lieblingssongs (\(music.favorites.count))", systemImage: "heart.fill").foregroundStyle(GT.accent)
                }
                if !music.searchQuery.isEmpty { filterChips }
                if let e = music.error { Text(e).foregroundStyle(music.sections.isEmpty ? Color.secondary : Color.red) }
                ForEach(music.sections.keyed(by: \.listKey)) { sectionView($0) }
                if music.loadingMore { ProgressView().frame(maxWidth: .infinity) }
            }
            .gtList()
            .downloadNotice(downloads)
            .overlay { if music.loading && music.sections.isEmpty { ProgressView() } }
            .navigationTitle("Musik")
            .modeToolbar()
            .toolbar {
                // Immer sichtbar (auch während der Suche), nicht nur als Listenzeile.
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { FavoriteSongsView() } label: { Image(systemName: "heart.fill").foregroundStyle(GT.accent) }
                        .accessibilityLabel("Lieblingssongs")
                }
            }
            .navigationDestination(for: MusicCollection.self) { MusicDetailView(collection: $0) }
            .refreshable { if music.searchQuery.isEmpty { await music.loadHome() } else { await music.search(music.searchQuery) } }
            .task { if music.sections.isEmpty { await music.loadHome() } }
        }
    }

    /// Eigene Funktion, damit der Type-Checker die Liste in vertretbarer Zeit prüft.
    private func sectionView(_ keyed: Keyed<MusicSection>) -> some View {
        let index = keyed.offset, section = keyed.element
        let songs = section.items.compactMap { item -> MusicSong? in if case .song(let s) = item { return s }; return nil }
        return Section(section.title) {
            ForEach(section.items.keyed(by: \.key)) { entry in
                row(entry.element, songs: songs)
                    .onAppear {
                        if index == music.sections.count - 1, entry.offset >= section.items.count - 3 { Task { await music.loadMore() } }
                    }
            }
        }
    }

    @ViewBuilder private func downloadButton(_ s: MusicSong) -> some View {
        if !gate.active { Button { downloads.enqueue(songs: [s]) } label: { Label("Herunterladen", systemImage: "arrow.down.circle") }.tint(.blue) }
    }

    private func likeButton(_ s: MusicSong) -> some View {
        Button { music.toggleFavorite(s) } label: {
            Label(music.isFavorite(s) ? "Gefällt mir nicht mehr" : "Gefällt mir", systemImage: music.isFavorite(s) ? "heart.slash" : "heart")
        }.tint(GT.accent)
    }

    private var filterChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(MusicModel.SearchFilter.allCases) { f in
                    Button { Task { await music.setFilter(f) } } label: {
                        Text(f.title).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 34)
                            .background(music.filter == f ? GT.accentFill : GT.surface, in: Capsule())
                            .foregroundStyle(music.filter == f ? Color.white : Color.primary)
                    }.buttonStyle(.plain).accessibilityAddTraits(music.filter == f ? .isSelected : [])
                }
            }.padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16)).listRowBackground(Color.clear)
    }

    @ViewBuilder private func row(_ item: MusicItem, songs: [MusicSong]) -> some View {
        let content = HStack(spacing: 12) {
            AsyncImage(url: URL(string: item.thumbnailUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading) {
                Text(item.title).lineLimit(1)
                if let s = item.subtitle { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        if case .song(let s) = item {
            HStack(spacing: 0) {
                Button { music.play(songs, index: songs.firstIndex(of: s) ?? 0) } label: { content }.buttonStyle(.plain)
                Menu { SongQueueActions(song: s, music: music); likeButton(s); downloadButton(s) } label: { MoreIcon() }
            }
                .swipeActions(edge: .trailing) { likeButton(s); downloadButton(s) }
                .contextMenu { SongQueueActions(song: s, music: music); likeButton(s); downloadButton(s) }
        } else {
            if case .collection(let c) = item {
                NavigationLink(value: c) { content }.contextMenu { collectionDownload(c, downloads: downloads, music: music) }
            }
        }
    }
}

/// Langes Drücken auf Album/Playlist/Interpret: alle Titel herunterladen (nur Ton).
@MainActor @ViewBuilder func collectionDownload(_ c: MusicCollection, downloads: DownloadsModel, music: MusicModel) -> some View {
    if !KidsGate.shared.active {
        Button { downloads.enqueue(collection: c, using: music) } label: {
            Label(c.kind == .artist ? "Beliebte Titel herunterladen" : "Herunterladen", systemImage: "arrow.down.circle")
        }
    }
}

/// Symbol der Play-Taste: zeigt den echten Zustand (Laden, Pause-Symbol beim Spielen, sonst Play).
struct PlayPauseIcon: View {
    let state: PlayerManager.State
    var body: some View {
        switch state {
        case .loading: ProgressView()
        case .playing: Image(systemName: "pause.fill")
        default: Image(systemName: "play.fill")
        }
    }
}

/// Kleine Steuerleiste unten, solange ein Titel läuft. Antippen öffnet den großen Player.
extension View {
    /// Mini-Player über der Tab-Leiste; gilt auch für alle Seiten, die im Tab geöffnet werden.
    func withMiniPlayer() -> some View { safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayer() } }

    /// Mini-Player je Reiterseite, nur wo es kein System-Zubehör gibt (vor iOS 26.1, siehe `tabMiniPlayer`).
    @ViewBuilder func pageMiniPlayer() -> some View {
        #if os(iOS) && compiler(>=6.2)
        if #available(iOS 26.1, *) { self } else { withMiniPlayer() }
        #else
        withMiniPlayer()
        #endif
    }

    /// iOS 26.1+: Mini-Player als System-Zubehör über der Reiterleiste (verschwindet mit `isEnabled`, schrumpft mit der Leiste).
    @ViewBuilder func tabMiniPlayer(visible: Bool) -> some View {
        #if os(iOS) && compiler(>=6.2)
        if #available(iOS 26.1, *) { tabViewBottomAccessory(isEnabled: visible) { AccessoryMiniPlayer() } } else { self }
        #else
        self
        #endif
    }
}

/// Darstellung der Mini-Leiste: eigene schwebende Fläche, oder im System-Zubehör (ohne eigenes Glas), dort auch einzeilig.
enum MiniPlayerStyle { case floating, accessory, inline }

private extension View {
    /// Fläche und Abstände nur für die schwebende Leiste; das System-Zubehör bringt beides selbst mit.
    @ViewBuilder func miniChrome(_ style: MiniPlayerStyle) -> some View {
        if style == .floating {
            clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.horizontal, 10).padding(.bottom, 4)
        } else {
            self
        }
    }
}

#if os(iOS) && compiler(>=6.2)
@available(iOS 26.0, *)
private struct AccessoryMiniPlayer: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View { MiniPlayer(style: placement == .inline ? .inline : .accessory) }
}
#endif

struct MiniPlayer: View {
    var style = MiniPlayerStyle.floating
    @EnvironmentObject var music: MusicModel
    @EnvironmentObject var app: AppModel
    @State private var showFull = false

    var body: some View {
        Group {
            if let song = music.queue.current, app.isMusicPlayback(of: song.videoId) {
                // Der Player ist ein eigenes ObservableObject: nur so zeichnet sich die Leiste bei Zustandswechseln neu.
                MiniPlayerBar(song: song, player: app.player, style: style) { showFull = true }
            } else if let v = app.current, !app.showPlayer {
                VideoMiniBar(video: v, player: app.player, style: style)
            }
        }
        .sheet(isPresented: $showFull) {
            NowPlayingView(player: app.player).environmentObject(music).environmentObject(app)
        }
        .onReceive(NotificationCenter.default.publisher(for: KidsModel.blockedNotification)) { _ in showFull = false }
    }
}

/// Minimierter Video-Player: Ton läuft weiter; Antippen öffnet wieder, X beendet.
private struct VideoMiniBar: View {
    let video: VideoItem
    @ObservedObject var player: PlayerManager
    @ObservedObject private var clock: PlaybackClock
    @EnvironmentObject var app: AppModel
    let style: MiniPlayerStyle

    init(video: VideoItem, player: PlayerManager, style: MiniPlayerStyle) {
        self.video = video; self._player = ObservedObject(wrappedValue: player); self._clock = ObservedObject(wrappedValue: player.clock); self.style = style
    }

    var body: some View {
        VStack(spacing: 0) {
            if style == .floating {
                ProgressView(value: min(1, Double(clock.positionMs) / Double(max(1, clock.durationMs))))
                    .tint(GT.accent).scaleEffect(x: 1, y: 0.5)
            }
            HStack(spacing: 4) {
                Button { app.showPlayer = true } label: {
                    HStack(spacing: 10) {
                        if style != .inline {
                            Group {
                                if app.lastAudioOnly {
                                    AsyncImage(url: URL(string: video.thumbnailUrl)) { $0.resizable().scaledToFill() } placeholder: { GT.surface }
                                } else {
                                    // Laufendes Bild: dieselbe Fläche wie im großen Player, Bild-in-Bild bleibt möglich.
                                    VideoSurfaceView(manager: player, active: !app.showPlayer)
                                }
                            }
                            .frame(width: 64, height: 36).clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        VStack(alignment: .leading) {
                            Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if style != .inline { Text(video.channelName ?? "").font(.caption).foregroundStyle(GT.secondaryText).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Player öffnen")
                Button { player.toggle() } label: { PlayPauseIcon(state: player.state).font(.title2).frame(width: 44, height: 44) }
                    .accessibilityLabel(player.state == .playing ? "Pause" : "Abspielen")
                if style != .inline {
                    Button { app.closeFromMiniPlayer() } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Wiedergabe beenden")
                }
            }
            .padding(.horizontal, 12).padding(.vertical, style == .floating ? 6 : 0)
        }
        .tint(GT.accent)
        .miniChrome(style)
        .swipeToClose { app.closeFromMiniPlayer() }
    }
}

private struct MiniPlayerBar: View {
    let song: MusicSong
    @ObservedObject var player: PlayerManager
    @ObservedObject private var clock: PlaybackClock
    @EnvironmentObject var music: MusicModel
    @EnvironmentObject var app: AppModel
    let style: MiniPlayerStyle
    let onOpen: () -> Void

    init(song: MusicSong, player: PlayerManager, style: MiniPlayerStyle, onOpen: @escaping () -> Void) {
        self.song = song; self._player = ObservedObject(wrappedValue: player); self._clock = ObservedObject(wrappedValue: player.clock); self.style = style; self.onOpen = onOpen
    }

    var body: some View {
        VStack(spacing: 0) {
            if style == .floating {
                ProgressView(value: min(1, Double(clock.positionMs) / Double(max(1, clock.durationMs))))
                    .tint(GT.accent).scaleEffect(x: 1, y: 0.5)
            }
            HStack(spacing: 4) {
                Button(action: onOpen) {
                    HStack(spacing: 10) {
                        if style != .inline {
                            AsyncImage(url: URL(string: song.thumbnailUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { GT.surface }
                                .frame(width: style == .floating ? 44 : 32, height: style == .floating ? 44 : 32)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        VStack(alignment: .leading) {
                            Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if style != .inline { Text(song.artists ?? "").font(.caption).foregroundStyle(GT.secondaryText).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Player öffnen")
                if style != .inline { control("backward.fill", "Vorheriger Titel") { music.previous() } }
                Button { player.toggle() } label: { PlayPauseIcon(state: player.state).font(.title2).frame(width: 44, height: 44) }
                    .accessibilityLabel(player.state == .playing ? "Pause" : "Abspielen")
                if style != .inline { control("forward.fill", "Nächster Titel") { music.next() } }
                if style != .inline { control("xmark", "Wiedergabe beenden") { app.closePlayer() } }
            }
            .padding(.horizontal, 12).padding(.vertical, style == .floating ? 6 : 0)
        }
        .tint(GT.accent)
        .miniChrome(style)
        .swipeToClose { app.closeFromMiniPlayer() }
    }

    private func control(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 44, height: 44) }.accessibilityLabel(label)
    }
}

/// Großer Player: Cover, Titel, Fortschritt, Steuerung, Zufall und Wiederholen.
struct NowPlayingView: View {
    // Kein @ObservedObject: Position/Zustand ändern sich mehrmals pro Sekunde; nur die Blatt-Views unten beobachten den Player.
    let player: PlayerManager
    @EnvironmentObject var music: MusicModel
    @Environment(\.dismiss) private var dismiss
    @State private var showQueue = false
    @ObservedObject private var gate = KidsGate.shared
    @StateObject private var downloads = DownloadsModel()

    init(player: PlayerManager) { self.player = player }

    var body: some View {
        // Alle Größen kommen aus der echten Sheet-Breite. Ohne feste Breite machten Cover (scaledToFill, Pixelgröße)
        // und Liedtext den Inhalt breiter als den Bildschirm: Der Player war nach rechts verschoben und abgeschnitten.
        GeometryReader { geo in
            let w = max(240, geo.size.width - 48)
            ScrollView {
                content(width: w).frame(width: w).padding(.horizontal, 24).padding(.bottom, 24).frame(width: geo.size.width)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .tint(GT.accent)
        .presentationDragIndicator(.visible)
        .downloadNotice(downloads)
        .noticeBanner()
        .sheet(isPresented: $showQueue) { QueueView().environmentObject(music) }
        .task(id: music.queue.current?.videoId) { await music.loadLyrics() }
    }

    private func content(width w: CGFloat) -> some View {
        VStack(spacing: 20) {
            Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3.weight(.semibold)).frame(width: 44, height: 44) }
                .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel("Schließen")
            if let song = music.queue.current {
                let side = min(w, 340)
                AsyncImage(url: URL(string: MusicCover.hiRes(song.thumbnailUrl) ?? "")) { $0.resizable().scaledToFill() } placeholder: { GT.surface }
                    .frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 24, y: 12)
                HStack(spacing: 12) {
                    VStack(spacing: 4) {
                        Text(song.title).font(.title3.weight(.bold)).multilineTextAlignment(.center).lineLimit(2)
                        Text(song.artists ?? "").foregroundStyle(GT.secondaryText).lineLimit(1)
                    }.frame(maxWidth: .infinity)
                    Button { music.toggleFavorite(song) } label: {
                        Image(systemName: music.isFavorite(song) ? "heart.fill" : "heart").font(.title2)
                            .foregroundStyle(music.isFavorite(song) ? GT.accent : Color.primary).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(music.isFavorite(song) ? "Gefällt mir entfernen" : "Gefällt mir")
                    if !gate.active {
                        Button { downloads.enqueue(songs: [song]) } label: {
                            Image(systemName: "arrow.down.circle").font(.title2).frame(width: 44, height: 44)
                        }.accessibilityLabel("Titel herunterladen")
                    }
                    Menu { SongQueueActions(song: song, music: music) } label: {
                        Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
                    }.accessibilityLabel("Weitere Aktionen")
                    AirPlayButton().frame(width: 44, height: 44)
                }
                NowPlayingFailure(player: player)
                progress
                controls
                HStack(spacing: 8) {
                    Button { showQueue = true } label: {
                        Label("Warteschlange (\(music.queue.upcoming.count))", systemImage: "list.bullet")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain).glassSurface(Capsule())
                    SleepTimerMenu(player: player)
                }
                lyricsSection(width: w)
            }
        }
    }

    @ViewBuilder private func lyricsSection(width w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Liedtext").font(.headline)
            switch music.lyricsState {
            case .idle, .loading: ProgressView().frame(maxWidth: .infinity)
            case .loaded:
                if let l = music.lyrics {
                    Text(l.text).font(.body).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(width: w, alignment: .leading)
                    if let source = l.source { Text(source).font(.caption).foregroundStyle(GT.secondaryText) }
                }
            case .none: Text("Für diesen Titel gibt es keinen Liedtext.").font(.subheadline).foregroundStyle(GT.secondaryText)
            case .failed:
                Text("Der Liedtext konnte nicht geladen werden.").font(.subheadline).foregroundStyle(GT.secondaryText)
                Button("Erneut versuchen") { Task { await music.loadLyrics(retry: true) } }
            }
        }
        .frame(width: w, alignment: .leading).padding(.top, 8)
    }

    private var progress: some View { NowPlayingProgress(player: player) }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { music.toggleShuffle() } label: {
                Image(systemName: "shuffle").foregroundStyle(music.queue.shuffle ? GT.accent : GT.secondaryText).frame(maxWidth: .infinity, minHeight: 56)
            }.accessibilityLabel(music.queue.shuffle ? "Zufall aus" : "Zufall an")
            Button { music.previous() } label: { Image(systemName: "backward.fill").font(.title2).frame(maxWidth: .infinity, minHeight: 56) }
                .accessibilityLabel("Vorheriger Titel")
            NowPlayingPlayButton(player: player)
            Button { music.next() } label: { Image(systemName: "forward.fill").font(.title2).frame(maxWidth: .infinity, minHeight: 56) }
                .accessibilityLabel("Nächster Titel")
            Button { music.cycleRepeat() } label: {
                Image(systemName: music.queue.repeatMode == .one ? "repeat.1" : "repeat")
                    .foregroundStyle(music.queue.repeatMode == .off ? GT.secondaryText : GT.accent).frame(maxWidth: .infinity, minHeight: 56)
            }.accessibilityLabel("Wiederholen")
                .accessibilityValue(music.queue.repeatMode == .off ? "Aus" : music.queue.repeatMode == .one ? "Ein Titel" : "Alle")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 8).glassSurface(Capsule())
    }

    static func time(_ ms: Double) -> String {
        VideoRow.format(Int64(max(0, ms / 1000)))
    }
}

/// Fortschrittsleiste als eigenes Blatt: nur sie zeichnet sich bei jedem Positions-Tick neu.
private struct NowPlayingProgress: View {
    @ObservedObject var player: PlayerManager
    @ObservedObject private var clock: PlaybackClock
    @EnvironmentObject private var app: AppModel
    @State private var scrubbing: Double?
    init(player: PlayerManager) { self.player = player; clock = player.clock }
    var body: some View {
        let total = Double(max(1, clock.durationMs))
        VStack(spacing: 2) {
            Slider(value: Binding(get: { scrubbing ?? Double(clock.positionMs) }, set: { scrubbing = $0 }), in: 0...total) { editing in
                if !editing, let s = scrubbing { player.seek(toMs: Int64(s)); SleepTimer.shared.touch(); scrubbing = nil }
            }.disabled(clock.durationMs <= 0).accessibilityLabel("Position")
            HStack {
                Text(NowPlayingView.time(scrubbing ?? Double(clock.positionMs)))
                Spacer()
                Text(NowPlayingView.time(Double(clock.durationMs)))
            }.font(.caption.monospacedDigit()).foregroundStyle(GT.secondaryText)
            if app.showStats, let d = player.durationDiag { Text(d).font(.caption2).foregroundStyle(GT.secondaryText).multilineTextAlignment(.center) }
        }
    }
}

private struct NowPlayingPlayButton: View {
    @ObservedObject var player: PlayerManager
    var body: some View {
        Button { player.toggle() } label: { PlayPauseIcon(state: player.state).font(.system(size: 40)).frame(maxWidth: .infinity, minHeight: 64) }
            .accessibilityLabel(player.state == .playing ? "Pause" : "Abspielen")
    }
}

private struct NowPlayingFailure: View {
    @ObservedObject var player: PlayerManager
    var body: some View {
        if case .failed = player.state {
            Text("Der Titel lässt sich nicht abspielen. Tippe auf „Nächster Titel“ oder versuche es später erneut.")
                .font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
        }
    }
}

/// AirPlay-Ausgabe wählen (System-Auswahl).
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(); v.tintColor = .label; v.activeTintColor = UIColor(GT.accent); return v
    }
    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

/// Warteschlange: laufender Titel, kommende Titel. Antippen springt dorthin, Wischen entfernt, „Bearbeiten“ erlaubt Umsortieren.
struct QueueView: View {
    @EnvironmentObject var music: MusicModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let song = music.queue.current {
                    Section("Läuft jetzt") { row(song) }
                }
                Section("Als Nächstes") {
                    if music.queue.upcoming.isEmpty {
                        Text("Nichts in der Warteschlange.").foregroundStyle(GT.secondaryText)
                    }
                    ForEach(music.queue.upcoming.keyed(by: \.videoId)) { entry in
                        let i = entry.offset, s = entry.element
                        Button { music.jumpToQueue(i) } label: { row(s) }.buttonStyle(.plain)
                            .swipeActions { Button("Entfernen", role: .destructive) { music.removeFromQueue(at: i) } }
                    }
                    .onMove { music.moveInQueue(from: $0, to: $1) }
                }
            }
            .navigationTitle("Warteschlange")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Fertig") { dismiss() } }
            }
        }
        .tint(GT.accent)
    }

    private func row(_ s: MusicSong) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: s.thumbnailUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading) {
                Text(s.title).lineLimit(1)
                if let a = s.artists { Text(a).font(.caption).foregroundStyle(GT.secondaryText).lineLimit(1) }
            }
            Spacer(minLength: 0)
        }.contentShape(Rectangle())
    }
}

/// Album, Playlist oder Interpret: Kopf, Titel zum Abspielen und weitere Abschnitte (Alben, Ähnliches).
struct MusicDetailView: View {
    @EnvironmentObject var music: MusicModel
    let collection: MusicCollection
    @State private var detail: MusicDetail?
    @State private var error: String?
    @StateObject private var downloads = DownloadsModel()
    @ObservedObject private var gate = KidsGate.shared

    var body: some View {
        List {
            if let error {
                Text(error).font(.subheadline).foregroundStyle(GT.secondaryText)
                if detail == nil { Button("Erneut versuchen") { self.error = nil; Task { await load() } } }
            }
            if let d = detail {
                Section {
                    HStack(spacing: 12) {
                        AsyncImage(url: URL(string: d.thumbnailUrl ?? collection.thumbnailUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                            .frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading) {
                            Text(d.title.isEmpty ? collection.title : d.title).font(.headline)
                            if let s = d.subtitle { Text(s).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    if !d.tracks.isEmpty {
                        Button { music.play(d.tracks, index: 0) } label: { Label("Alle abspielen", systemImage: "play.fill") }
                        if !gate.active { Button { downloads.enqueue(songs: d.tracks) } label: { Label("Alle herunterladen (\(d.tracks.count))", systemImage: "arrow.down.circle") } }
                    }
                }
                if !d.tracks.isEmpty {
                    Section("Titel") {
                        ForEach(d.tracks.keyed(by: \.videoId)) { entry in
                            let i = entry.offset, t = entry.element
                            Button { music.play(d.tracks, index: i) } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(t.title).lineLimit(1)
                                        if let a = t.artists { Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    }
                                    Spacer(minLength: 0)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            .overlay(alignment: .trailing) {
                                Image(systemName: "heart.fill").foregroundStyle(GT.accent).opacity(music.isFavorite(t) ? 1 : 0)
                                    .accessibilityHidden(!music.isFavorite(t)).allowsHitTesting(false)
                            }
                            .swipeActions(edge: .trailing) {
                                Button { music.toggleFavorite(t) } label: {
                                    Label(music.isFavorite(t) ? "Gefällt mir nicht mehr" : "Gefällt mir", systemImage: music.isFavorite(t) ? "heart.slash" : "heart")
                                }.tint(GT.accent)
                                if !gate.active { Button { downloads.enqueue(songs: [t]) } label: { Label("Herunterladen", systemImage: "arrow.down.circle") }.tint(.blue) }
                            }
                            .contextMenu {
                                SongQueueActions(song: t, music: music)
                                if !gate.active { Button { downloads.enqueue(songs: [t]) } label: { Label("Herunterladen", systemImage: "arrow.down.circle") } }
                            }
                        }
                    }
                }
                ForEach(d.sections.keyed(by: \.listKey)) { row in
                    let section = row.element
                    Section(section.title) {
                        ForEach(section.items.keyed(by: \.key)) { entry in
                            let item = entry.element
                            switch item {
                            case .collection(let c):
                                NavigationLink(value: c) { Text(c.title).lineLimit(1) }
                                    .contextMenu { collectionDownload(c, downloads: downloads, music: music) }
                            case .song(let s):
                                Button(s.title) { music.play([s]) }.buttonStyle(.plain)
                                    .contextMenu {
                                        SongQueueActions(song: s, music: music)
                                        if !gate.active { Button { downloads.enqueue(songs: [s]) } label: { Label("Herunterladen", systemImage: "arrow.down.circle") } }
                                    }
                            }
                        }
                    }
                }
            }
        }
        .overlay { if detail == nil && error == nil { ProgressView() } }
        .navigationTitle(collection.title)
        .navigationBarTitleDisplayMode(.inline)
        .downloadNotice(downloads)
        .task { if detail == nil { await load() } }
    }

    private func load() async {
        do {
            let d = try await music.detail(collection.browseId)
            detail = d
            if d.tracks.isEmpty && d.sections.isEmpty { error = "Keine Inhalte gefunden." }
        } catch { self.error = GTError.text(error) }
    }
}


/// Lieblingssongs: alle gelikten Titel, neueste zuerst; „Alle abspielen“ und Zufallswiedergabe.
struct FavoriteSongsView: View {
    @EnvironmentObject var music: MusicModel
    @ObservedObject private var gate = KidsGate.shared
    @StateObject private var downloads = DownloadsModel()

    var body: some View {
        List {
            if music.favorites.isEmpty {
                Text("Noch keine Lieblingssongs. Tippe im Player auf das Herz oder wische bei einem Titel nach links.")
                    .foregroundStyle(GT.secondaryText).listRowBackground(GT.background)
            } else {
                Button { music.play(music.favorites, index: 0) } label: { Label("Alle abspielen", systemImage: "play.fill") }
                if !gate.active { Button { downloads.enqueue(songs: music.favorites) } label: { Label("Alle herunterladen (\(music.favorites.count))", systemImage: "arrow.down.circle") } }
                ForEach(music.favorites, id: \.videoId) { s in
                    Button { music.play(music.favorites, index: music.favorites.firstIndex(of: s) ?? 0) } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: URL(string: s.thumbnailUrl ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                                .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading) {
                                Text(s.title).lineLimit(1)
                                if let a = s.artists { Text(a).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .swipeActions { Button("Entfernen", role: .destructive) { music.toggleFavorite(s) } }
                    .contextMenu {
                        SongQueueActions(song: s, music: music)
                        if !gate.active { Button { downloads.enqueue(songs: [s]) } label: { Label("Herunterladen", systemImage: "arrow.down.circle") } }
                    }
                }
            }
        }
        .gtList()
        .navigationTitle("Lieblingssongs")
        .downloadNotice(downloads)
        .task { await music.reloadFavorites() }
    }
}
