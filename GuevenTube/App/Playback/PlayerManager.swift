#if canImport(AVFoundation)
import AVFoundation
import MediaPlayer
import UIKit
import Combine
import os
import GuevenCore

/// Spielt einen `PlaybackPlan` mit AVPlayer ab. Apple-only, bis zum ersten Mac-Lauf ungetestet.
/// Getrennte Bild-/Tonströme werden per `AVMutableComposition` zu einem Item zusammengesetzt (ersetzt DASH).
@MainActor
final class PlayerManager: ObservableObject {
    enum State: Equatable { case idle, loading, ready, playing, paused, ended, failed(String) }

    struct NowPlaying: Equatable {
        var title: String
        var artist: String
        var artworkUrl: URL?
        /// Laufzeit laut YouTube-Metadaten; ein viel längerer Strom wird in der Anzeige darauf begrenzt.
        var expectedDurationMs: Int64? = nil
    }

    let player = AVPlayer()
    @Published private(set) var state: State = .idle { didSet { updateBackgroundTask() } }
    /// Beim Titelwechsel läuft kurz kein Ton: ohne Hintergrund-Auftrag hält iOS die App bei gesperrtem Bildschirm an.
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    /// Der System-Player, der gerade Bild-in-Bild zeigt (schwach: verschwindet er, gilt PiP als beendet).
    weak var pictureInPictureOwner: AnyObject?
    /// Schlaf-Timer „Ende des Videos/Titels“: einmalig am Ende pausieren, statt `.ended` zu melden (kein Autoplay/nächster Titel).
    var onSleepAtEnd: (() -> Void)?
    private var sleptAtEnd = false
    @Published private(set) var positionMs: Int64 = 0
    @Published private(set) var durationMs: Int64 = 0
    /// Dauer, die der Strom selbst meldet (ungekürzt); `durationMs` ist darauf begrenzt, wenn sie unplausibel lang ist.
    private(set) var streamDurationMs: Int64 = 0
    /// Nur bei unplausibler Stromdauer: Messwerte des Stroms (itag, `dur`, `clen`, Spurdaten) zur Ursachensuche, im Player sichtbar.
    @Published private(set) var durationDiag: String?
    @Published private(set) var plan: PlaybackPlan?
    /// Messwert des letzten Starts („Auflösung X ms · Start Y ms“), im Player sichtbar, damit Tempo prüfbar ist.
    @Published private(set) var startTiming: String?
    private var startedAt = Date()
    private var lastResolveMs = 0
    /// Wird ca. 4-mal pro Sekunde mit der Position aufgerufen (SponsorBlock).
    var onPosition: ((Int64) -> Void)?

    private var timeObserver: Any?
    private var itemObservers: [AnyCancellable] = []
    private var statusObserver: AnyCancellable?
    private var interruptionObserver: AnyCancellable?
    private var resetObserver: AnyCancellable?
    private static let log = Logger(subsystem: "GuevenTube", category: "playback")
    /// Zuletzt geladenes Titelbild: Play/Pause schreibt die Sperrbildschirm-Infos neu, das Bild soll dabei nicht erneut geladen werden.
    private var cachedArtwork: (url: URL, art: MPMediaItemArtwork)?
    private var loadTask: Task<Void, Never>?
    private var artworkTask: Task<Void, Never>?
    private var npSync: (at: Date, pos: Double, rate: Double) = (.distantPast, 0, 0)
    private var info: NowPlaying?
    private var remoteTargets: [(MPRemoteCommand, Any)] = []

    init() {
        player.automaticallyWaitsToMinimizeStalling = true
        #if os(iOS)
        // Sonst hält iOS ein sichtbares Video beim Sperren an.
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        #endif
        // 4 Hz reicht für Fortschrittsleiste und SponsorBlock-Überspringen.
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
        // Anruf, Siri, Kopfhörer abziehen oder Bild-in-Bild pausieren den Player am Code vorbei: Zustand nachziehen,
        // sonst zeigen Play-Taste, Sperrbildschirm und Kindermodus-Zeitzähler etwas Falsches.
        statusObserver = player.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { [weak self] status in
            guard let self else { return }
            // Sperre (Kindermodus): auch Starts an der App vorbei (System-Player, Bild-in-Bild) sofort anhalten.
            if status != .paused, self.isBlocked { self.player.pause(); return }
            if status == .paused {
                if self.state == .playing { self.systemPausedAt = Date(); self.state = .paused; self.publishNowPlaying() }
            } else if status == .playing, self.player.timeControlStatus == .playing {
                // Auch ein Start über die System-Oberfläche heißt: Es soll spielen (Fortsetzen nach Unterbrechungen).
                self.wantsPlayback = true; self.systemPausedAt = nil
                if self.state == .paused || self.state == .ready || self.state == .ended { self.state = .playing; self.publishNowPlaying() }
            }
        }
        configureRemoteCommands()
        // Der Audio-Dienst des Systems wurde neu gestartet (selten): Sitzung neu aktivieren und denselben Weg an derselben Stelle neu starten.
        // Ungetestet auf dem Gerät: Apple verlangt dafür eigentlich einen neuen AVPlayer.
        resetObserver = NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self, let plan = self.plan, self.state == .playing || self.state == .paused else { return }
                Self.log.warning("Media-Services zurückgesetzt, starte neu bei \(self.positionMs) ms")
                // Nach dem Neustart des Audio-Dienstes ist die Kategorie verloren: ohne `.playback` kein Hintergrundton.
                try? AVAudioSession.sharedInstance().setCategory(.playback)
                try? AVAudioSession.sharedInstance().setActive(true)
                self.start(plan, startAtMs: self.positionMs, info: self.info)
            }
        // Nach Anruf/Siri/Wecker: Wiedergabe fortsetzen, wenn iOS es empfiehlt (auch bei gesperrtem Bildschirm).
        interruptionObserver = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] n in
                guard let self, let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                if type == .began {
                    // War schon länger vorher über die System-Oberfläche pausiert: danach nicht von selbst weiterspielen.
                    if let t = self.systemPausedAt, Date().timeIntervalSince(t) > 1 { self.wantsPlayback = false }
                    return
                }
                guard type == .ended else { return }
                let opts = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
                // Nur fortsetzen, wenn vor der Unterbrechung gespielt wurde (nicht nach einer Pause durch Nutzer oder Kindermodus).
                if opts.contains(.shouldResume), self.state == .paused, self.wantsPlayback {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    self.resume()
                }
            }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        for (command, target) in remoteTargets { command.removeTarget(target) }
    }

    private func updateBackgroundTask() {
        // `.ended`: Autoplay holt erst noch das nächste Video.
        if state == .loading || state == .ended {
            guard backgroundTask == .invalid else { return }
            backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "playback") { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
        } else {
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    /// Vor einem Neuladen desselben Videos: Eine bestehende Pause bleibt erhalten.
    func keepPause() {
        guard state == .paused else { return }
        wantsPlayback = false; prepared = true
    }

    private func itemDidEnd() {
        guard let sleep = onSleepAtEnd else { state = .ended; return }
        onSleepAtEnd = nil; sleep()
        sleptAtEnd = true; wantsPlayback = false
        state = .paused; publishNowPlaying()
    }

    // MARK: Steuerung

    func play(_ plan: PlaybackPlan, startAtMs: Int64 = 0, info: NowPlaying? = nil, resolveNote: String? = nil, resolveMs: Int = 0,
              audioOnly: Bool = false) {
        // Nach `prepare` bleibt eine während des Auflösens gedrückte Pause erhalten.
        if !prepared { wantsPlayback = true }
        prepared = false
        audioOnlyRequested = audioOnly || plan.source.isAudioOnly
        startedAt = Date(); lastResolveMs = resolveMs; startTiming = nil
        // Ohne aktive Sitzung bricht die Wiedergabe im Hintergrund und bei gesperrtem Bildschirm ab.
        try? AVAudioSession.sharedInstance().setActive(true)
        alternatives = []
        hlsMaxHeight = nil
        diag = resolveNote.map { [$0] } ?? []
        var first = plan
        if let hls = plan.hlsFallbackUrl, !plan.isLive {
            var viaHls = plan
            viaHls.source = .hls(url: hls); viaHls.hlsFallbackUrl = nil; viaHls.qualityLabel = "HLS"
            var original = plan
            original.hlsFallbackUrl = nil
            switch plan.source {
            case .separate(_, _, let height):
                // Zwei getrennte Ströme zu einem Medium zusammensetzen hängt auf dem iPhone mit YouTube-DASH-URLs (Ladekreis ohne Ende).
                // HLS spielt AVPlayer nativ: zuerst HLS (mit Höhenbegrenzung), die Zusammensetzung nur als Notweg.
                first = viaHls; alternatives = [original]; hlsMaxHeight = height
            case .progressive:
                alternatives = [viaHls]
            case .audioOnly:
                // Nur-Ton braucht ebenfalls einen Notweg. Apple TV hat kein PO-Token: die Tonadresse ohne `pot` wird oft
                // abgelehnt, HLS nicht – dort HLS zuerst.
                #if os(tvOS)
                first = viaHls; alternatives = [original]
                #else
                alternatives = [viaHls]
                #endif
            case .hls:
                break
            }
        }
        // Schlechtere Stufen als weitere Notwege (der Videoserver lehnt manche Stufen ab, andere nicht).
        for alt in plan.ladder {
            var p = plan
            p.source = alt.source; p.qualityLabel = alt.label; p.hlsFallbackUrl = nil; p.ladder = []
            alternatives.append(p)
        }
        diagnosedOnce = false
        start(first, startAtMs: startAtMs, info: info)
    }

    /// Ein anderer Titel wird aufgelöst: alten Ton, Ladevorgang, Stand und Plan verwerfen, damit nichts davon beim neuen landet.
    func prepare(startAtMs: Int64 = 0) {
        loadTask?.cancel(); watchdog?.cancel(); alternatives = []; hlsMaxHeight = nil
        startGeneration += 1
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemObservers.removeAll()
        plan = nil; info = nil; durationDiag = nil; startTiming = nil
        state = .loading
        positionMs = startAtMs; durationMs = 0; streamDurationMs = 0
        wantsPlayback = true; prepared = true
    }

    /// Die Auflösung nach `prepare` ist endgültig gescheitert: nicht im Ladezustand hängen bleiben.
    func abortPrepare() {
        prepared = false
        if plan == nil, state == .loading { state = .idle }
    }

    /// Weitere Wege, falls der erste fehlschlägt oder nicht rechtzeitig startet (HLS/Zusammensetzen, dann schlechtere Stufen).
    private var alternatives: [PlaybackPlan] = []
    private var hlsMaxHeight: Int?
    private var watchdog: Task<Void, Never>?
    private var startGeneration = 0
    /// Was jeder Versuch ergeben hat (Weg, HTTP-Status, Tempo, Dateikopf): erscheint bei einem Fehler im Player.
    private(set) var diag: [String] = []
    /// Hat der Videoserver alle Notwege eines Wegs abgelehnt (HTTP 4xx), fragt der Player den Aufrufer nach dem nächsten Weg.
    /// Rückgabe `true` = der Aufrufer startet neu, kein Fehler anzeigen.
    var onRouteRejected: ((_ routeLabel: String, _ status: Int) -> Bool)?

    private func start(_ plan: PlaybackPlan, startAtMs: Int64, info: NowPlaying?) {
        loadTask?.cancel()
        watchdog?.cancel()
        durationDiag = nil
        startGeneration += 1
        let generation = startGeneration
        sleptAtEnd = false
        self.plan = plan
        self.info = info
        state = .loading
        positionMs = startAtMs
        // Laufzeit des vorigen Titels nicht weiterverwenden (Fortschritt, Titelende-Prüfung, Spulgrenze).
        durationMs = 0; streamDurationMs = 0
        // Schneller Weg: sofort abspielen. Die Adress-Probe (Status, Tempo, Dateikopf) läuft nur noch nach einem Fehler.
        loadTask = Task { [weak self] in
            do {
                let item = try await Self.makeItem(for: plan)
                guard !Task.isCancelled, let self, self.startGeneration == generation else { return }
                self.attach(item, startAtMs: startAtMs, generation: generation)
            } catch is CancellationError {
            } catch {
                self?.recover(startAtMs: startAtMs, info: info, error: error, generation: generation)
            }
        }
        // Ein Weg, der nie fertig wird, darf nicht ewig den Ladekreis zeigen.
        let limitSeconds: UInt64 = alternatives.isEmpty ? 45 : 12
        watchdog = Task { [weak self] in
            for attempt in 0..<2 {
                try? await Task.sleep(nanoseconds: limitSeconds * 1_000_000_000)
                guard !Task.isCancelled, let self, self.startGeneration == generation, self.state == .loading else { return }
                // Es kommen schon Daten (langsames Netz): einmal verlängern, statt auf eine schlechtere Stufe zu wechseln.
                if attempt == 0, self.player.currentItem?.loadedTimeRanges.isEmpty == false { continue }
                self.recover(startAtMs: startAtMs, info: info,
                             error: NSError(domain: "GuevenTube", code: 1, userInfo: [NSLocalizedDescriptionKey: "Zeitüberschreitung: Das Video startet nicht."]),
                             generation: generation, fromWatchdog: true)
                return
            }
        }
    }

    private var recoveringGeneration = -1
    private var diagnosedOnce = false

    /// Nach einem Fehler erst messen, was der Videoserver sagt (HTTP-Status), dann Notweg oder Fehleranzeige.
    private func recover(startAtMs: Int64, info: NowPlaying?, error: Error?, generation: Int, fromWatchdog: Bool = false) {
        guard generation == startGeneration, recoveringGeneration != generation, let failed = plan else { return }
        recoveringGeneration = generation
        let full = !diagnosedOnce
        diagnosedOnce = true
        Task { [weak self] in
            let probes = await Self.probe(failed, full: full)
            guard let self, generation == self.startGeneration else { return }
            // Während der Messung doch noch gestartet (nur langsames Netz): den laufenden Strom behalten.
            if fromWatchdog, self.state != .loading, self.player.currentItem?.status == .readyToPlay {
                self.recoveringGeneration = -1
                if full { self.diagnosedOnce = false }
                return
            }
            self.diag.append(contentsOf: probes.lines)
            var reason = error
            if let bad = probes.badStatus {
                reason = NSError(domain: "GuevenTube", code: bad, userInfo: [NSLocalizedDescriptionKey: "Server verweigert den Strom (HTTP \(bad))"])
            }
            self.fallbackOrFail(startAtMs: startAtMs, info: info, error: reason)
        }
    }

    /// Notweg, falls vorhanden; sonst Fehler mit der echten Ursache anzeigen.
    private func fallbackOrFail(startAtMs: Int64, info: NowPlaying?, error: Error?) {
        if !alternatives.isEmpty {
            let next = alternatives.removeFirst()
            hlsMaxHeight = nil
            start(next, startAtMs: startAtMs, info: info)
            return
        }
        let ns = error as NSError?
        if let ns, ns.domain == "GuevenTube", (400..<500).contains(ns.code), let label = plan?.clientLabel, !label.isEmpty,
           onRouteRejected?(label, ns.code) == true { return }
        var detail = ns.map { "\($0.localizedDescription) (\($0.domain) \($0.code))" } ?? "Wiedergabe fehlgeschlagen"
        if let u = ns?.userInfo[NSUnderlyingErrorKey] as? NSError { detail += " ← \(u.domain) \(u.code)" }
        state = .failed(([detail] + diag).joined(separator: "\n"))
    }

    /// Testet jede Adresse des Plans mit einer kleinen Bereichsanfrage (128 KB). Lehnt der Server den Standard mit 4xx ab,
    /// werden Varianten probiert (andere Kopfzeilen, Bereich als Parameter); die erste, die klappt, wird für den Player übernommen.
    nonisolated static func probe(_ plan: PlaybackPlan, full: Bool) async -> (lines: [String], badStatus: Int?, headers: [String: String]) {
        let targets: [(String, String)]
        switch plan.source {
        case .hls(let u): targets = [("HLS", u)]
        case .progressive(let u, _): targets = [("Einzelstrom", u)]
        case .audioOnly(let u): targets = [("Ton", u)]
        case .separate(let v, let a, _): targets = [("Bild", v), ("Ton", a)]
        }
        struct Variant { let name: String; let headers: [String: String]; let rangeParam: Bool }
        let yt = HTTPConstants.youtubeOrigin
        let allVariants: [Variant] = [
            Variant(name: "+Origin/Referer", headers: ["Origin": yt, "Referer": yt + "/"], rangeParam: false),
            Variant(name: "Standard", headers: [:], rangeParam: false),
            Variant(name: "TV-Cobalt-UA", headers: ["User-Agent": HTTPConstants.tvUserAgent, "Origin": yt, "Referer": HTTPConstants.youtubeTvReferer], rangeParam: false),
            Variant(name: "Desktop-UA", headers: ["User-Agent": HTTPConstants.desktopUserAgent, "Origin": yt, "Referer": yt + "/"], rangeParam: false),
            Variant(name: "range-Parameter", headers: [:], rangeParam: true),
        ]
        // Alle Varianten nur beim ersten Weg; die Notwege prüfen die zwei wahrscheinlichsten (spart Wartezeit).
        let variants = full ? allVariants : Array(allVariants.prefix(2))
        func fetch(_ url: URL, _ v: Variant) async -> (status: Int, type: String, bytes: Int, ms: Int, head: String, text: String, error: String?, family: String) {
            var u = url
            if v.rangeParam, var c = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: "range", value: "0-131071")]
                u = c.url ?? url
            }
            var r = URLRequest(url: u); r.timeoutInterval = 6
            r.setValue(plan.userAgent, forHTTPHeaderField: "User-Agent")
            if !v.rangeParam { r.setValue("bytes=0-131071", forHTTPHeaderField: "Range") }
            for (k, val) in v.headers { r.setValue(val, forHTTPHeaderField: k) }
            let t0 = Date()
            let family = ConnectionFamily()
            do {
                let (data, resp) = try await URLSessionTransport.cookieFreeSession.data(for: r, delegate: family)
                let h = resp as? HTTPURLResponse
                let type = h?.value(forHTTPHeaderField: "Content-Type") ?? "?"
                let ms = max(Int(Date().timeIntervalSince(t0) * 1000), 1)
                var text = ""
                if type.contains("text") || type.contains("json") || type.contains("mpegurl") || type.contains("xml") {
                    text = " „" + String(decoding: data.prefix(50), as: UTF8.self).replacingOccurrences(of: "\n", with: " ") + "“"
                }
                return (h?.statusCode ?? 0, type, data.count, ms, data.prefix(8).map { String(format: "%02x", $0) }.joined(), text, nil, family.label)
            } catch {
                let ns = error as NSError
                return (0, "", 0, Int(Date().timeIntervalSince(t0) * 1000), "", "", "\(ns.domain) \(ns.code)", family.label)
            }
        }
        var lines: [String] = [], bad: Int?, chosen: [String: String] = [:]
        for (name, url) in targets {
            guard let u = URL(string: url) else { lines.append("\(name): ungültige Adresse"); continue }
            let tag = "\(plan.qualityLabel) \(name) \((u.host ?? "?").prefix(14))"
            var ok = false
            for (index, v) in variants.enumerated() {
                // Nach einer funktionierenden Variante für den ersten Strom gleich diese für den zweiten zuerst, sonst der Reihe nach.
                let res = await fetch(u, v)
                let good = (200..<300).contains(res.status)
                if let e = res.error { lines.append("\(tag) \(v.name): \(e) \(res.ms)ms") }
                else { lines.append("\(tag) \(v.name) via \(res.family): HTTP \(res.status) \(res.type) \(res.bytes)B \(res.ms)ms (\(res.bytes / res.ms) kB/s) [\(res.head)]\(res.text)") }
                if good {
                    ok = true
                    if !v.rangeParam { for (k, val) in v.headers { chosen[k] = val } }
                    break
                }
                // Nur bei echten Ablehnungen (4xx) Varianten durchprobieren; Netzwerkfehler und Erfolg beenden die Schleife.
                if !(400..<500).contains(res.status) || index == variants.count - 1 { bad = res.status >= 400 ? res.status : bad; break }
            }
            // Ist ein Strom abgelehnt, ist der Weg unbrauchbar: den zweiten nicht mehr testen.
            if !ok && bad != nil { break }
        }
        // IP-Familie, an die die Adresse gebunden ist (nur v4/v6, nie die Adresse selbst).
        if full, let first = targets.first, let c = URLComponents(string: first.1), let ip = c.queryItems?.first(where: { $0.name == "ip" })?.value {
            lines.append("Adresse gebunden an: \(ip.contains(":") ? "IPv6" : "IPv4")")
        }
        // Query-Parameter-Namen (ohne Werte) der ersten Adresse: zeigt z. B. ein fehlendes `pot`.
        if full, bad != nil, let first = targets.first, let c = URLComponents(string: first.1) {
            let items = c.queryItems ?? []
            let c0 = items.first { $0.name == "c" }?.value ?? "-"
            lines.append("Parameter: c=\(c0) " + items.map(\.name).sorted().joined(separator: ","))
            // n-Wert (Drosselungs-Parameter, kein Geheimnis): erkennt eine kaputte Entschlüsselung („enhanced_except_…“).
            if let n = items.first(where: { $0.name == "n" })?.value { lines.append("n=\(n.prefix(40)) (Länge \(n.count))") }
        }
        return (lines, bad, chosen)
    }

    /// `true`, solange die App spielen will (nicht vom Nutzer/Kindermodus pausiert): entscheidet über das Fortsetzen nach Unterbrechungen.
    private var wantsPlayback = false
    private var prepared = false
    private var audioOnlyRequested = false
    /// Zeitpunkt der letzten Pause, die nicht aus der App kam.
    private var systemPausedAt: Date?
    /// Gesperrt (Kindermodus): laden ja, abspielen nein – egal über welchen Weg.
    var isBlocked = false { didSet { if isBlocked { pause() } } }
    func resume() {
        guard !isBlocked else { return }
        // Am Ende hilft nur ein Sprung an den Anfang.
        if state == .ended || sleptAtEnd { seek(toMs: 0) }
        wantsPlayback = true; systemPausedAt = nil; player.play()
        if state == .paused || state == .ready { state = .playing }
    }
    func pause() { wantsPlayback = false; player.pause(); if state == .playing { state = .paused } }
    func toggle() { state == .playing ? pause() : resume() }

    func seek(toMs ms: Int64) {
        let t = CMTime(value: ms, timescale: 1000)
        // Nie vor dem Ziel landen (SponsorBlock-Sprung darf nicht im Segment enden), aber bis 1 s danach: schneller.
        player.seek(to: t, toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
        positionMs = ms
        sleptAtEnd = false
        if state == .ended { state = .paused }
    }

    func skip(byMs delta: Int64) {
        let target = max(0, positionMs + delta)
        seek(toMs: durationMs > 0 ? min(target, durationMs) : target)
    }

    func setRate(_ rate: Float) { player.defaultRate = rate; if state == .playing { player.rate = rate } }

    func stop() {
        loadTask?.cancel(); watchdog?.cancel(); alternatives = []; hlsMaxHeight = nil
        startGeneration += 1 // laufende Fehler-Analyse (`recover`) darf nach dem Stopp keinen Fehler mehr anzeigen
        player.pause()
        player.replaceCurrentItem(with: nil)
        itemObservers.removeAll()
        wantsPlayback = false; prepared = false; systemPausedAt = nil
        plan = nil; info = nil; state = .idle; positionMs = 0; durationMs = 0; streamDurationMs = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        // Andere Apps dürfen wieder laut werden (schlägt fehl, solange noch Ton läuft: dann egal).
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Item-Bau

    nonisolated static func headers(for plan: PlaybackPlan) -> [String: String] {
        // Origin/Referer wie die erste (und bei dir erfolgreiche) Variante der früheren Vorab-Probe: Der Videoserver nahm den Ton nur damit an.
        var h = ["User-Agent": plan.userAgent, "Origin": HTTPConstants.youtubeOrigin, "Referer": HTTPConstants.youtubeOrigin + "/"]
        for (k, v) in plan.extraHeaders { h[k] = v }
        return h
    }

    /// `AVURLAssetHTTPHeaderFieldsKey` ist nicht dokumentiert, wird aber seit Jahren von Apps genutzt (wahrscheinlich stabil).
    nonisolated static func asset(_ url: String, plan: PlaybackPlan) throws -> AVURLAsset {
        guard let u = URL(string: url) else { throw PlaybackPlanError("Ungültige Stream-Adresse") }
        return AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": headers(for: plan)])
    }

    nonisolated static func makeItem(for plan: PlaybackPlan) async throws -> AVPlayerItem {
        switch plan.source {
        case .hls(let url), .progressive(let url, _), .audioOnly(let url):
            return AVPlayerItem(asset: try asset(url, plan: plan))
        case .separate(let videoUrl, let audioUrl, _):
            let video = try asset(videoUrl, plan: plan)
            let audio = try asset(audioUrl, plan: plan)
            async let vTracks = video.loadTracks(withMediaType: .video)
            async let aTracks = audio.loadTracks(withMediaType: .audio)
            async let vDur = video.load(.duration)
            async let aDur = audio.load(.duration)
            guard let vTrack = try await vTracks.first, let aTrack = try await aTracks.first else {
                throw PlaybackPlanError("Bild- oder Tonspur fehlt")
            }
            // Kürzere Dauer, damit die Zusammensetzung nicht über das Ende einer Spur hinausläuft.
            let duration = CMTimeMinimum(try await vDur, try await aDur)
            let range = CMTimeRange(start: .zero, duration: duration)
            let comp = AVMutableComposition()
            guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                  let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw PlaybackPlanError("Zusammensetzen nicht möglich")
            }
            try cv.insertTimeRange(range, of: vTrack, at: .zero)
            try ca.insertTimeRange(range, of: aTrack, at: .zero)
            cv.preferredTransform = try await vTrack.load(.preferredTransform)
            return AVPlayerItem(asset: comp)
        }
    }

    private func attach(_ item: AVPlayerItem, startAtMs: Int64, generation: Int) {
        itemObservers.removeAll()
        if let h = hlsMaxHeight { item.preferredMaximumResolution = CGSize(width: Double(h) * 16 / 9, height: Double(h)) }
        // Nur Ton über HLS: kleines Bild laden (360p, darunter liefert YouTube nur schwächeren Ton).
        if audioOnlyRequested {
            item.preferredMaximumResolution = CGSize(width: 640, height: 360)
            item.preferredPeakBitRate = 1_000_000
        }
        item.publisher(for: \.status).receive(on: DispatchQueue.main).sink { [weak self] status in
            guard let self else { return }
            switch status {
            case .readyToPlay:
                let d = item.duration
                let streamMs = d.isNumeric && d.seconds.isFinite ? Int64(d.seconds * 1000) : 0
                self.streamDurationMs = streamMs
                // Strom viel länger als die Titellänge laut Metadaten (10:43 statt 5:22): Anzeige und Fortschritt auf die Metadaten begrenzen.
                if let expected = self.info?.expectedDurationMs, expected > 0, streamMs > expected * 3 / 2 { self.durationMs = expected }
                else { self.durationMs = streamMs }
                self.durationDiag = nil
                if let expected = self.info?.expectedDurationMs, expected > 0, streamMs > expected * 3 / 2 { self.describeMismatch(item, streamMs: streamMs, expected: expected) }
                // Messwert zur falschen Laufzeit (z. B. 10:43 statt 5:22): Weg und Stromdauer ins Protokoll (Konsole.app, Kategorie „playback“).
                Self.log.info("bereit: \(self.plan?.qualityLabel ?? "?", privacy: .public) · \(self.plan?.clientLabel ?? "?", privacy: .public) · Strom \(self.streamDurationMs) ms (erwartet \(self.info?.expectedDurationMs ?? 0)) · \(self.info?.title ?? "?", privacy: .private)")
                if self.state == .loading { self.state = .ready }
                if startAtMs > 0 {
                    // Fortsetzen: bis 2 s vor der Stelle ist recht. Ein exakter Sprung lädt und dekodiert ab dem letzten Schlüsselbild.
                    self.player.seek(to: CMTime(value: startAtMs, timescale: 1000),
                                     toleranceBefore: CMTime(value: 2, timescale: 1), toleranceAfter: .zero)
                    self.positionMs = startAtMs
                }
                // play() wartet, bis AVPlayer glaubt, ohne Stocken bis zum Ende zu kommen; bei googlevideo dauert das oft Sekunden.
                // ExoPlayer (Android) startet nach 1 s Puffer. playImmediately startet, sobald etwas abspielbar ist.
                if self.wantsPlayback, !self.isBlocked {
                    self.player.playImmediately(atRate: self.player.defaultRate > 0 ? self.player.defaultRate : 1)
                    self.state = .playing
                } else {
                    self.state = .paused
                }
                if self.startTiming == nil {
                    self.startTiming = "Auflösung \(self.lastResolveMs) ms · Start \(Int(Date().timeIntervalSince(self.startedAt) * 1000)) ms · Strom \(self.streamDurationMs / 1000) s"
                }
                self.publishNowPlaying()
            case .failed:
                // Nach Wiedergabebeginn gescheitert: an der aktuellen Stelle weiter (live: an der Kante).
                let position = self.state == .loading ? startAtMs : self.plan?.isLive == true ? 0 : self.positionMs
                self.recover(startAtMs: position, info: self.info, error: item.error, generation: generation)
            default: break
            }
        }.store(in: &itemObservers)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.itemDidEnd() }.store(in: &itemObservers)
        // Abbruch mitten im Strom (Netz weg, Adresse abgelaufen): `item.status` bleibt dann `.readyToPlay`.
        NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main).sink { [weak self] n in
                guard let self else { return }
                self.recover(startAtMs: self.positionMs, info: self.info,
                             error: n.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error, generation: generation)
            }.store(in: &itemObservers)
        player.replaceCurrentItem(with: item)
    }

    /// Hält fest, womit der Strom seine zu lange Dauer begründet: URL-Parameter (`dur` = Dauer laut YouTube, `clen` = Dateigröße) und Spurdaten des Geräts.
    private func describeMismatch(_ item: AVPlayerItem, streamMs: Int64, expected: Int64) {
        let items = (item.asset as? AVURLAsset).flatMap { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        func param(_ n: String) -> String { items.first { $0.name == n }?.value ?? "-" }
        var text = "Strom \(streamMs / 1000) s ≠ Titel \(expected / 1000) s · itag \(param("itag")) · dur \(param("dur")) · clen \(param("clen")) · \(plan?.clientLabel ?? "?")"
        durationDiag = text
        Task { [weak self] in
            guard let track = try? await item.asset.loadTracks(withMediaType: .audio).first else { return }
            let rate = (try? await track.load(.estimatedDataRate)) ?? 0
            let span = (try? await track.load(.timeRange).duration.seconds) ?? 0
            text += " · Spur \(Int(span)) s, \(Int(rate / 1000)) kbit/s"
            self?.durationDiag = text
            Self.log.warning("\(text, privacy: .public)")
        }
    }

    private func tick(_ t: CMTime) {
        // Ohne Item meldet der Zeitgeber 0 und überschriebe die vorgemerkte Startstelle.
        guard player.currentItem != nil, t.isNumeric, t.seconds.isFinite else { return }
        positionMs = Int64(t.seconds * 1000)
        if state == .playing { onPosition?(positionMs) }
        // Das System rechnet die Position selbst weiter: nur bei Sprung, Tempo-/Zustandswechsel oder alle 10 s neu schreiben.
        if state == .playing || state == .paused {
            let rate = state == .playing ? Double(player.rate) : 0.0
            let expected = npSync.pos + Date().timeIntervalSince(npSync.at) * npSync.rate
            if rate != npSync.rate || abs(t.seconds - expected) > 1.5 || Date().timeIntervalSince(npSync.at) > 10,
               var np = MPNowPlayingInfoCenter.default().nowPlayingInfo {
                np[MPNowPlayingInfoPropertyElapsedPlaybackTime] = t.seconds
                np[MPNowPlayingInfoPropertyPlaybackRate] = rate
                MPNowPlayingInfoCenter.default().nowPlayingInfo = np
                npSync = (Date(), t.seconds, rate)
            }
        }
    }

    // MARK: Sperrbildschirm / Kopfhörer

    private func publishNowPlaying() {
        guard let info else { return }
        var np: [String: Any] = [
            MPMediaItemPropertyTitle: info.title,
            MPMediaItemPropertyArtist: info.artist,
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? Double(player.rate > 0 ? player.rate : 1) : 0.0
        ]
        if plan?.isLive == true { np[MPNowPlayingInfoPropertyIsLiveStream] = true }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = np
        npSync = (.distantPast, 0, -1)  // nächster Tick schreibt Position und Tempo neu
        guard let url = info.artworkUrl else { return }
        if let cached = cachedArtwork, cached.url == url {
            np[MPMediaItemPropertyArtwork] = cached.art
            MPNowPlayingInfoCenter.default().nowPlayingInfo = np
            return
        }
        let gen = startGeneration
        artworkTask?.cancel()
        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), !Task.isCancelled,
                  let image = UIImage(data: data), let self, self.startGeneration == gen else { return }
            let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            self.cachedArtwork = (url, art)
            var cur = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
            cur[MPMediaItemPropertyArtwork] = art
            MPNowPlayingInfoCenter.default().nowPlayingInfo = cur
        }
    }

    /// Weiter/Zurück vom Sperrbildschirm (Musik). `nil`: die Befehle sind aus, dann gelten ±10 s.
    var trackCommands: (next: () -> Void, previous: () -> Void)? {
        didSet {
            let c = MPRemoteCommandCenter.shared()
            c.nextTrackCommand.isEnabled = trackCommands != nil
            c.previousTrackCommand.isEnabled = trackCommands != nil
            // Sind beide Arten an, zeigt iOS ±10 s statt Weiter/Zurück.
            c.skipForwardCommand.isEnabled = trackCommands == nil
            c.skipBackwardCommand.isEnabled = trackCommands == nil
        }
    }

    private func configureRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.nextTrackCommand.isEnabled = false
        c.previousTrackCommand.isEnabled = false
        func add(_ cmd: MPRemoteCommand, _ handler: @escaping @MainActor (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
            // assumeIsolated stürzt ab, wenn iOS den Handler nicht auf dem Main-Thread ruft: dann dorthin wechseln.
            let target = cmd.addTarget { e in
                if Thread.isMainThread { return MainActor.assumeIsolated { handler(e) } }
                return DispatchQueue.main.sync { MainActor.assumeIsolated { handler(e) } }
            }
            remoteTargets.append((cmd, target))
        }
        add(c.playCommand) { [weak self] _ in
            if self?.isBlocked == true { return .commandFailed }
            self?.resume(); return .success
        }
        add(c.pauseCommand) { [weak self] _ in self?.pause(); return .success }
        add(c.togglePlayPauseCommand) { [weak self] _ in self?.toggle(); return .success }
        add(c.nextTrackCommand) { [weak self] _ in
            guard let t = self?.trackCommands else { return .noActionableNowPlayingItem }
            t.next(); return .success
        }
        add(c.previousTrackCommand) { [weak self] _ in
            guard let t = self?.trackCommands else { return .noActionableNowPlayingItem }
            t.previous(); return .success
        }
        c.skipForwardCommand.preferredIntervals = [10]
        c.skipBackwardCommand.preferredIntervals = [10]
        add(c.skipForwardCommand) { [weak self] _ in self?.skip(byMs: 10_000); return .success }
        add(c.skipBackwardCommand) { [weak self] _ in self?.skip(byMs: -10_000); return .success }
        add(c.changePlaybackPositionCommand) { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(toMs: Int64(e.positionTime * 1000)); return .success
        }
    }
}

/// Merkt sich, mit welcher Gegenstelle (IPv4/IPv6) die Anfrage tatsächlich verbunden war.
/// Die Stream-Adresse gilt nur für die IP, von der `/player` kam: Wechselt die Verbindung die IP-Familie, antwortet Google mit 403.
private final class ConnectionFamily: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private(set) var remote: String?
    func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
        remote = metrics.transactionMetrics.last?.remoteAddress
    }
    var label: String { remote.map { $0.contains(":") ? "v6" : "v4" } ?? "?" }
}
#endif
