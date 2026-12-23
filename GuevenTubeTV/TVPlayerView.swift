import SwiftUI
import AVKit
import GuevenCore

struct TVAVPlayer: UIViewControllerRepresentable {
    let player: PlayerManager
    /// Titel der Überspringen-Aktion (nil = kein Segment aktiv). Liegt im Menü der Transportleiste, weil dort der Fokus liegt.
    var skipTitle: String?
    var onSkip: () -> Void = {}

    /// Merkt sich den zuletzt gesetzten Titel: Das Menü wird nur bei Änderung neu gesetzt, nicht bei jeder SwiftUI-Aktualisierung (sonst Fokusverlust).
    final class Coordinator { var applied = false; var skipTitle: String? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player.player
        vc.showsPlaybackControls = true
        apply(to: vc)
        context.coordinator.applied = true; context.coordinator.skipTitle = skipTitle
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        guard !context.coordinator.applied || context.coordinator.skipTitle != skipTitle else { return }
        apply(to: vc)
        context.coordinator.applied = true; context.coordinator.skipTitle = skipTitle
    }

    private func apply(to vc: AVPlayerViewController) {
        let rates: [UIAction] = [0.75, 1.0, 1.25, 1.5, 2.0].map { r in
            UIAction(title: r == 1.0 ? "Normal" : "\(r)x") { _ in player.setRate(Float(r)) }
        }
        var items: [UIMenuElement] = []
        if let skipTitle { items.append(UIAction(title: skipTitle, image: UIImage(systemName: "forward.end.fill")) { _ in onSkip() }) }
        items.append(UIMenu(title: "Tempo", image: UIImage(systemName: "speedometer"), children: rates))
        vc.transportBarCustomMenuItems = items
    }
}

struct TVPlayerView: View {
    @ObservedObject var player: PlayerManager
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel

    private var isMusic: Bool { app.isMusicPlayback(of: music.queue.current?.videoId) }
    /// Auflösungsfehler oder abgelehnter Strom (wie auf dem iPhone); sonst blieb der Player ohne Hinweis bei 0:00 stehen.
    private var failureText: String? {
        if let e = app.playbackError { return e }
        if case .failed(let m) = player.state { return m }
        return nil
    }

    var body: some View {
        ZStack {
            TVBackdrop()
            if isMusic { TVNowPlayingView(player: player) }
            // Im Fehlerfall ohne Videoansicht: Sie füllt den Bildschirm und behielte den Fokus, die Tasten wären nicht anwählbar.
            else if failureText == nil {
                TVAVPlayer(player: player, skipTitle: app.skipPrompt.map { "\($0.category.displayName) überspringen" }, onSkip: { app.skipPrompted() }).ignoresSafeArea()
            }
            if let e = failureText {
                VStack(spacing: 20) {
                    Text(e).font(.callout).lineLimit(14).multilineTextAlignment(.center)
                    HStack {
                        Button("Neu auflösen") { app.reresolve(force: true) }
                        Button("Schließen") { app.showPlayer = false }
                    }
                }.padding(40).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
            } else if player.state == .idle || player.state == .loading {
                ProgressView().scaleEffect(2)
            }
            if let skip = app.skipPrompt {
                VStack { Spacer(); HStack { Spacer()
                    Label("\(skip.category.displayName): Menü in der Steuerleiste → Überspringen", systemImage: "forward.end.fill")
                        .font(.callout).padding(.horizontal, 20).padding(.vertical, 12).background(.ultraThinMaterial, in: Capsule())
                }.padding(80) }.allowsHitTesting(false)
            }
        }
        .onExitCommand { app.showPlayer = false }
    }
}

/// Nur-Ton-Ansicht für Musik: großes Cover, Titel, Fortschritt, Warteschlange. Fernbedienung: Play/Pause; links/rechts/hoch/runter bewegen
/// den Fokus zwischen den Tasten und der Warteschlange (Titelwechsel über die Vor/Zurück-Tasten).
/// Schlaf-Timer: pausiert die Wiedergabe nach der gewählten Zeit (nur Apple TV; auf dem iPhone gibt es ihn nicht).
@MainActor
final class TVSleepTimer: ObservableObject {
    static let shared = TVSleepTimer()
    @Published private(set) var endsAt: Date?
    private var task: Task<Void, Never>?
    func set(minutes: Int?, player: PlayerManager) {
        task?.cancel(); endsAt = nil
        guard let minutes else { return }
        endsAt = Date().addingTimeInterval(Double(minutes) * 60)
        task = Task { [weak self, weak player] in
            try? await Task.sleep(nanoseconds: UInt64(minutes) * 60 * 1_000_000_000)
            guard !Task.isCancelled else { return }
            player?.pause(); self?.endsAt = nil
        }
    }
}

struct TVNowPlayingView: View {
    // Kein @ObservedObject: Position/Zustand ändern sich mehrmals pro Sekunde und würden sonst die ganze Ansicht (Queue) neu zeichnen.
    let player: PlayerManager
    @EnvironmentObject var music: MusicModel
    @ObservedObject private var sleep = TVSleepTimer.shared
    @State private var showLyrics = false
    private enum Control: Hashable { case shuffle, previous, play, next, lyrics, sleep, repeatMode }
    @FocusState private var control: Control?

    private var captionText: String? {
        switch control {
        case .shuffle: return music.queue.shuffle ? "Zufallswiedergabe: an" : "Zufallswiedergabe: aus"
        case .lyrics: return showLyrics ? "Songtext ausblenden" : "Songtext anzeigen"
        case .sleep: return "Schlaf-Timer: pausiert die Wiedergabe nach der gewählten Zeit"
        case .repeatMode:
            switch music.queue.repeatMode { case .off: return "Wiederholen: aus"; case .one: return "Wiederholen: aktueller Titel"; default: return "Wiederholen: alle Titel" }
        default: return nil
        }
    }

    @ViewBuilder private var caption: some View {
        if let text = captionText { Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
        else if let end = sleep.endsAt, end > .now {
            HStack(spacing: 8) { Image(systemName: "moon.zzz.fill"); Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit() }
                .font(.callout).foregroundStyle(GT.accent)
        } else { Text(" ").font(.callout) }
    }

    /// Zeilen mit Titel-Kennung statt Index: Nach einem Sprung in der Warteschlange folgt der Fokus dem Titel (doppelte Titel werden nummeriert).
    private var upcomingRows: [(id: String, index: Int, song: MusicSong)] {
        var seen: [String: Int] = [:]
        return music.queue.upcoming.prefix(30).enumerated().map { i, s in
            let n = seen[s.videoId, default: 0]; seen[s.videoId] = n + 1
            return (id: "\(s.videoId)#\(n)", index: i, song: s)
        }
    }

    static func clock(_ ms: Int64) -> String { TVVideoCard.format(max(0, ms) / 1000) }

    var body: some View {
        let song = music.queue.current
        HStack(alignment: .top, spacing: 60) {
            VStack(spacing: 24) {
                TVThumb(url: MusicCover.hiRes(song?.thumbnailUrl), aspect: 1).frame(width: 420, height: 420)
                Text(song?.title ?? "").font(.title2.bold()).lineLimit(2).multilineTextAlignment(.center)
                Text(song?.artists ?? "").font(.title3).foregroundStyle(.secondary).lineLimit(1)
                TVNowProgress(player: player)
                HStack(spacing: 18) {
                    Button { music.toggleShuffle() } label: { Image(systemName: "shuffle").foregroundStyle(music.queue.shuffle ? GT.accent : .primary) }
                        .focused($control, equals: .shuffle).accessibilityLabel("Zufall")
                    Button { music.previous() } label: { Image(systemName: "backward.fill") }
                        .focused($control, equals: .previous).accessibilityLabel("Vorheriger Titel")
                    TVPlayPauseButton(player: player).focused($control, equals: .play)
                    Button { music.next() } label: { Image(systemName: "forward.fill") }
                        .focused($control, equals: .next).accessibilityLabel("Nächster Titel")
                    Button { showLyrics.toggle(); if showLyrics { Task { await music.loadLyrics() } } } label: { Image(systemName: "text.quote").foregroundStyle(showLyrics ? GT.accent : .primary) }
                        .focused($control, equals: .lyrics).accessibilityLabel("Songtext")
                    Menu {
                        ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) Minuten") { sleep.set(minutes: m, player: player) } }
                        Button("Aus", role: .destructive) { sleep.set(minutes: nil, player: player) }
                    } label: { Image(systemName: sleep.endsAt == nil ? "moon.zzz" : "moon.zzz.fill").foregroundStyle(sleep.endsAt == nil ? .primary : GT.accent) }
                    .focused($control, equals: .sleep).accessibilityLabel("Schlaf-Timer")
                    Button { music.cycleRepeat() } label: { Image(systemName: music.queue.repeatMode == .one ? "repeat.1" : "repeat").foregroundStyle(music.queue.repeatMode == .off ? .primary : GT.accent) }
                        .focused($control, equals: .repeatMode).accessibilityLabel("Wiederholen")
                }
                .buttonStyle(TVIconStyle())
                // Kurzinfo zur gerade angewählten Taste (nur dort, wo das Symbol nicht für sich spricht); sonst Restzeit des Schlaf-Timers.
                caption
            }
            .frame(width: 700)
            .focusSection()
            if showLyrics {
                ScrollView {
                    Group {
                        switch music.lyricsState {
                        case .loaded: TVLyricBlocks(text: music.lyrics?.text ?? "")
                        case .loading, .idle: ProgressView()
                        case .none: Text("Kein Songtext verfügbar.").foregroundStyle(.secondary)
                        case .failed: Text("Songtext konnte nicht geladen werden.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .focusSection()
                .onChange(of: song?.videoId) { _, _ in Task { await music.loadLyrics() } }
            } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Als Nächstes").tvSection()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(upcomingRows, id: \.id) { row in
                            let s = row.song
                            Button { music.jumpToQueue(row.index) } label: {
                                VStack(alignment: .leading) { Text(s.title).lineLimit(1); Text(s.artists ?? "").font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            }.buttonStyle(TVRowStyle())
                        }
                    }.padding(10)
                }
            }
            .focusSection()
            }
        }
        .padding(80)
        .background(TVAmbient(url: MusicCover.hiRes(song?.thumbnailUrl)))
        .onPlayPauseCommand { player.toggle() }
    }
}

/// Songtext in fokussierbaren Abschnitten: Ein reiner Text lässt sich mit der Fernbedienung nicht scrollen, weil nichts den Fokus
/// annimmt. So springt der Fokus Abschnitt für Abschnitt nach unten und die Liste scrollt mit.
private struct TVLyricBlocks: View {
    let text: String
    @FocusState private var focused: Int?

    private var blocks: [String] {
        var out: [String] = []
        for para in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n") {
            let lines = para.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            for i in stride(from: 0, to: lines.count, by: 6) { out.append(lines[i..<min(i + 6, lines.count)].joined(separator: "\n")) }
        }
        return out.isEmpty ? [text] : out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                Text(block).font(.title3)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(focused == i ? Color.white.opacity(0.14) : .clear))
                    .focusable().focused($focused, equals: i)
            }
        }
    }
}

/// Fortschritt als eigenes Blatt: nur diese Zeile zeichnet sich 4-mal pro Sekunde neu.
private struct TVNowProgress: View {
    @ObservedObject var player: PlayerManager
    var body: some View {
        VStack(spacing: 6) {
            ProgressView(value: Double(player.positionMs), total: Double(max(1, player.durationMs))).tint(GT.accent)
            HStack {
                Text(TVNowPlayingView.clock(player.positionMs)); Spacer(); Text(TVNowPlayingView.clock(player.durationMs))
            }.font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            if let d = player.durationDiag { Text(d).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }.frame(width: 560)
    }
}

private struct TVPlayPauseButton: View {
    @ObservedObject var player: PlayerManager
    var body: some View {
        Button { player.toggle() } label: { Image(systemName: player.state == .playing ? "pause.fill" : "play.fill") }
            .accessibilityLabel(player.state == .playing ? "Pause" : "Wiedergabe")
    }
}

/// Weichgezeichneter Album-Hintergrund. Eigene Struct: wird nur bei neuem Cover neu berechnet, nicht bei jedem Tick.
private struct TVAmbient: View {
    let url: String?
    var body: some View {
        AsyncImage(url: URL(string: url ?? "")) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
            .blur(radius: 80).opacity(0.35).ignoresSafeArea()
    }
}
