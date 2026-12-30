import SwiftUI
import AVKit
import GuevenCore

/// Eine Bildfläche für die ganze App: Player und Mini-Leiste hängen dieselbe `AVPlayerLayer` um, darum bleibt
/// Bild-in-Bild beim Minimieren erhalten.
@MainActor
final class VideoSurface: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = VideoSurface()

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    let view = LayerView()
    private var pip: AVPictureInPictureController?
    private weak var manager: PlayerManager?
    /// „Zurück“ im Bild-in-Bild-Fenster: Der Player-Bildschirm muss wieder erscheinen.
    var onRestore: () -> Void = {}

    func bind(_ manager: PlayerManager) {
        guard self.manager !== manager else { return }
        self.manager = manager
        view.playerLayer.player = manager.player
        view.playerLayer.videoGravity = .resizeAspect
        view.isUserInteractionEnabled = false
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: view.playerLayer) else { return }
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pip = controller
    }

    static var supportsPictureInPicture: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    func togglePictureInPicture() {
        guard let pip else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        manager?.pictureInPictureOwner = controller
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        manager?.pictureInPictureOwner = nil
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        manager?.pictureInPictureOwner = nil
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        onRestore()
        // Erst melden, wenn der Player-Bildschirm steht, sonst springt das Bild ins Leere.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { done(true) }
    }
}

/// Zeigt die gemeinsame Bildfläche; `active` sagt, ob diese Stelle sie gerade haben darf.
struct VideoSurfaceView: UIViewRepresentable {
    let manager: PlayerManager
    let active: Bool

    final class Container: UIView {
        var active = false

        func adopt() {
            let surface = VideoSurface.shared.view
            guard active, window != nil, surface.superview !== self else { return }
            surface.frame = bounds
            addSubview(surface)
        }

        override func didMoveToWindow() { super.didMoveToWindow(); adopt() }

        override func layoutSubviews() {
            super.layoutSubviews()
            let surface = VideoSurface.shared.view
            if surface.superview === self { surface.frame = bounds }
        }
    }

    func makeUIView(context: Context) -> Container {
        VideoSurface.shared.bind(manager)
        let container = Container()
        container.active = active
        return container
    }

    func updateUIView(_ container: Container, context: Context) {
        container.active = active
        container.adopt()
    }
}

/// Zeitleiste mit SponsorBlock-Segmenten und Kapitelmarken.
struct SegmentScrubber: View {
    let positionMs: Int64
    let durationMs: Int64
    var segments: [SponsorSegment] = []
    var modes: [SponsorCategory: SkipMode] = [:]
    var chapters: [Chapter] = []
    @Binding var dragMs: Int64?
    let seek: (Int64) -> Void

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let total = Double(max(1, durationMs))
            let x = { (ms: Int64) -> CGFloat in width * CGFloat(min(1, max(0, Double(ms) / total))) }
            let current = dragMs ?? positionMs
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.3)).frame(height: 4)
                Capsule().fill(GT.accent).frame(width: x(current), height: 4)
                ForEach(segments.filter { modes[$0.category] != .disabled }, id: \.uuid) { segment in
                    Rectangle().fill(Color(argb: segment.category.colorArgb))
                        .frame(width: max(2, x(segment.endMs) - x(segment.startMs)), height: 4)
                        .offset(x: x(segment.startMs))
                }
                ForEach(chapters.filter { $0.startMs > 0 }, id: \.startMs) { chapter in
                    Rectangle().fill(Color.black).frame(width: 2, height: 4).offset(x: x(chapter.startMs))
                }
                Circle().fill(GT.accent).frame(width: 14, height: 14).offset(x: x(current) - 7)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragMs = Int64(Double(min(1, max(0, $0.location.x / width))) * total) }
                .onEnded { _ in if let target = dragMs { seek(target) }; dragMs = nil })
        }
        .frame(height: GT.Metric.touch)
        .disabled(durationMs <= 0)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue("\(VideoRow.format(positionMs / 1000)) von \(VideoRow.format(durationMs / 1000))")
        .accessibilityAdjustableAction { direction in
            seek(max(0, min(durationMs, positionMs + (direction == .increment ? 10_000 : -10_000))))
        }
    }
}

private extension Color {
    init(argb: UInt32) {
        self.init(.sRGB, red: Double((argb >> 16) & 0xFF) / 255, green: Double((argb >> 8) & 0xFF) / 255,
                  blue: Double(argb & 0xFF) / 255, opacity: 1)
    }
}

/// Alles, was das Bedienfeld außer dem Player braucht.
struct PlayerOSDModel {
    var segments: [SponsorSegment] = []
    var modes: [SponsorCategory: SkipMode] = [:]
    var chapters: [Chapter] = []
    var isLive = false
    /// „Nur Ton“: Es gibt kein Bild zu verdecken, die Steuerung bleibt stehen.
    var alwaysVisible = false
    /// `nil` = Qualitätswahl nicht möglich (live, lokale Datei, nur Ton).
    var quality: (selected: Int?, choose: (Int?) -> Void)? = nil
}

/// Eigenes Bedienfeld über dem Bild: Tippen blendet ein und aus, Doppeltippen links/rechts springt 10 s.
struct PlayerOSD: View {
    let player: PlayerManager
    let model: PlayerOSDModel
    @Binding var visible: Bool
    var bottomInset: CGFloat = 0
    var sideInsets: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    @State private var interaction = 0

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                tapZone(skip: -10_000)
                tapZone(skip: 10_000)
            }
            // Eigene Blätter: nur sie zeichnen sich bei Zustands- bzw. Positionswechseln neu.
            OSDTransport(player: player, visible: visible, interaction: $interaction)
            VStack {
                Spacer()
                OSDTimeline(player: player, clock: player.clock, model: model, interaction: $interaction)
                    .padding(.leading, 12 + sideInsets.leading).padding(.trailing, 4 + sideInsets.trailing)
                    .padding(.bottom, bottomInset)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            }
            .opacity(shown ? 1 : 0).allowsHitTesting(shown)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .animation(.easeOut(duration: 0.2), value: visible)
        .modifier(AutoHide(player: player, visible: $visible, enabled: !model.alwaysVisible, interaction: interaction))
    }

    private var shown: Bool { visible || model.alwaysVisible }

    private func tapZone(skip: Int64) -> some View {
        Color.clear.contentShape(Rectangle())
            .onTapGesture(count: 2) { player.skip(byMs: skip); interaction += 1 }
            .onTapGesture { visible.toggle(); interaction += 1 }
            .accessibilityHidden(true)
    }
}

/// Blendet das Bedienfeld während der Wiedergabe nach 3 s aus; nie mit VoiceOver.
private struct AutoHide: ViewModifier {
    @ObservedObject var player: PlayerManager
    @Binding var visible: Bool
    let enabled: Bool
    let interaction: Int

    func body(content: Content) -> some View {
        content.task(id: "\(visible)|\(interaction)|\(player.state == .playing)|\(enabled)") {
            guard enabled else { return }
            guard player.state == .playing else { visible = true; return }
            guard visible, !UIAccessibility.isVoiceOverRunning else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { visible = false }
        }
    }
}

private struct OSDTransport: View {
    @ObservedObject var player: PlayerManager
    let visible: Bool
    @Binding var interaction: Int

    var body: some View {
        if player.isBuffering {
            ProgressView().tint(.white).controlSize(.large).accessibilityLabel("Lädt")
        } else if player.state != .loading {
            HStack(spacing: 36) {
                button("gobackward.10", "10 Sekunden zurück") { player.skip(byMs: -10_000) }
                Button { player.toggle(); interaction += 1 } label: {
                    PlayPauseIcon(state: player.state).font(.system(size: 40)).frame(width: 64, height: 64)
                }
                .accessibilityLabel(player.state == .playing ? "Pause" : "Abspielen")
                button("goforward.10", "10 Sekunden vor") { player.skip(byMs: 10_000) }
            }
            .shadow(radius: 4)
            .opacity(visible || player.state != .playing ? 1 : 0)
            .allowsHitTesting(visible || player.state != .playing)
        }
    }

    private func button(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button { action(); interaction += 1 } label: {
            Image(systemName: symbol).font(.title2).frame(width: GT.Metric.touch, height: GT.Metric.touch)
        }
        .accessibilityLabel(label)
    }
}

private struct OSDTimeline: View {
    let player: PlayerManager
    @ObservedObject var clock: PlaybackClock
    let model: PlayerOSDModel
    @Binding var interaction: Int
    @State private var dragMs: Int64?
    @State private var rate: Float = 1

    var body: some View {
        HStack(spacing: 8) {
            if model.isLive {
                Text("LIVE").font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3).background(GT.accentFill, in: Capsule())
                Spacer()
            } else {
                Text(VideoRow.format((dragMs ?? clock.positionMs) / 1000)).font(.caption.monospacedDigit())
                SegmentScrubber(positionMs: clock.positionMs, durationMs: clock.durationMs, segments: model.segments,
                                modes: model.modes, chapters: model.chapters, dragMs: $dragMs) { player.seek(toMs: $0); SleepTimer.shared.touch(); interaction += 1 }
                Text(VideoRow.format(clock.durationMs / 1000)).font(.caption.monospacedDigit())
            }
            settingsMenu
            if VideoSurface.supportsPictureInPicture && !model.alwaysVisible {
                Button { VideoSurface.shared.togglePictureInPicture() } label: {
                    Image(systemName: "pip.enter").frame(width: 36, height: GT.Metric.touch)
                }
                .accessibilityLabel("Bild-in-Bild")
            }
            AirPlayButton().frame(width: 36, height: GT.Metric.touch)
        }
        .onAppear { rate = player.player.defaultRate > 0 ? player.player.defaultRate : 1 }
        .onReceive(player.player.publisher(for: \.defaultRate).receive(on: DispatchQueue.main)) { if $0 > 0 { rate = $0 } }
    }

    private var settingsMenu: some View {
        Menu {
            Picker("Tempo", selection: Binding(get: { rate }, set: { player.setRate($0); rate = $0; interaction += 1 })) {
                ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { Text(String(format: "%g×", $0)).tag($0) }
            }
            .pickerStyle(.menu)
            if let quality = model.quality {
                Picker("Qualität", selection: Binding(get: { quality.selected }, set: { quality.choose($0) })) {
                    Text("Standard").tag(Int?.none)
                    ForEach([1080, 720, 480, 360], id: \.self) { Text("bis \($0)p").tag(Int?.some($0)) }
                }
                .pickerStyle(.menu)
            }
        } label: {
            Image(systemName: "gearshape").frame(width: 36, height: GT.Metric.touch)
        }
        .accessibilityLabel("Tempo und Qualität")
    }
}
