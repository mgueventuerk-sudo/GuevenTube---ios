import SwiftUI
import AVKit
import GuevenCore

struct TVAVPlayer: UIViewControllerRepresentable {
    let player: PlayerManager
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player.player
        vc.showsPlaybackControls = true
        let rates: [UIAction] = [0.75, 1.0, 1.25, 1.5, 2.0].map { r in
            UIAction(title: r == 1.0 ? "Normal" : "\(r)x") { _ in player.setRate(Float(r)) }
        }
        vc.transportBarCustomMenuItems = [UIMenu(title: "Tempo", image: UIImage(systemName: "speedometer"), children: rates)]
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}

struct TVPlayerView: View {
    @ObservedObject var player: PlayerManager
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel

    private var isMusic: Bool { music.queue.current != nil && music.queue.current?.videoId == app.current?.videoId }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if isMusic { TVNowPlayingView(player: player) }
            else { TVAVPlayer(player: player).ignoresSafeArea() }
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
                    Button { app.skipPrompted() } label: { Label("\(skip.category.displayName) überspringen", systemImage: "forward.end.fill").padding(10) }
                }.padding(80) }
            }
        }
        .onExitCommand { app.showPlayer = false }
    }
}

/// Nur-Ton-Ansicht für Musik: großes Cover, Titel, Fortschritt, Warteschlange. Fernbedienung: Play/Pause, links/rechts = Titel, hoch/runter = ±10 s.
struct TVNowPlayingView: View {
    @ObservedObject var player: PlayerManager
    @EnvironmentObject var music: MusicModel

    var body: some View {
        let song = music.queue.current
        HStack(alignment: .top, spacing: 60) {
            VStack(spacing: 24) {
                AsyncImage(url: URL(string: song?.thumbnailUrl ?? "")) { phase in
                    if case .success(let image) = phase { image.resizable().aspectRatio(contentMode: .fill) } else { GT.surface }
                }
                .frame(width: 560, height: 560).clipped().clipShape(RoundedRectangle(cornerRadius: 24))
                Text(song?.title ?? "").font(.title2.bold()).lineLimit(2).multilineTextAlignment(.center)
                Text(song?.artists ?? "").font(.title3).foregroundStyle(.secondary).lineLimit(1)
                ProgressView(value: Double(player.positionMs), total: Double(max(1, player.durationMs))).frame(width: 560)
                HStack(spacing: 30) {
                    Button { music.toggleShuffle() } label: { Image(systemName: "shuffle").foregroundStyle(music.queue.shuffle ? GT.accent : .primary) }
                    Button { music.previous() } label: { Image(systemName: "backward.fill") }
                    Button { player.toggle() } label: { Image(systemName: player.state == .playing ? "pause.fill" : "play.fill") }
                    Button { music.next() } label: { Image(systemName: "forward.fill") }
                    Button { music.cycleRepeat() } label: { Image(systemName: music.queue.repeatMode == .one ? "repeat.1" : "repeat").foregroundStyle(music.queue.repeatMode == .off ? .primary : GT.accent) }
                }
            }
            .frame(width: 600)
            VStack(alignment: .leading, spacing: 8) {
                Text("Als Nächstes").font(.title3.weight(.semibold))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(music.queue.upcoming.prefix(30).enumerated()), id: \.offset) { i, s in
                            Button { music.jumpToQueue(i) } label: {
                                VStack(alignment: .leading) { Text(s.title).lineLimit(1); Text(s.artists ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                            }.buttonStyle(.card)
                        }
                    }.padding(10)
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
