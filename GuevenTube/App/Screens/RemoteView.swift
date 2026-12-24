import SwiftUI
import AVFoundation
import GuevenCore

/// Fernbedienung für den Android-TV: Geräte suchen/koppeln, dann Wiedergabe steuern. Apple-only, ungetestet.
struct RemoteView: View {
    @ObservedObject private var link = LinkModel.shared
    @State private var scanning = false
    @State private var text = ""
    /// Nach dem Senden wird das Feld geleert; diese Änderung darf nicht als leerer Text an den Fernseher gehen.
    @State private var skipNextTextChange = false
    @State private var forgetting: PairedDevice?
    @State private var confirmClearQueue = false
    @State private var scannedBadCode = false
    @State private var showBadCode = false

    var body: some View {
        List {
            statusSection
            if link.isConnected { controlSection; queueSection; textSection; togetherSection }
            devicesSection
        }
        .navigationTitle("Fernseher")
        .confirmationDialog("Fernseher vergessen?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible, presenting: forgetting) { tv in
            Button("„\(tv.name)“ vergessen", role: .destructive) { link.forget(tv.id) }
        } message: { _ in Text("Danach muss der Fernseher neu gekoppelt werden.") }
        .confirmationDialog("Warteschlange leeren?", isPresented: $confirmClearQueue, titleVisibility: .visible) {
            Button("Warteschlange leeren", role: .destructive) { link.clearQueue() }
        }
        .task { link.startDiscovery() }
        .onDisappear { link.stopDiscovery() }
        .alert("Kein Kopplungs-Code", isPresented: $showBadCode) {
            Button("OK", role: .cancel) {}
        } message: { Text("Dieser QR-Code stammt nicht vom Fernseher. Am Fernseher GuevenTube öffnen und den dort gezeigten Code scannen.") }
        // Erst nach dem Schließen des Blatts melden, sonst verwirft SwiftUI den Hinweis.
        .sheet(isPresented: $scanning, onDismiss: { if scannedBadCode { scannedBadCode = false; showBadCode = true } }) {
            NavigationStack {
                QRScannerView { code in
                    scanning = false
                    if let r = LinkPairUri.parse(code) { link.pair(with: r) } else { scannedBadCode = true }
                }
                .ignoresSafeArea()
                .navigationTitle("QR-Code scannen").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Abbrechen") { scanning = false } } }
            }
        }
    }

    // MARK: Abschnitte

    @ViewBuilder private var statusSection: some View {
        Section {
            switch link.connection {
            case .idle: Text("Nicht verbunden").foregroundStyle(.secondary)
            case .connecting(let n): HStack { ProgressView(); Text("Verbinde mit \(n) …") }
            case .awaitingApproval(let n, let code):
                VStack(alignment: .leading, spacing: 8) {
                    Text("Bitte am Fernseher bestätigen: \(n)")
                    Text(code).font(.system(.largeTitle, design: .monospaced).bold())
                    Text("Der Code muss auf beiden Geräten gleich sein. Danach hier bestätigen.").font(.footnote).foregroundStyle(.secondary)
                }
            case .connected(_, let n):
                HStack { Label(n, systemImage: "tv"); Spacer(); Button("Trennen") { link.disconnect() } }
            case .failed(let m): Text(m).foregroundStyle(.red)
            }
        }
    }

    private var controlSection: some View {
        let s = link.tvState
        return Section("Wiedergabe") {
            if s.videoId == nil {
                Text("Auf dem Fernseher läuft nichts.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.headline).lineLimit(2)
                    if !s.author.isEmpty { Text(s.author).font(.subheadline).foregroundStyle(.secondary) }
                }
                if s.durationMs > 0 && !s.isLive {
                    SeekBar(positionMs: s.positionMs, durationMs: s.durationMs) { link.control(LinkMessage.actionSeekTo, value: $0) }
                    HStack { Text(Self.clock(s.positionMs)); Spacer(); Text(Self.clock(s.durationMs)) }
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack(spacing: 28) {
                    Spacer()
                    Button { link.control(LinkMessage.actionSeekBy, value: -10_000) } label: { Image(systemName: "gobackward.10") }
                        .accessibilityLabel("10 Sekunden zurück")
                    Button { link.control(LinkMessage.actionToggle) } label: {
                        Image(systemName: s.isBuffering ? "hourglass" : (s.isPlaying ? "pause.circle.fill" : "play.circle.fill")).font(.system(size: 44))
                    }
                    .accessibilityLabel(s.isPlaying ? "Pause" : "Abspielen")
                    Button { link.control(LinkMessage.actionSeekBy, value: 10_000) } label: { Image(systemName: "goforward.10") }
                        .accessibilityLabel("10 Sekunden vor")
                    Button { link.control(LinkMessage.actionNext) } label: { Image(systemName: "forward.end.fill") }
                        .accessibilityLabel("Nächstes Video")
                    Spacer()
                }
                .font(.title2).buttonStyle(.borderless)
                Button("Wiedergabe beenden", role: .destructive) { link.control(LinkMessage.actionStop) }
            }
        }
    }

    @ViewBuilder private var queueSection: some View {
        let q = link.tvState.queue
        if !q.isEmpty {
            Section("Warteschlange") {
                ForEach(Array(q.enumerated()), id: \.offset) { _, v in
                    VStack(alignment: .leading) {
                        Text(v.title).lineLimit(2)
                        if let c = v.channelName { Text(c).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                Button("Warteschlange leeren", role: .destructive) { confirmClearQueue = true }
            }
        }
    }

    private var togetherSection: some View {
        Section {
            Toggle("Gemeinsam schauen (Labor)", isOn: $link.watchTogether)
        } footer: {
            Text("Das iPhone spielt dasselbe Video wie der Fernseher und folgt Position und Pause. Der Fernseher führt.")
        }
    }

    private var textSection: some View {
        Section("Text an den Fernseher") {
            TextField("Suchbegriff eingeben", text: $text)
                .submitLabel(.send)
                .onSubmit { link.sendText(text, submit: true); if !text.isEmpty { skipNextTextChange = true; text = "" } }
                .onChange(of: text) { _, new in
                    if skipNextTextChange { skipNextTextChange = false; return }
                    link.sendText(new, submit: false)
                }
        }
    }

    @ViewBuilder private var devicesSection: some View {
        let nearby = link.discovered.filter { d in !link.paired.contains { $0.id == d.tvId } }
        Section("Gekoppelte Fernseher") {
            if link.paired.isEmpty { Text("Noch keiner gekoppelt.").foregroundStyle(.secondary) }
            ForEach(link.paired, id: \.id) { tv in
                Button { link.connect(tv) } label: {
                    HStack {
                        Text(tv.name)
                        Spacer()
                        if link.discovered.contains(where: { $0.tvId == tv.id }) { Image(systemName: "wifi").foregroundStyle(.green).accessibilityLabel("Im Netz gefunden") }
                    }.contentShape(Rectangle())
                }
                .swipeActions { Button("Vergessen") { forgetting = tv }.tint(.red) }
            }
        }
        Section {
            ForEach(nearby) { tv in Button { link.pair(with: tv) } label: { Label(tv.name, systemImage: "tv") } }
            Button { scanning = true } label: { Label("QR-Code vom Fernseher scannen", systemImage: "qrcode.viewfinder") }
        } header: { Text("Neu koppeln") } footer: {
            Text("Am Fernseher GuevenTube öffnen. Beide Geräte müssen im selben WLAN sein; iOS fragt einmal nach dem Zugriff aufs lokale Netzwerk.")
        }
    }

    private static func clock(_ ms: Int64) -> String {
        let s = Int(ms / 1000)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Position des Fernsehers; ein Zug sendet beim Loslassen genau einen `seekTo`.
private struct SeekBar: View {
    let positionMs: Int64, durationMs: Int64
    let onSeek: (Int64) -> Void
    @State private var dragging: Double?

    var body: some View {
        Slider(value: Binding(get: { dragging ?? Double(positionMs) }, set: { dragging = $0 }),
               in: 0...Double(max(durationMs, 1))) { editing in
            if !editing, let v = dragging { onSeek(Int64(v)); dragging = nil }
        }
    }
}

/// Kamera-Scanner für den Kopplungs-QR-Code. Liefert den ersten gelesenen Text einmal.
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let c = ScannerController(); c.onCode = onCode; return c
    }
    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        private let session = AVCaptureSession()
        /// Starten und Stoppen laufen auf derselben seriellen Queue (beides blockiert und darf sich nicht überholen).
        private let sessionQueue = DispatchQueue(label: "GuevenTube.QRScanner.session")
        private var done = false
        private var configured = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async { if ok { self?.setUp() } else { self?.showDenied() } }
            }
        }

        private func setUp() {
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { return showDenied() }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return showDenied() }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.frame = view.bounds; layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer)
            configured = true
            startSession()
        }

        private func showDenied() {
            let l = UILabel(); l.text = "Kein Kamerazugriff. In den Einstellungen erlauben."; l.textColor = .white
            l.numberOfLines = 0; l.textAlignment = .center; l.frame = view.bounds.insetBy(dx: 24, dy: 0)
            view.addSubview(l)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            view.layer.sublayers?.compactMap { $0 as? AVCaptureVideoPreviewLayer }.forEach { $0.frame = view.bounds }
        }

        private func startSession() {
            sessionQueue.async { [session] in if !session.isRunning { session.startRunning() } }
        }

        /// Nach einer abgebrochenen Wischgeste läuft die Kamera wieder an.
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if configured { startSession() }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            sessionQueue.async { [session] in if session.isRunning { session.stopRunning() } }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard !done, let s = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            done = true
            onCode?(s)
        }
    }
}
