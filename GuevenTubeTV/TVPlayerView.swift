import SwiftUI
import AVKit
import GuevenCore

struct TVAVPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.showsPlaybackControls = true
        return vc
    }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}

struct TVPlayerView: View {
    @ObservedObject var player: PlayerManager
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var music: MusicModel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TVAVPlayer(player: player.player).ignoresSafeArea()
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
        }
        .onExitCommand { app.showPlayer = false }
    }
}
