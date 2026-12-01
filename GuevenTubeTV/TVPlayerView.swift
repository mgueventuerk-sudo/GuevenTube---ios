import SwiftUI
import AVKit
import GuevenCore

struct TVAVPlayer: UIViewControllerRepresentable {
    let player: PlayerManager
    /// Titel der Überspringen-Aktion (nil = kein Segment aktiv). Liegt im Menü der Transportleiste, weil dort der Fokus liegt.
    var skipTitle: String?
    var onSkip: () -> Void = {}

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player.player
        vc.updatesNowPlayingInfoCenter = false  // Infos schreibt PlayerManager selbst
        vc.showsPlaybackControls = true
        apply(to: vc)
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) { apply(to: vc) }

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

    private var isMusic: Bool { music.queue.current != nil && music.queue.current?.videoId == app.current?.videoId }

    var body: some View {
        ZStack {
            TVBackdrop()
            if isMusic { TVNowPlayingView(player: player) }
            else {
                TVAVPlayer(player: player, skipTitle: app.skipPrompt.map { "\($0.category.displayName) überspringen" }, onSkip: { app.skipPrompted() }).ignoresSafeArea()
            }
            if let e = app.playbackError {
                VStack(spacing: 20) {
                    Text(e).font(.title3).multilineTextAlignment(.center)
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

/// Nur-Ton-Ansicht für Musik: großes Cover, Titel, Fortschritt, Warteschlange. Fernbedienung: Play/Pause, links/rechts = Titel, hoch/runter = ±10 s.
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
    @ObservedObject var player: PlayerManager
    @EnvironmentObject var music: MusicModel
    @ObservedObject private var sleep = TVSleepTimer.shared
    @State private var showLyrics = false

    static func clock(_ ms: Int64) -> String { TVVideoCard.format(max(0, ms) / 1000) }

    var body: some View {
        let song = music.queue.current
        HStack(alignment: .top, spacing: 60) {
            VStack(spacing: 24) {
                TVThumb(url: song?.thumbnailUrl, aspect: 1).frame(width: 560, height: 560)
                Text(song?.title ?? "").font(.title2.bold()).lineLimit(2).multilineTextAlignment(.center)
                Text(song?.artists ?? "").font(.title3).foregroundStyle(.secondary).lineLimit(1)
                VStack(spacing: 6) {
                    ProgressView(value: Double(player.positionMs), total: Double(max(1, player.durationMs))).tint(GT.accent)
                    HStack {
                        Text(Self.clock(player.positionMs)); Spacer(); Text(Self.clock(player.durationMs))
                    }.font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }.frame(width: 560)
                HStack(spacing: 14) {
                    Button { music.toggleShuffle() } label: { Image(systemName: "shuffle").foregroundStyle(music.queue.shuffle ? GT.accent : .primary) }.accessibilityLabel("Zufall")
                    Button { music.previous() } label: { Image(systemName: "backward.fill") }.accessibilityLabel("Vorheriger Titel")
                    Button { player.toggle() } label: { Image(systemName: player.state == .playing ? "pause.fill" : "play.fill") }.accessibilityLabel(player.state == .playing ? "Pause" : "Wiedergabe")
                    Button { music.next() } label: { Image(systemName: "forward.fill") }.accessibilityLabel("Nächster Titel")
                    Button { showLyrics.toggle(); if showLyrics { Task { await music.loadLyrics() } } } label: { Image(systemName: "text.quote").foregroundStyle(showLyrics ? GT.accent : .primary) }.accessibilityLabel("Songtext")
                    Menu {
                        ForEach([15, 30, 45, 60], id: \.self) { m in Button("\(m) Minuten") { sleep.set(minutes: m, player: player) } }
                        Button("Aus", role: .destructive) { sleep.set(minutes: nil, player: player) }
                    } label: { Image(systemName: sleep.endsAt == nil ? "moon.zzz" : "moon.zzz.fill").foregroundStyle(sleep.endsAt == nil ? .primary : GT.accent) }
                    .accessibilityLabel("Schlaf-Timer")
                    if let end = sleep.endsAt, end > .now {
                        Text(timerInterval: Date.now...end, countsDown: true).font(.subheadline).monospacedDigit().foregroundStyle(GT.accent)
                    }
                    Button { music.cycleRepeat() } label: { Image(systemName: music.queue.repeatMode == .one ? "repeat.1" : "repeat").foregroundStyle(music.queue.repeatMode == .off ? .primary : GT.accent) }.accessibilityLabel("Wiederholen")
                }
                .buttonStyle(TVIconStyle())
            }
            .frame(width: 600)
            if showLyrics {
                ScrollView {
                    Group {
                        switch music.lyricsState {
                        case .loaded: Text(music.lyrics?.text ?? "").font(.title3)
                        case .loading, .idle: ProgressView()
                        case .none: Text("Kein Songtext verfügbar.").foregroundStyle(.secondary)
                        case .failed: Text("Songtext konnte nicht geladen werden.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .onChange(of: song?.videoId) { _, _ in Task { await music.loadLyrics() } }
            } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Als Nächstes").tvSection()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(music.queue.upcoming.prefix(30).enumerated()), id: \.offset) { i, s in
                            Button { music.jumpToQueue(i) } label: {
                                VStack(alignment: .leading) { Text(s.title).lineLimit(1); Text(s.artists ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            }.buttonStyle(TVRowStyle())
                        }
                    }.padding(10)
                }
            }
            }
        }
        .padding(80)
        .onPlayPauseCommand { player.toggle() }
        .onMoveCommand { d in
            switch d {
            case .left: music.previous()
            case .right: music.next()
            case .up: player.skip(byMs: 10_000)
            case .down: player.skip(byMs: -10_000)
            @unknown default: break
            }
        }
    }
}
