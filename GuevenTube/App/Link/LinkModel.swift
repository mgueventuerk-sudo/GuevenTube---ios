import Foundation
import Network
import SwiftUI
import GuevenCore

/// iPhone als Fernbedienung für den Android-TV (Gegenstück zu `PhoneLinkClient`): suchen, koppeln, verbinden, steuern.
/// Der Handshake selbst (`LinkClient`) ist in GuevenCore getestet; Netzwerk und Oberfläche hier sind Apple-only, ungetestet.
@MainActor
final class LinkModel: ObservableObject {
    enum Connection: Equatable {
        case idle
        case connecting(String)
        case awaitingApproval(name: String, code: String)
        case connected(tvId: String, name: String)
        case failed(String)
    }

    /// Gemeinsame Instanz statt `environmentObject`: ein fehlendes Environment (z. B. in einem Sheet) würde sonst abstürzen.
    static let shared = LinkModel()
    private init() {}

    @Published private(set) var connection: Connection = .idle
    @Published private(set) var tvState = LinkPlayerState() { didSet { followTv() } }
    /// Gemeinsam schauen (Labor, aus): das iPhone folgt dem Fernseher. Wie auf Android nur im Speicher, nicht gespeichert.
    @Published var watchTogether = false { didSet { if watchTogether { followTv() } } }
    weak var app: AppModel?
    @Published private(set) var discovered: [DiscoveredTv] = []
    @Published private(set) var paired: [PairedDevice] = []

    private let env = AppEnvironment.shared
    private let client = LinkClient(crypto: CryptoKitLinkPrimitives())
    private let discovery = TvDiscovery()
    private var channel: LinkChannel?
    private var job: Task<Void, Never>?
    private var reconnectTvId: String?
    /// Verbindung, die noch im Handshake oder in der Code-Rückfrage steckt (`disconnect` schließt sie).
    private var pending: NWFrameTransport?
    private var handshake: Task<Void, Never>?
    private var confirmation: PairConfirmation?
    private var attempt = 0
    private static let handshakeSeconds: UInt64 = 20
    /// Großzügig: So lange darf sich jemand am Fernseher mit dem Bestätigen Zeit lassen.
    private static let approvalSeconds: UInt64 = 180
    private static let maxProgress = 200
    private static let videoId = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]{11}$")

    var isConnected: Bool { if case .connected = connection { return true } else { return false } }

    func refreshPaired() async { paired = await env.link.load() }

    // MARK: Suche

    func startDiscovery() {
        discovery.onChange = { [weak self] found in Task { @MainActor in self?.discovered = found } }
        discovery.onLocalNetworkDenied = { [weak self] in
            Task { @MainActor in
                guard let self, self.connection == .idle else { return }
                self.connection = .failed("Kein Zugriff aufs lokale Netzwerk. Bitte in den Einstellungen unter GuevenTube „Lokales Netzwerk“ erlauben.")
            }
        }
        discovery.start()
        Task { await refreshPaired() }
    }

    func stopDiscovery() { discovery.stop() }

    // MARK: Koppeln und Verbinden

    /// Kopplung über den Vergleichscode (Code erscheint hier und am Fernseher; dort bestätigen).
    func pair(with tv: DiscoveredTv) {
        startPair(name: tv.name, fingerprint: tv.fingerprint, token: nil) { try await NWFrameTransport.connect(endpoint: tv.endpoint) }
    }

    /// Kopplung über den QR-Code (Fingerabdruck + Token, ohne Rückfrage). [requireCode]: Token verwerfen, damit der
    /// Vergleichscode immer erscheint – für Links von außen (jede Webseite kann Token und Fingerabdruck vorgeben).
    func pair(with request: PairRequest, requireCode: Bool = false) {
        startPair(name: request.name, fingerprint: request.fingerprint, token: requireCode ? nil : request.token) {
            try await NWFrameTransport.connect(host: request.host, port: request.port)
        }
    }

    private func startPair(name: String, fingerprint: [UInt8]?, token: String?, open: @escaping () async throws -> NWFrameTransport) {
        disconnect()
        connection = .connecting(name)
        let mine = attempt
        job = Task { [weak self] in
            guard let self else { return }
            let transport: NWFrameTransport
            do { transport = try await open() } catch {
                if !Task.isCancelled { connection = .failed("\(name) ist nicht erreichbar. Sind beide Geräte im selben WLAN?") }
                return
            }
            guard !Task.isCancelled else { transport.close(); return }
            pending = transport
            limitHandshake(transport, seconds: Self.handshakeSeconds)
            do {
                var shownCode = ""
                let id = await env.link.deviceId(), me = await env.link.deviceName()
                let result = try await client.pair(transport: transport, deviceId: id, deviceName: me, expectedFingerprint: fingerprint, token: token) { code in
                    let spaced = stride(from: 0, to: code.count, by: 3).map { i -> String in
                        let a = code.index(code.startIndex, offsetBy: i), b = code.index(a, offsetBy: 3, limitedBy: code.endIndex) ?? code.endIndex
                        return String(code[a..<b])
                    }.joined(separator: " ")
                    shownCode = spaced
                    Task { @MainActor in
                        // Verspätet (abgebrochen oder schon beantwortet): weder Status noch Zeitgrenze anfassen.
                        guard self.attempt == mine, self.handshake != nil else { return }
                        self.connection = .awaitingApproval(name: name, code: spaced)
                        self.limitHandshake(transport, seconds: Self.approvalSeconds)
                    }
                }
                // Inzwischen „Trennen“ oder anderes Ziel gewählt.
                guard !Task.isCancelled else { result.channel.close(); return }
                endHandshake()
                // Ohne QR-Token (Suche, Link von außen): erst nach Bestätigung am iPhone speichern und Verlauf senden.
                if token == nil {
                    let ask = PairConfirmation()
                    confirmation = ask
                    let confirmed = await ask.ask(name: result.device.name, code: shownCode)
                    guard !Task.isCancelled else { result.channel.close(); return }
                    confirmation = nil
                    guard confirmed else { result.channel.close(); pending = nil; connection = .idle; return }
                }
                var device = result.device
                if let r = transport.remote { device.host = r.host; device.port = r.port }
                try? await env.link.save(device)
                await refreshPaired()
                guard !Task.isCancelled else { result.channel.close(); return }
                await runSession(result.channel, tvId: device.id)
            } catch let e as LinkRejectedError {
                transport.close()
                guard !Task.isCancelled else { return }
                endHandshake()
                connection = .failed(Self.message(forPairRejection: e.reason))
            } catch {
                transport.close()
                guard !Task.isCancelled else { return }
                endHandshake()
                connection = .failed("Kopplung fehlgeschlagen. Bitte am Fernseher einen neuen QR-Code öffnen.")
            }
        }
    }

    private static func message(forPairRejection reason: String) -> String {
        switch reason {
        case "denied": return "Am Fernseher abgelehnt."
        case "fingerprint", "signature": return "Der Fernseher konnte nicht sicher erkannt werden."
        default: return "Kopplung abgelehnt (\(reason))."
        }
    }

    /// Verbindet mit einem gekoppelten Fernseher (aktuelle Adresse aus Bonjour, sonst die zuletzt gespeicherte).
    func connect(_ tv: PairedDevice) {
        disconnect()
        connection = .connecting(tv.name)
        job = Task { [weak self] in
            guard let self else { return }
            let live = discovered.first { $0.tvId == tv.id }
            let transport: NWFrameTransport
            do {
                if let live { transport = try await NWFrameTransport.connect(endpoint: live.endpoint) }
                else if let host = tv.host, let port = tv.port { transport = try await NWFrameTransport.connect(host: host, port: port) }
                else { connection = .failed("\(tv.name) wurde im WLAN nicht gefunden. Ist GuevenTube am Fernseher geöffnet?"); return }
            } catch {
                if !Task.isCancelled { connection = .failed("\(tv.name) ist nicht erreichbar. Ist GuevenTube am Fernseher geöffnet?") }
                return
            }
            guard !Task.isCancelled else { transport.close(); return }
            pending = transport
            limitHandshake(transport, seconds: Self.handshakeSeconds)
            do {
                let channel = try await client.resume(transport: transport, deviceId: await env.link.deviceId(),
                                                      deviceName: await env.link.deviceName(), tv: tv)
                guard !Task.isCancelled else { channel.close(); return }
                endHandshake()
                await runSession(channel, tvId: tv.id)
            } catch let e as LinkRejectedError {
                transport.close()
                guard !Task.isCancelled else { return }
                endHandshake()
                if e.reason == "unknown" { try? await env.link.remove(tv.id); await refreshPaired() }
                connection = .failed(e.reason.hasPrefix("unknown") ? "Der Fernseher kennt dieses iPhone nicht mehr. Bitte entfernen und neu koppeln." : "Verbindung abgelehnt.")
            } catch {
                transport.close()
                guard !Task.isCancelled else { return }
                endHandshake()
                connection = .failed("Verbindung zu \(tv.name) fehlgeschlagen.")
            }
        }
    }

    /// Schließt die Verbindung, wenn der Handshake zu lange dauert; das hängende Lesen endet dann mit einem Fehler.
    private func limitHandshake(_ transport: NWFrameTransport, seconds: UInt64) {
        handshake?.cancel()
        handshake = Task {
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if !Task.isCancelled { transport.close() }
        }
    }

    private func endHandshake() { handshake?.cancel(); handshake = nil }

    func disconnect() {
        job?.cancel(); job = nil
        attempt += 1
        endHandshake()
        confirmation?.answer(false); confirmation = nil
        pending?.close(); pending = nil
        if let c = channel { Task { try? await c.send(LinkMessage(t: LinkMessage.bye)); c.close() } }
        channel = nil
        tvState = LinkPlayerState()
        connection = .idle
    }

    func forget(_ tvId: String) {
        if case .connected(let id, _) = connection, id == tvId { disconnect() }
        Task { try? await env.link.remove(tvId); await refreshPaired() }
    }

    /// Im Hintergrund hält iOS Sockets nicht offen: schließen und beim Zurückkehren wiederherstellen.
    func suspendForBackground() {
        if case .connected(let id, _) = connection { reconnectTvId = id; disconnect() }
    }

    func resumeFromBackground() {
        guard let id = reconnectTvId else { return }
        reconnectTvId = nil
        Task { await refreshPaired(); if let tv = paired.first(where: { $0.id == id }) { connect(tv) } }
    }

    // MARK: Sitzung

    private func runSession(_ channel: LinkChannel, tvId: String) async {
        self.channel = channel
        pending = nil // ab jetzt schließt `disconnect` über den Kanal (erst „bye“, dann zu)
        connection = .connected(tvId: tvId, name: channel.peerName)
        // Verlauf abgleichen: eigene neueste Einträge senden, Antwort übernehmen (wie Android).
        let mine = await env.library.recentProgress(limit: Self.maxProgress).map(LinkProgress.init)
        try? await channel.send(LinkMessage(t: LinkMessage.progress, progress: mine))
        let keepAlive = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                do { try await channel.send(LinkMessage(t: LinkMessage.ping)) } catch { channel.close(); return }
            }
        }
        defer { keepAlive.cancel(); channel.close() }
        do {
            while true {
                let m = try await channel.receive()
                switch m.t {
                case LinkMessage.state: if let s = m.state { tvState = s }
                case LinkMessage.progress:
                    let valid = (m.progress ?? []).prefix(Self.maxProgress).filter(Self.isVideoId)
                    _ = await env.library.mergeProgress(valid.map(\.entry))
                case LinkMessage.bye: throw LinkError("bye")
                default: break
                }
            }
        } catch {}
        if self.channel === channel {
            self.channel = nil; tvState = LinkPlayerState()
            if case .connected = connection { connection = .idle }
        }
    }

    private static func isVideoId(_ p: LinkProgress) -> Bool {
        videoId.firstMatch(in: p.videoId, range: NSRange(p.videoId.startIndex..., in: p.videoId)) != nil
    }

    // MARK: Gemeinsam schauen

    private var openingId: String?

    /// Gleicht den iPhone-Player mit dem Fernseher ab (`WatchTogether.plan`, getestet). Seek/Pause erst, wenn der Player bereit ist.
    private func followTv() {
        guard watchTogether, isConnected, let app else { return }
        let state = app.player.state
        let ready = state == .playing || state == .paused
        let steps = WatchTogether.plan(tv: tvState, localVideoId: app.current?.videoId, localPositionMs: app.player.positionMs,
                                       localPlaying: state == .playing)
        for step in steps {
            switch step {
            case .open(let id, let pos):
                let s = tvState
                let item = VideoItem(videoId: id, title: s.title, channelName: s.author.isEmpty ? nil : s.author,
                                     thumbnailUrl: s.thumbnailUrl ?? InnerTubeParser.fallbackThumbnail(id), isLive: s.isLive)
                guard openingId != id else { continue }
                // Offene Blätter erst schließen, sonst kann das Player-Cover nicht erscheinen.
                guard !app.showPlayer, RootView.dismissSheets() else { app.play(item, startAtMs: pos); continue }
                openingId = id
                Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    openingId = nil
                    if watchTogether, isConnected { app.play(item, startAtMs: pos) }
                }
            case .seekTo(let pos): if ready { app.player.seek(toMs: pos) }
            case .setPlaying(let on): if ready { on ? app.player.resume() : app.player.pause() }
            }
        }
    }

    // MARK: Befehle


    func play(_ v: VideoItem, startMs: Int64? = nil) { send(LinkMessage(t: LinkMessage.play, video: Self.link(v), startMs: startMs)) }
    func addToQueue(_ v: VideoItem) { send(LinkMessage(t: LinkMessage.queueAdd, video: Self.link(v))) }
    func clearQueue() { send(LinkMessage(t: LinkMessage.queueClear)) }
    func control(_ action: String, value: Int64? = nil) { send(LinkMessage(t: LinkMessage.control, action: action, value: value)) }
    func sendText(_ text: String, submit: Bool) { send(LinkMessage(t: LinkMessage.text, text: text, submit: submit)) }

    private func send(_ m: LinkMessage) {
        guard let c = channel else { return }
        Task { do { try await c.send(m) } catch { c.close() } }
    }

    private static func link(_ v: VideoItem) -> LinkVideo {
        LinkVideo(videoId: v.videoId, title: v.title, channelName: v.channelName, channelId: v.channelId, thumbnailUrl: v.thumbnailUrl,
                  durationSeconds: v.durationSeconds, isLive: v.isLive)
    }
}
