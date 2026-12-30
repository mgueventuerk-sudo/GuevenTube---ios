import Combine
import SwiftUI
import UIKit
import GuevenCore

/// Wer die Wiedergabe gestartet hat: Video-Bereich oder Musik-Warteschlange. Ersetzt den früheren Vergleich der Video-IDs.
enum PlaybackContext: Equatable { case video, music }

/// Heruntergeladene Datei, die statt eines Streams spielt.
struct LocalMedia: Equatable {
    let file: URL
    let label: String
    let audio: Bool
}

/// Brücke zwischen Oberfläche und Diensten: löst ein Video auf und startet die Wiedergabe. Apple-only, ungetestet.
@MainActor
final class AppModel: ObservableObject {
    let env = AppEnvironment.shared
    let player = PlayerManager()
    @Published private(set) var current: VideoItem?
    /// Kontext der laufenden Wiedergabe; wird vor `current` gesetzt, damit Beobachter von `current` ihn schon neu sehen.
    @Published private(set) var context: PlaybackContext = .video
    /// Läuft gerade der Musiktitel mit dieser ID? (Ein Video mit gleicher ID gilt nicht als Musik.)
    func isMusicPlayback(of videoId: String?) -> Bool { context == .music && videoId != nil && current?.videoId == videoId }
    @Published private(set) var playbackError: String?
    @Published var showPlayer = false
    /// Kanalseite als Sheet; im Player und außerhalb davon je ein eigenes Sheet (zwei Sheets gleichzeitig gehen nicht).
    @Published var channelRoute: ChannelRef?
    /// Empfohlene Videos zum laufenden Video (unter dem Player).
    @Published private(set) var related: [VideoItem] = []
    @Published private(set) var skipPrompt: SponsorSegment?
    /// Untertitelspuren des laufenden Videos (für das Transkript).
    @Published private(set) var captions: [CaptionTrack] = []
    /// Kapitel des laufenden Videos: aus `next`, sonst aus Zeitstempeln der Beschreibung.
    @Published private(set) var chapters: [Chapter] = []
    /// Tempo je Kanal (nur auf diesem Gerät): Kanal des laufenden Videos und das zuletzt angewendete Tempo.
    private static let speedsKey = "channelSpeeds"
    private var speedKey: String?
    /// Läuft ein Download aus der lokalen Datei?
    @Published private(set) var offline: LocalMedia?
    /// Titel, für den automatisch die lokale Kopie genommen wurde, und solche, deren Kopie nicht spielte.
    private var autoLocalVideoId: String?
    private var brokenLocal: Set<String> = []
    /// Kindermodus „Nur Freigegebenes“ (`nil` = keine Einschränkung), damit `play` sofort prüfen kann.
    private var kidsRestriction: KidsAllowlist?
    private var kidsWatch: Task<Void, Never>?
    private var appliedRate: Float = 1
    private var speedObserver: AnyCancellable?
    private var skipPlanner: SponsorSkipPlanner?
    private var lastSavedAtMs: Int64 = 0
    private var task: Task<Void, Never>?
    private var relatedTask: Task<Void, Never>?
    private var sponsorTask: Task<Void, Never>?
    /// Zeitpunkt des letzten `play`: Folgen die Aufrufe dichter (Durchskippen), wird die Auflösung kurz zurückgehalten.
    private var lastPlayAt = Date.distantPast
    private var lastExpiryRefresh: (videoId: String, at: Date) = ("", .distantPast)
    private var surfaceObserver: AnyCancellable?
    /// Gerade automatisch übersprungenes Segment (für „Zurück“).
    @Published private(set) var skippedSegment: SponsorSegment?
    private var skippedTask: Task<Void, Never>?
    /// Segmente des laufenden Videos (Markierungen in der Zeitleiste).
    @Published private(set) var sponsorSegments: [SponsorSegment] = []
    private(set) var sponsorModes: [SponsorCategory: SkipMode] = [:]
    /// Qualitätswahl für das laufende Video (`nil` = Einstellung).
    @Published private(set) var qualityOverride: Int?
    /// Messwerte im Player zeigen (Einstellung; Startargument `-showTimings YES` für die UI-Tests).
    @Published private(set) var showStats = UserDefaults.standard.bool(forKey: "showTimings")
    /// Folge-Videos einer Playlist; leer, sobald etwas anderes gestartet wird.
    private var queue: [VideoItem] = []
    @Published private(set) var queueRemaining = 0
    private var endObserver: AnyCancellable?
    /// Autoplay nur nach einzeln gestarteten Videos: nicht nach Musik (eigene Warteschlange) und nicht nach Playlists.
    private var autoplayAllowed = false
    /// Wie oft für das aktuelle Video nach einer Ablehnung durch den Videoserver ein anderer Weg versucht wurde.
    private var routeRetries = 0
    private var lastReresolve = Date.distantPast
    /// Für dieses Video wurde schon eine automatische Wiederherstellung versucht (höchstens eine).
    private var recoveredFor: String?
    /// Wird gerufen, wenn ein Titel auch nach der Wiederherstellung nicht spielt (Musik überspringt dann).
    var onUnplayable: ((VideoItem) -> Void)?
    private var failureObserver: AnyCancellable?
    private var backgroundObserver: AnyCancellable?
    /// Läuft gerade nur der Ton (Musik oder „Nur Ton“ im Video-Player)?
    @Published private(set) var lastAudioOnly = false

    private var keepAwakeObserver: AnyCancellable?

    init() {
        // Läuft ein Video (nicht nur Ton) im geöffneten Player, darf der Bildschirm nicht dunkel werden oder sperren (iPhone) bzw. der
        // Bildschirmschoner nicht starten (Apple TV). Minimiert (Mini-Player) gilt wieder die normale Abschaltzeit.
        keepAwakeObserver = Publishers.CombineLatest3(player.$state.removeDuplicates(), $lastAudioOnly.removeDuplicates(), $showPlayer.removeDuplicates())
            .map { state, audioOnly, shown in state == .playing && !audioOnly && shown }
            .removeDuplicates()
            .sink { UIApplication.shared.isIdleTimerDisabled = $0 }
        kidsRestriction = env.settings.initial.kidsRestriction
        kidsWatch = Task { [weak self] in
            guard let updates = await self?.env.settings.updates() else { return }
            for await s in updates {
                self?.kidsRestriction = s.kidsRestriction
                self?.showStats = s.statsOverlay || UserDefaults.standard.bool(forKey: "showTimings")
            }
        }
        player.onRouteRejected = { [weak self] label, _ in self?.retryWithNextRoute(label) ?? false }
        player.onPosition = { [weak self] ms in self?.handleSkip(ms) }
        #if os(iOS)
        SleepTimer.shared.snapshot = { [weak self] in
            guard let self, let item = current else { return nil }
            return SleepMarker(videoId: item.videoId, title: item.title, channelName: item.channelName, thumbnailUrl: item.thumbnailUrl,
                               positionMs: player.positionMs, audioOnly: lastAudioOnly, music: context == .music,
                               atMs: Int64(Date().timeIntervalSince1970 * 1000))
        }
        #endif
        player.onExpired = { [weak self] ms, play in self?.refreshExpired(at: ms, wantsPlayback: play) ?? false }
        // Nur der große Player zählt als sichtbares Bild; der Mini-Player ist zu klein für volle Auflösung.
        surfaceObserver = $showPlayer.removeDuplicates().sink { [weak self] shown in self?.player.isSurfaceShown = shown }
        // Tempowahl im System-Player ändert `defaultRate`.
        speedObserver = player.player.publisher(for: \.defaultRate).receive(on: DispatchQueue.main)
            .sink { [weak self] rate in self?.rememberSpeed(rate) }
        // `receive`: `@Published` meldet vor dem Setzen; ein `play` direkt darin würde vom alten Zustand überschrieben.
        endObserver = player.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] state in
            if state == .ended { self?.playNextInQueue() }
            if case .failed = state { self?.handleFailure() }
        }
        #if os(iOS)
        // „Hintergrundwiedergabe“ aus: beim Sperren/Verlassen anhalten, außer Bild-in-Bild läuft.
        backgroundObserver = NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
            Task { @MainActor in
                guard let self, !(await self.env.settings.current().backgroundPlayback) else { return }
                // Automatisches Bild-in-Bild kann sich erst kurz nach dem Wechsel melden.
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard self.player.pictureInPictureOwner == nil, UIApplication.shared.applicationState == .background else { return }
                self.player.pause()
            }
        }
        #endif
    }

    /// Empfohlenes Folgevideo (erstes aus `next`, ohne bereits Gesehenes im Verlauf); scheitert still – dann bleibt das Video am Ende stehen.
    private func autoplayNext() {
        guard autoplayAllowed, let current else { return }
        let id = current.videoId
        Task { [weak self] in
            guard let self, await env.settings.current().autoplay else { return }
            guard let json = try? await env.innerTube.next(videoId: id) else { return }
            let related = await offMain { InnerTubeParser.parseWatchNext(json, videoId: id) }.related
            let watched = await env.library.progressMap()
            guard let next = related.first(where: { watched[$0.videoId] == nil && !$0.isLive && isAllowedForKids($0) }),
                  self.current?.videoId == id, self.player.state == .ended else { return }
            play(next, showPlayer: showPlayer)
        }
    }

    private func loadRelated(_ id: String) {
        relatedTask = Task { [weak self] in
            guard let self, let json = try? await env.innerTube.next(videoId: id) else { return }
            let data = await offMain { InnerTubeParser.parseWatchNext(json, videoId: id) }
            guard !Task.isCancelled, current?.videoId == id else { return }
            related = data.related
            if !data.chapters.isEmpty { chapters = data.chapters }
        }
    }

    /// Spielt [items] nacheinander; jedes andere `play` beendet die Reihenfolge.
    func playQueue(_ items: [VideoItem]) {
        // Nicht Freigegebenes fällt heraus; ist nichts übrig, meldet `play` die Ablehnung.
        let allowed = items.filter(isAllowedForKids)
        let list = allowed.isEmpty ? Array(items.prefix(1)) : allowed
        guard let first = list.first else { return }
        play(first)
        queue = Array(list.dropFirst()); queueRemaining = queue.count
        autoplayAllowed = false
    }

    private func isAllowedForKids(_ video: VideoItem) -> Bool { kidsRestriction?.allows(video) ?? true }

    func playNextInQueue() {
        queue.removeAll { !isAllowedForKids($0) }; queueRemaining = queue.count
        guard !queue.isEmpty else { return autoplayNext() }
        let next = queue.removeFirst(); queueRemaining = queue.count
        play(next, showPlayer: showPlayer, keepQueue: true)
    }

    /// - Parameter context: `nil` = Video, außer bei Wiederholung/Umschalten desselben Titels (`keepQueue`, `isRouteRetry`): dann bleibt der Kontext.
    func play(_ requested: VideoItem, audioOnly: Bool = false, showPlayer: Bool = true, keepQueue: Bool = false, startAtMs: Int64? = nil, isRouteRetry: Bool = false,
              context newContext: PlaybackContext? = nil, local: LocalMedia? = nil) {
        // Derselbe laufende Titel zählt mit seinen bekannten Angaben (Deep-Link kennt nur die ID).
        guard isAllowedForKids(requested) || (current.map { $0.videoId == requested.videoId && isAllowedForKids($0) } ?? false) else {
            #if os(iOS)
            NoticeCenter.shared.show("Im Kindermodus nicht freigegeben.")
            #endif
            return
        }
        task?.cancel(); relatedTask?.cancel(); sponsorTask?.cancel()
        let isBurst = Date().timeIntervalSince(lastPlayAt) < 0.5
        lastPlayAt = Date()
        clearSponsorState()
        if let newContext { context = newContext } else if !keepQueue && !isRouteRetry { context = .video }
        if !isRouteRetry {
            // Beim Wechsel mitten im Video den Fortschritt des bisherigen sichern (sonst nur der Stand bis zu 10 s davor).
            if current != nil { saveProgress(player.positionMs, force: true) }
            routeRetries = 0
            if !keepQueue { queue = []; queueRemaining = 0 }
            autoplayAllowed = !audioOnly && !keepQueue && local == nil
        }
        lastAudioOnly = audioOnly
        // Deep-Link/Widget kennen nur die ID: gute Angaben zum selben Video nicht damit überschreiben.
        let known = current.flatMap { $0.videoId == requested.videoId && $0.title != $0.videoId ? $0 : nil }
        let item = requested.title == requested.videoId ? known ?? requested : requested
        if !isRouteRetry, current?.videoId != item.videoId { recoveredFor = nil }
        // Anderer Titel oder nichts Spielbares geladen: Player leeren und „lädt“ zeigen (Umschalten Bild↔Ton derselben ID läuft nahtlos weiter).
        if current?.videoId != item.videoId || needsPrepare { player.prepare(startAtMs: startAtMs ?? 0) }
        if current?.videoId != item.videoId { chapters = []; qualityOverride = nil }
        // Der Download bleibt bei Wiederholung/Umschalten desselben Titels; „Mit Bild“ bei einem Ton-Download streamt wieder.
        let media = local ?? ((keepQueue || isRouteRetry) && current?.videoId == item.videoId ? offline : nil)
        let source = media.flatMap { $0.audio && !audioOnly ? nil : $0 }
        offline = source
        if source == nil || current?.videoId != item.videoId { autoLocalVideoId = nil }
        speedKey = nil
        current = item
        captions = []
        playbackError = nil
        related = []
        if !audioOnly { loadRelated(item.videoId) }
        self.showPlayer = showPlayer
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let settings = await env.settings.current()
                var media = source
                #if os(iOS)
                if media == nil, local == nil, let copy = await localCopy(of: item.videoId, audioOnly: audioOnly) {
                    try Task.checkCancellation()
                    media = copy; offline = copy; autoLocalVideoId = item.videoId
                }
                #endif
                if let source = media {
                    // Die automatisch gewählte Kopie soll sich wie der Strom verhalten: Segmente weiter überspringen.
                    if autoLocalVideoId == item.videoId { sponsorTask = Task { await self.loadSponsorSegments(item.videoId) } }
                    let resume: Int64
                    if let startAtMs { resume = startAtMs }
                    else if context == .music { resume = 0 }
                    else { resume = await env.library.resumePositionMs(item.videoId) }
                    try Task.checkCancellation()
                    player.setRate(settings.defaultPlaybackSpeed)
                    #if os(iOS)
                    player.player.audiovisualBackgroundPlaybackPolicy = settings.backgroundPlayback ? .continuesIfPossible : .automatic
                    #endif
                    player.player.volume = 1
                    player.rewindsOnResume = context == .video
                    player.play(PlaybackSourcePlanner.offlinePlan(file: source.file, audio: source.audio, label: source.label), startAtMs: resume,
                                info: .init(title: item.title, artist: item.channelName ?? "", artworkUrl: URL(string: item.thumbnailUrl)),
                                audioOnly: audioOnly)
                    return
                }
                if isBurst { try await Task.sleep(nanoseconds: 250_000_000) }
                let t0 = Date()
                let resolved = try await env.resolver.resolve(item.videoId)
                let resolveMs = Int(Date().timeIntervalSince(t0) * 1000)
                let potStatus = await env.poTokens.status
                let tried = resolved.attempts.map { $0.displayLine() }.joined(separator: "\n")
                // Nach einem abgelehnten Weg: bisherige Messwerte vorne anhängen, damit ein Fehler alle Wege zeigt.
                let earlier = isRouteRetry ? player.diag.joined(separator: "\n") + "\n— nächster Weg —\n" : ""
                let resolveNote = earlier + "Auflösung \(Int(Date().timeIntervalSince(t0) * 1000)) ms · \(resolved.clientLabel): \(resolved.summary)" + (tried.isEmpty ? "" : "\n" + tried)
                    + "\nPO-Token: " + potStatus
                try Task.checkCancellation()
                captions = resolved.playerData.captions
                if chapters.isEmpty { chapters = InnerTubeParser.parseChapters(description: resolved.playerData.details?.shortDescription ?? "") }
                var video = item
                if video.title == video.videoId, let details = resolved.playerData.details, !details.title.isEmpty {
                    video.title = details.title
                    if video.channelName == nil, !details.author.isEmpty { video.channelName = details.author }
                    if video.channelId == nil { video.channelId = details.channelId }
                    current = video
                }
                // Datensparmodus des Geräts: höchstens 480p, außer die Einstellung ist noch strenger.
                let cap = QualityPolicy.maxHeight(setting: qualityOverride ?? settings.maxResolution?.height, isConstrained: NetworkMonitor.shared.isConstrained,
                                                  isExpensive: NetworkMonitor.shared.isExpensive, cellularLimit: settings.cellularMaxResolution?.height,
                                                  chosenForVideo: qualityOverride != nil)
                let plan = try PlaybackSourcePlanner.plan(resolved, maxHeight: cap, audioOnly: audioOnly)
                sponsorTask = Task { await self.loadSponsorSegments(item.videoId) }
                // `await` darf nicht in einem `??`-Autoclosure stehen: darum ausgeschrieben.
                let resume: Int64
                if let startAtMs { resume = startAtMs }
                else if context == .music { resume = 0 }
                else { resume = await env.library.resumePositionMs(item.videoId) }
                // Ein neueres play() darf nicht von diesem veralteten Aufruf überschrieben werden.
                try Task.checkCancellation()
                // Musik behält das Standard-Tempo.
                let channel = context == .video ? resolved.playerData.details?.channelId ?? video.channelId : nil
                let stored = channel.flatMap { (UserDefaults.standard.dictionary(forKey: Self.speedsKey)?[$0] as? NSNumber)?.floatValue }
                appliedRate = stored ?? settings.defaultPlaybackSpeed
                speedKey = channel
                player.setRate(appliedRate)
                player.rewindsOnResume = context == .video && !plan.isLive
                #if os(iOS)
                player.player.audiovisualBackgroundPlaybackPolicy = settings.backgroundPlayback ? .continuesIfPossible : .automatic
                #endif
                // Lautstärke angleichen: nur absenken (laute Titel), nie anheben, damit nichts clippt.
                player.player.volume = PlaybackSourcePlanner.volume(loudnessDb: plan.loudnessDb, enabled: settings.loudnessNormalization)
                player.play(plan, startAtMs: resume, info: .init(title: video.title, artist: video.channelName ?? "",
                                              artworkUrl: URL(string: video.thumbnailUrl),
                                              expectedDurationMs: video.durationSeconds.map { $0 * 1000 }), resolveNote: resolveNote, resolveMs: resolveMs,
                            audioOnly: audioOnly)
            } catch is CancellationError {
            } catch {
                // Abgelöst: Der Fehler des alten Videos darf das neue nicht treffen.
                guard !Task.isCancelled else { return }
                playbackError = Self.describe(error)
                handleFailure()
            }
        }
    }

    #if os(iOS)
    private func localCopy(of videoId: String, audioOnly: Bool) async -> LocalMedia? {
        guard !brokenLocal.contains(videoId) else { return nil }
        let net = NetworkMonitor.shared
        guard let record = OfflinePreference.record(videoId: videoId, audioOnly: audioOnly,
                                                    metered: net.isExpensive || net.isConstrained || net.isOffline,
                                                    in: await env.downloadStore.all()),
              let name = record.fileLocation else { return nil }
        let file = DownloadManager.downloadsDirectory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return LocalMedia(file: file, label: record.qualityLabel, audio: record.kind == .audio)
    }
    #endif

    /// Kein Plan oder der geladene ist gescheitert.
    private var needsPrepare: Bool {
        if case .failed = player.state { return true }
        return player.plan == nil
    }

    /// Automatisch: erst einmal neu auflösen (anderer Weg, frische URLs); hilft das nicht, meldet `onUnplayable`
    /// (Musik springt weiter, Video zeigt den eingebetteten Player).
    private func handleFailure() {
        guard let item = current else { return }
        // Die automatisch gewählte Datei spielt nicht: streamen statt aufgeben.
        if autoLocalVideoId == item.videoId {
            autoLocalVideoId = nil; brokenLocal.insert(item.videoId); offline = nil
            reresolve(force: true)
            return
        }
        if recoveredFor != item.videoId {
            recoveredFor = item.videoId
            playbackError = nil // noch nicht anzeigen (sonst blitzt der eingebettete Player auf)
            reresolve(force: true)
        } else {
            player.abortPrepare()
            onUnplayable?(item)
        }
    }

    /// „Neu auflösen“: Zwischenspeicher dieses Videos verwerfen und an derselben Stelle neu starten.
    func reresolve(force: Bool = false) {
        // Abkühlzeit: wiederholtes Tippen darf keine Anfragewelle (Bot-Muster) auslösen.
        guard let item = current else { return }
        guard force || Date().timeIntervalSince(lastReresolve) > 30 else {
            let wait = "Bitte kurz warten (30 s) vor dem nächsten Neu-Auflösen."
            #if os(iOS)
            NoticeCenter.shared.show(wait)
            #else
            playbackError = playbackError ?? wait
            #endif
            return
        }
        lastReresolve = Date()
        player.keepPause()
        let pos = player.positionMs, audioOnly = lastAudioOnly, show = showPlayer, auto = autoplayAllowed
        Task { [weak self] in
            guard let self else { return }
            if current?.videoId == item.videoId, needsPrepare { playbackError = nil; player.prepare(startAtMs: pos) }
            await env.resolver.invalidate(item.videoId)
            // Inzwischen geschlossen oder anderes Video gestartet: nicht das alte wieder anwerfen.
            guard current?.videoId == item.videoId else { return }
            // 0 = noch nichts gespielt: dann gilt wie beim ersten Start die gespeicherte Stelle.
            play(item, audioOnly: audioOnly, showPlayer: show, keepQueue: true, startAtMs: pos > 0 ? pos : nil)
            autoplayAllowed = auto
        }
    }

    /// Qualität für dieses Video wählen: an derselben Stelle mit neuer Obergrenze starten (Auflösung kommt aus dem Zwischenspeicher).
    func setQuality(_ height: Int?) {
        guard let item = current, !item.isLive, offline == nil, height != qualityOverride else { return }
        qualityOverride = height
        let position = player.positionMs, auto = autoplayAllowed
        player.keepPause()
        play(item, audioOnly: lastAudioOnly, showPlayer: showPlayer, keepQueue: true, startAtMs: position)
        autoplayAllowed = auto
    }

    /// Abgelaufene Stream-Adressen: neu auflösen und an derselben Stelle weiter, ohne den Weg zu sperren.
    /// Höchstens einmal je Minute und Video, damit eine falsche Ablaufzeit keine Schleife erzeugt.
    private func refreshExpired(at positionMs: Int64, wantsPlayback: Bool) -> Bool {
        guard let item = current, offline == nil,
              lastExpiryRefresh.videoId != item.videoId || Date().timeIntervalSince(lastExpiryRefresh.at) > 60 else { return false }
        lastExpiryRefresh = (item.videoId, Date())
        let audioOnly = lastAudioOnly, show = showPlayer, auto = autoplayAllowed
        let position = player.plan?.isLive == true ? 0 : positionMs
        player.suspendForRefresh(wantsPlayback: wantsPlayback)
        Task { [weak self] in
            guard let self else { return }
            await env.resolver.invalidate(item.videoId)
            guard current?.videoId == item.videoId else { return }
            play(item, audioOnly: audioOnly, showPlayer: show, keepQueue: true, startAtMs: position > 0 ? position : nil)
            autoplayAllowed = auto
        }
        return true
    }

    /// Video ↔ „Nur Ton“ umschalten, an derselben Stelle; Warteschlange und Autoplay bleiben erhalten.
    func setAudioOnly(_ on: Bool) {
        guard let item = current, !item.isLive, on != lastAudioOnly else { return }
        let position = player.positionMs, auto = autoplayAllowed
        player.keepPause()
        play(item, audioOnly: on, showPlayer: showPlayer, keepQueue: true, startAtMs: position)
        autoplayAllowed = auto
    }

    /// Der Videoserver hat die Streams eines Wegs abgelehnt: Weg sperren, neu auflösen (nächster Weg), höchstens zweimal.
    private func retryWithNextRoute(_ routeLabel: String) -> Bool {
        guard routeRetries < 2, let item = current else { return false }
        routeRetries += 1
        let audioOnly = lastAudioOnly, show = showPlayer
        Task { [weak self] in
            guard let self else { return }
            await env.resolver.rejectRoute(videoId: item.videoId, routeLabel: routeLabel)
            guard current?.videoId == item.videoId else { return }
            // An der bisherigen Stelle weiter; 0 oder live: wie beim ersten Start.
            let position = player.plan?.isLive == true ? 0 : player.positionMs
            play(item, audioOnly: audioOnly, showPlayer: show, keepQueue: true, startAtMs: position > 0 ? position : nil, isRouteRetry: true)
        }
        return true
    }

    /// Deutscher Satz zu bekannten Gründen (steht über den technischen Zeilen), sonst `nil`.
    static func hint(for message: String) -> String? {
        let m = message.lowercased()
        if m.contains("requires payment") {
            return "Dieser Film ist bei YouTube kostenpflichtig (Kauf oder Leihe) und lässt sich in der App nicht abspielen. Wähle ein anderes Video."
        }
        if m.contains("unavailable") {
            return "Dieses Video ist bei YouTube nicht (mehr) verfügbar. Wähle ein anderes Video."
        }
        return nil
    }

    /// Lesbare Fehlermeldung samt den versuchten Wegen, damit ein Screenshot die Ursache zeigt.
    static func describe(_ error: Error) -> String {
        if let e = error as? PlaybackUnavailableError {
            let details = ([e.message] + e.attempts.map { $0.displayLine() }).joined(separator: "\n")
            guard let hint = hint(for: e.message) else { return details }
            return hint + "\n\nTechnische Details:\n" + details
        }
        if let e = error as? PlaybackPlanError { return e.message }
        let ns = error as NSError
        return "\(ns.localizedDescription) (\(ns.domain) \(ns.code))"
    }

    /// Lädt SponsorBlock-Segmente im Hintergrund; ohne Treffer oder bei Fehlern läuft die Wiedergabe unverändert.
    private func loadSponsorSegments(_ videoId: String) async {
        let settings = await env.settings.current()
        guard settings.sponsorBlockEnabled else { return }
        // Musik/„Nur Ton“: nur Nicht-Musik-Teile, andere Kategorien haben dort keinen Überspringen-Knopf.
        let categories = Set(SponsorCategory.allCases.filter { settings.skipMode($0) != .disabled && (!lastAudioOnly || $0 == .music_offtopic) })
        guard let segments = try? await env.sponsorBlock.segments(videoId, categories: categories), !segments.isEmpty,
              !Task.isCancelled, current?.videoId == videoId else { return }
        sponsorModes = Dictionary(uniqueKeysWithValues: SponsorCategory.allCases.map { ($0, settings.skipMode($0)) })
        sponsorSegments = segments
        skipPlanner = SponsorSkipPlanner(segments: segments, enabled: true, mode: { settings.skipMode($0) })
    }

    /// Fortschritt höchstens alle 10 s sichern (Datei wird je Speichern geschrieben).
    private func saveProgress(_ ms: Int64, force: Bool = false) {
        // Musik gehört nicht in „Weiterschauen“: Sie startet ohnehin immer bei 0. „Nur Ton“ bei Videos zählt mit.
        guard let item = current, context != .music, !(player.plan?.isLive ?? false), player.durationMs > 0 else { return }
        guard force || abs(ms - lastSavedAtMs) >= 10_000 else { return }
        lastSavedAtMs = ms
        let duration = player.durationMs
        Task {
            var title = item.title, channel = item.channelName
            // Titel noch unbekannt (nur ID): vorhandene Angaben im Verlauf behalten.
            if title == item.videoId, let old = await env.library.recentProgress(limit: .max).first(where: { $0.videoId == item.videoId }) {
                title = old.title ?? title; channel = channel ?? old.channelName
            }
            await env.library.saveProgress(videoId: item.videoId, positionMs: ms, durationMs: duration, title: title,
                                           channelName: channel, thumbnailUrl: item.thumbnailUrl)
        }
    }

    private func rememberSpeed(_ rate: Float) {
        guard let speedKey, rate > 0, rate != appliedRate else { return }
        appliedRate = rate
        var speeds = UserDefaults.standard.dictionary(forKey: Self.speedsKey) ?? [:]
        speeds[speedKey] = Double(rate)
        UserDefaults.standard.set(speeds, forKey: Self.speedsKey)
    }

    private func handleSkip(_ ms: Int64) {
        saveProgress(ms)
        guard var planner = skipPlanner else { return }
        let action = planner.update(positionMs: ms)
        skipPlanner = planner
        switch action {
        case .none: break
        case .seek(let to, let segment): player.seek(toMs: to); offerUndo(segment)
        case .showPrompt(let s): skipPrompt = s
        case .hidePrompt: skipPrompt = nil
        }
    }

    func skipPrompted() {
        guard var planner = skipPlanner, let target = planner.skipPrompted() else { return }
        skipPlanner = planner; skipPrompt = nil
        player.seek(toMs: target)
    }

    private func offerUndo(_ segment: SponsorSegment) {
        skippedSegment = segment
        skippedTask?.cancel()
        skippedTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.skippedSegment = nil
        }
    }

    /// „Zurück“ nach einem automatischen Sprung: Der Planer wertet das als Nutzersprung und überspringt nicht erneut.
    func undoSkip() {
        guard let segment = skippedSegment else { return }
        skippedSegment = nil
        player.seek(toMs: segment.startMs)
    }

    private func clearSponsorState() {
        skippedTask?.cancel()
        skipPlanner = nil; skipPrompt = nil; skippedSegment = nil; sponsorSegments = []
    }

    /// Schließen über den Mini-Player (Wischen oder X): mit „Rückgängig“, damit ein Versehen nichts kostet.
    func closeFromMiniPlayer() {
        guard let item = current else { return closePlayer() }
        #if os(iOS)
        let position = player.positionMs, context = self.context, audioOnly = lastAudioOnly, rest = queue, local = offline
        #endif
        closePlayer()
        #if os(iOS)
        NoticeCenter.shared.show("Wiedergabe beendet", action: .init(title: "Rückgängig") { [weak self] in
            guard let self, current == nil else { return }
            play(item, audioOnly: audioOnly, showPlayer: false, startAtMs: position > 0 && !item.isLive ? position : nil,
                 context: context, local: local)
            guard !rest.isEmpty else { return }
            queue = rest; queueRemaining = rest.count; autoplayAllowed = false
        })
        #endif
    }

    func closePlayer() {
        queue = []; queueRemaining = 0
        saveProgress(player.positionMs, force: true)
        task?.cancel(); relatedTask?.cancel(); sponsorTask?.cancel()
        clearSponsorState()
        player.stop(); current = nil; context = .video; showPlayer = false
    }
}

/// Parser laufen abseits des Hauptthreads, damit das Scrollen beim Nachladen nicht stockt.
func offMain<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await Task.detached(priority: .userInitiated, operation: work).value
}
