import SwiftUI
import Combine
import os
import GuevenCore

/// Musikwiedergabe: Warteschlangenlogik aus GuevenCore (`MusicQueueState`), Ton über `AppModel`/`PlayerManager`.
/// Apple-only, ungetestet.
@MainActor
final class MusicModel: ObservableObject {
    @Published private(set) var queue = MusicQueueState()
    @Published private(set) var sections: [MusicSection] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    /// Liedtext des laufenden Titels (`nil`: nicht geladen oder keiner vorhanden, siehe [lyricsState]).
    @Published private(set) var lyrics: MusicLyrics?
    enum LyricsState: Equatable { case idle, loading, loaded, none, failed }
    @Published private(set) var lyricsState: LyricsState = .idle
    private var lyricsVideoId: String?

    private static let log = Logger(subsystem: "GuevenTube", category: "playback")

    /// Der Strom läuft deutlich über das Titelende hinaus (z. B. 10:43 statt 5:22): Titel gilt als beendet.
    /// Bedingung: Position > bekannte Dauer + 3 s und Stromdauer > 1,5 × bekannte Dauer.
    nonisolated static func streamOutlastsTrack(positionMs: Int64, knownSeconds: Int64?, streamDurationMs: Int64) -> Bool {
        guard let known = knownSeconds, known > 0 else { return false }
        return positionMs > known * 1000 + 3_000 && streamDurationMs > known * 1000 * 3 / 2
    }

    private let app: AppModel
    private var rng = AnyRandom()
    private var refillGate = RefillGate()
    private var endObserver: AnyCancellable?

    /// Geliketen Titel (neueste zuerst) und ihre IDs für das Herz in Player und Listen.
    @Published private(set) var favorites: [MusicSong] = []
    @Published private(set) var favoriteIds: Set<String> = []
    private let library = AppEnvironment.shared.library

    func reloadFavorites() async {
        let items = await library.favoriteSongItems()
        favorites = items.map { MusicSong(videoId: $0.videoId, title: $0.title, artists: $0.channelName, album: nil,
                                          thumbnailUrl: $0.thumbnailUrl, durationSeconds: $0.durationSeconds) }
        favoriteIds = Set(items.map(\.videoId))
    }

    /// Eigene Musik-Playlists (für „Zu Playlist hinzufügen“ in Kontextmenüs).
    @Published private(set) var playlists: [LocalPlaylistWithCount] = []
    func reloadPlaylists() async { playlists = await library.musicPlaylists() }
    func add(_ song: MusicSong, toPlaylist id: Int64) {
        Task { await library.add(Self.video(song), to: id); await reloadPlaylists() }
    }

    func isFavorite(_ song: MusicSong) -> Bool { favoriteIds.contains(song.videoId) }

    func toggleFavorite(_ song: MusicSong) {
        let liked = !favoriteIds.contains(song.videoId)
        // Sofort im UI, dann speichern.
        if liked { favoriteIds.insert(song.videoId) } else { favoriteIds.remove(song.videoId) }
        let video = VideoItem(videoId: song.videoId, title: song.title, channelName: song.artists,
                              thumbnailUrl: song.thumbnailUrl ?? InnerTubeParser.fallbackThumbnail(song.videoId), durationSeconds: song.durationSeconds)
        Task { await library.setFavoriteSong(video, liked: liked); await reloadFavorites() }
    }

    private var currentObserver: AnyCancellable?
    private var playingObserver: AnyCancellable?
    private var consecutiveSkips = 0
    private var positionObserver: AnyCancellable?
    private var prefetchedFor: String?
    private var outlastedFor: String?
    #if os(iOS)
    private let session = MusicSessionStore(fileURL: URL.applicationSupportDirectory.appendingPathComponent("music-session.json"))
    private var sessionObservers: [AnyCancellable] = []
    #endif

    init(app: AppModel) {
        self.app = app
        Task { await reloadFavorites(); await reloadPlaylists() }
        #if os(iOS)
        // UI-Tests (`-offlineMock YES`) starten ohne die Sitzung eines früheren Tests.
        if !UserDefaults.standard.bool(forKey: "offlineMock"), let saved = session.load() {
            queue.restore(current: saved.current.toSong(), upcoming: saved.queue.map { $0.toSong() },
                          repeatMode: MusicRepeat(rawValue: saved.repeatMode) ?? .off, radio: saved.radio)
        }
        // `dropFirst`: Das Zurückholen selbst darf die Altersgrenze der Datei nicht verlängern.
        $queue.dropFirst().debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] state in self?.saveSession(state) }.store(in: &sessionObservers)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { if let self { self.saveSession(self.queue) } } }.store(in: &sessionObservers)
        #endif
        // Weiter/Zurück auf Sperrbildschirm und in der Kopfhörer-Steuerung nur, solange ein Musiktitel läuft.
        currentObserver = app.$current.sink { [weak self] item in
            guard let self else { return }
            let isMusic = item != nil && self.app.context == .music && item?.videoId == self.queue.current?.videoId
            if isMusic {
                self.app.player.trackCommands = (next: { [weak self] in self?.next() }, previous: { [weak self] in self?.previous() })
            } else {
                self.app.player.trackCommands = nil
            }
        }
        // Titel spielt nicht (auch nach automatischer Wiederherstellung): zum nächsten springen, höchstens 3× in Folge.
        app.onUnplayable = { [weak self] item in
            guard let self, self.app.isMusicPlayback(of: item.videoId), item.videoId == self.queue.current?.videoId else { return }
            // Endet hier die Wiedergabe, muss der Grund sichtbar sein (sonst steht die Musik stumm auf Pause).
            #if os(iOS)
            if self.consecutiveSkips >= 3 || self.queue.upcoming.isEmpty {
                // Nur die erste Zeile: Die Liste der Abspielwege passt nicht in einen Hinweis.
                let reason = self.app.playbackError ?? "Der Titel lässt sich nicht abspielen."
                NoticeCenter.shared.show(String(reason.prefix { $0 != "\n" }))
            }
            #endif
            guard self.consecutiveSkips < 3 else { return }
            self.consecutiveSkips += 1
            self.next()
        }
        playingObserver = app.player.$state.removeDuplicates().sink { [weak self] state in
            if state == .playing { self?.consecutiveSkips = 0 }
        }
        // `receive`: `@Published` meldet vor dem Setzen; Neustart oder nächster Titel würden sonst vom alten Wert überschrieben.
        endObserver = app.player.$state.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] state in
            if state == .ended { self?.trackEnded() }
        }
        // Nur der nächste Titel, ca. 20 s vor Ende: URL vorab auflösen (kein Puffern, kein ganzes Playlist-Vorabladen).
        positionObserver = app.player.clock.$positionMs.receive(on: DispatchQueue.main).sink { [weak self] ms in
            // Strom viel länger als der Titel laut YouTube Music (z. B. 10:43 statt 5:22): beim Titelende weiter, nicht erst am Stromende.
            // Nur während der Wiedergabe: das letzte Zeit-Signal beim Titelwechsel (Pause) gehört noch zum alten Strom.
            if let self, self.app.player.state == .playing, let cur = self.queue.current, self.app.isMusicPlayback(of: cur.videoId),
               Self.streamOutlastsTrack(positionMs: ms, knownSeconds: cur.durationSeconds, streamDurationMs: self.app.player.streamDurationMs) {
                Self.log.warning("Strom länger als Titel: \(cur.videoId, privacy: .private) bekannt \(cur.durationSeconds ?? 0) s, Strom \(self.app.player.streamDurationMs) ms, Position \(ms) ms, Weg \(self.app.player.plan?.qualityLabel ?? "?", privacy: .public) · \(self.app.player.plan?.clientLabel ?? "?", privacy: .public)")
                // Je Titel nur einmal (sonst bei jedem Takt ein Nachschub), solange die Position hinter dem Titelende bleibt.
                if self.outlastedFor != cur.videoId { self.outlastedFor = cur.videoId; self.trackEnded() }
                return
            }
            self?.outlastedFor = nil
            guard let self, let cur = self.queue.current, self.app.isMusicPlayback(of: cur.videoId),
                  self.app.player.durationMs > 0, self.app.player.durationMs - ms < 20_000,
                  let next = self.queue.upcoming.first, self.prefetchedFor != next.videoId else { return }
            self.prefetchedFor = next.videoId
            Task { _ = await self.app.env.resolver.prefetch(next.videoId) }
        }
    }

    // MARK: Laden

    /// Suchfilter von YouTube Music (`params` wie in ytmusicapi); `nil`: alles.
    enum SearchFilter: String, CaseIterable, Identifiable {
        case all, songs, videos, albums, artists, playlists
        var id: String { rawValue }
        var title: String {
            switch self { case .all: "Alle"; case .songs: "Songs"; case .videos: "Videos"; case .albums: "Alben"; case .artists: "Interpreten"; case .playlists: "Playlists" }
        }
        var params: String? {
            let tail = "AWoMEA4QChADEAQQCRAF"
            switch self {
            case .all: return nil
            case .songs: return "EgWKAQII" + tail
            case .videos: return "EgWKAQIQ" + tail
            case .albums: return "EgWKAQIY" + tail
            case .artists: return "EgWKAQIg" + tail
            case .playlists: return "EgWKAQIo" + tail
            }
        }
    }

    @Published private(set) var continuation: String?
    @Published private(set) var loadingMore = false
    @Published var filter: SearchFilter = .all
    @Published private(set) var searchQuery = ""
    /// Jede neue Anfrage zählt hoch; Antworten älterer Anfragen werden verworfen.
    private var generation = 0
    private var continuationEndpoint = "search"

    /// Startseite nach Geschmack: 1. persönliche Startseite des Kontos (YouTube Music), 2. sonst Mixe aus den eigenen Lieblingssongs,
    /// 3. nur ohne beides die allgemeine Startseite (Standardvorschläge von YouTube Music).
    func loadHome() async {
        searchQuery = ""
        await reloadFavorites()
        let service = app.env.innerTube
        let home: [(String, JSON)] = [("browseId", .string("FEmusic_home"))]
        let hasAccount = await service.hasAccount()
        if hasAccount {
            let accepted = AcceptedFlag()
            await load(endpoint: "browse") { try await service.music("browse", withAccount: true, accountAccepted: { accepted.value = $0 }, payload: home) }
            if accepted.value, !sections.isEmpty { return }
        }
        let gen = generation
        if !hasAccount { loading = true }
        let personal = await personalSections()
        if !hasAccount { loading = false }
        guard gen == generation, searchQuery.isEmpty else { return }
        if let personal { generation += 1; sections = personal; continuation = nil; error = nil }
        else if !hasAccount { await load(endpoint: "browse") { try await self.musicCall("browse", home) } }
    }

    /// Radio-Titel (`RDAMVM<id>`) von bis zu drei zufälligen Lieblingssongs; `nil` ohne Lieblingssongs oder ohne Treffer.
    private func personalSections() async -> [MusicSection]? {
        let seeds = Array(favorites.shuffled().prefix(3))
        guard !seeds.isEmpty else { return nil }
        var radios: [[MusicSong]] = []
        for seed in seeds {
            let json = try? await musicCall("next", [("videoId", .string(seed.videoId)), ("playlistId", .string("RDAMVM\(seed.videoId)")),
                                                      ("isAudioOnly", .bool(true))])
            radios.append(json.map { MusicParser.parseQueue($0).songs } ?? [])
        }
        let out = MusicRecommendations.sections(seeds: seeds, radios: radios, excluding: favoriteIds)
        return out.isEmpty ? nil : out
    }

    func search(_ q: String) async {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searchQuery = text
        var payload: [(String, JSON)] = [("query", .string(text))]
        if let p = filter.params { payload.append(("params", .string(p))) }
        await load(endpoint: "search") { try await self.musicCall("search", payload) }
    }

    func setFilter(_ f: SearchFilter) async {
        guard f != filter else { return }
        filter = f
        if !searchQuery.isEmpty { await search(searchQuery) }
    }

    /// Weitere Treffer derselben Liste (Suche mit Filter, Startseite).
    func loadMore() async {
        guard let token = continuation, !loading, !loadingMore else { return }
        let gen = generation
        loadingMore = true; defer { if gen == generation { loadingMore = false } }
        do {
            let json = try await musicCall(continuationEndpoint, [("continuation", .string(token))])
            let page = await offMain { MusicParser.parseSections(json) }
            guard gen == generation else { return }
            var merged = sections
            var known = Set(merged.flatMap { $0.items.map(\.key) })
            for s in page.sections {
                let fresh = s.items.filter { known.insert($0.key).inserted }
                if fresh.isEmpty { continue }
                if s.title.isEmpty, let last = merged.indices.last { merged[last].items += fresh } else { merged.append(MusicSection(title: s.title, items: fresh)) }
            }
            sections = merged
            continuation = page.continuation == token ? nil : page.continuation
        } catch { guard gen == generation else { return }; continuation = nil }
    }

    /// Eigenständige Musiksuche (z. B. globale Suche): verändert weder `sections` noch `searchQuery`.
    func quickSearch(_ q: String) async throws -> [MusicItem] {
        let text = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let page = MusicParser.parseSections(try await musicCall("search", [("query", .string(text))]))
        var seen = Set<String>()
        return page.sections.flatMap(\.items).filter { seen.insert($0.key).inserted }
    }

    /// Album-, Playlist- oder Interpretenseite.
    func detail(_ browseId: String) async throws -> MusicDetail {
        MusicParser.parseDetail(try await musicCall("browse", [("browseId", .string(browseId))]))
    }

    private func load(endpoint: String, _ call: () async throws -> JSON) async {
        generation += 1; let gen = generation; continuationEndpoint = endpoint; continuation = nil
        loadingMore = false // ein verworfenes Nachladen darf den Spinner nicht dauerhaft stehen lassen
        loading = true; defer { if gen == generation { loading = false } }
        do {
            let json = try await call()
            let page = await offMain { MusicParser.parseSections(json) }
            guard gen == generation else { return }
            sections = page.sections; continuation = page.continuation
            error = sections.isEmpty ? "Keine Ergebnisse." : nil
        } catch { guard gen == generation else { return }; self.error = GTError.text(error) }
    }

    private func musicCall(_ endpoint: String, _ payload: [(String, JSON)]) async throws -> JSON {
        try await app.env.innerTube.music(endpoint, withAccount: false, payload: payload)
    }

    // MARK: Lieblingssongs von YouTube Music („Gefällt mir“-Playlist `VLLM`, braucht das angemeldete Konto)

    enum LikedState: Equatable { case idle, loading, loaded, signedOut, failed(String) }
    @Published private(set) var liked: [MusicSong] = []
    @Published private(set) var likedState: LikedState = .idle
    private final class AcceptedFlag: @unchecked Sendable { var value = false }

    /// Erst YouTube Music (`WEB_REMIX`); lehnt es den Token ab oder liefert nichts, dieselbe Playlist über den TV-Client,
    /// mit dem auch Verlauf und Abos funktionieren.
    func loadLiked() async {
        guard likedState != .loading else { return }
        likedState = .loading
        let service = app.env.innerTube
        guard await service.hasAccount() else { likedState = .signedOut; return }
        var note: String?
        do {
            if let songs = try await likedFromMusic(service), !songs.isEmpty { liked = songs; likedState = .loaded; return }
        } catch { note = GTError.text(error) }
        do {
            liked = try await likedFromYouTube(service)
            likedState = liked.isEmpty ? (note.map { .failed($0) } ?? .loaded) : .loaded
        } catch { likedState = .failed(GTError.text(error)) }
    }

    /// `nil`: YouTube Music hat den Token abgelehnt (anonyme Antwort wäre eine leere Seite).
    private func likedFromMusic(_ service: InnerTubeService) async throws -> [MusicSong]? {
        let accepted = AcceptedFlag()
        func call(_ payload: [(String, JSON)]) async throws -> JSON {
            try await service.music("browse", withAccount: true, accountAccepted: { accepted.value = $0 }, payload: payload)
        }
        let first = try await call([("browseId", .string("VLLM"))])
        guard accepted.value else { return nil }
        var songs = MusicParser.parseDetail(first).tracks
        var token = MusicParser.parseSections(first).continuation
        var pages = 0
        while let t = token, pages < 20 {
            pages += 1
            let page = MusicParser.parseSections(try await call([("continuation", .string(t))]))
            songs += page.sections.flatMap(\.items).compactMap { if case .song(let s) = $0 { return s } else { return nil } }
            token = page.continuation == t ? nil : page.continuation
        }
        return Self.unique(songs)
    }

    private func likedFromYouTube(_ service: InnerTubeService) async throws -> [MusicSong] {
        var songs: [MusicSong] = []
        var token: String?
        var json = try await service.browse(browseId: "VLLM")
        for _ in 0..<20 {
            let page = InnerTubeParser.parseFeed(json, defaultShelfTitle: "Lieblingssongs")
            songs += page.shelves.flatMap(\.items).map {
                MusicSong(videoId: $0.videoId, title: $0.title, artists: $0.channelName, album: nil,
                          thumbnailUrl: $0.thumbnailUrl, durationSeconds: $0.durationSeconds)
            }
            guard let t = page.continuation, t != token else { break }
            token = t
            json = try await service.browse(browseId: nil, continuation: t)
        }
        return Self.unique(songs)
    }

    private static func unique(_ songs: [MusicSong]) -> [MusicSong] {
        var seen = Set<String>()
        return songs.filter { !$0.videoId.isEmpty && seen.insert($0.videoId).inserted }
    }

    // MARK: Warteschlange

    func play(_ songs: [MusicSong], index: Int = 0) {
        let effect = queue.play(songs, index: index, using: &rng)
        run(effect)
    }

    func next() { run(queue.next(using: &rng)); touchSleepTimer() }
    func previous() { run(queue.previous(positionMs: app.player.positionMs)); touchSleepTimer() }

    private func touchSleepTimer() {
        #if os(iOS)
        SleepTimer.shared.touch()
        #endif
    }

    #if os(iOS)
    private func saveSession(_ state: MusicQueueState) {
        guard let current = state.current else { return }
        try? session.save(current: current, queue: state.upcoming, repeatMode: state.repeatMode, radio: state.radioSeed != nil)
    }

    /// Titel, bei dem nach einem Neustart oder Beenden weitergehört werden kann.
    var resumableSong: MusicSong? { app.isMusicPlayback(of: queue.current?.videoId) ? nil : queue.current }

    func resumeSession() {
        guard let song = queue.current else { return }
        var effect = MusicQueueEffect()
        effect.play = song
        run(effect)
    }
    #endif
    func toggleShuffle() { queue.toggleShuffle(using: &rng) }
    func cycleRepeat() { queue.cycleRepeat() }

    /// „Als Nächstes spielen“: reiht vor den kommenden Titeln ein; ohne laufende Musik startet der Titel sofort.
    func playNext(_ song: MusicSong) {
        guard app.isMusicPlayback(of: queue.current?.videoId) else { return startNow(song) }
        run(queue.playNext(song, using: &rng))
    }
    /// „Zur Warteschlange hinzufügen“: ans Ende; ohne laufende Musik startet der Titel sofort.
    func enqueue(_ song: MusicSong) {
        guard app.isMusicPlayback(of: queue.current?.videoId) else { return startNow(song) }
        run(queue.enqueue(song, using: &rng))
    }
    /// Die alte Warteschlange bleibt nach dem Beenden stehen: ohne laufende Musik neu beginnen.
    private func startNow(_ song: MusicSong) { run(queue.play([song], radio: false, using: &rng)) }
    func jumpToQueue(_ index: Int) { run(queue.jumpTo(index)) }
    func removeFromQueue(at index: Int) { queue.remove(at: index) }
    /// Ziehen in der Liste (`onMove`): [destination] ist die Einfügeposition vor dem Entfernen.
    func moveInQueue(from source: IndexSet, to destination: Int) {
        guard let from = source.first else { return }
        queue.move(from: from, to: destination > from ? destination - 1 : destination)
    }

    /// Lädt den Liedtext des laufenden Titels (einmal je Titel; `retry` erzwingt einen neuen Versuch nach einem Fehler).
    func loadLyrics(retry: Bool = false) async {
        guard let song = queue.current else { return }
        if lyricsVideoId == song.videoId, lyricsState != .idle, !(retry && lyricsState == .failed) { return }
        lyricsVideoId = song.videoId; lyrics = nil; lyricsState = .loading
        do {
            let json = try await musicCall("next", [("videoId", .string(song.videoId)), ("playlistId", .string("RDAMVM\(song.videoId)")),
                                                    ("isAudioOnly", .bool(true))])
            guard let browseId = MusicParser.parseQueue(json).lyricsBrowseId else { finishLyrics(song.videoId, nil, .none); return }
            let page = try await musicCall("browse", [("browseId", .string(browseId))])
            if let text = MusicParser.parseLyrics(page) { finishLyrics(song.videoId, text, .loaded) } else { finishLyrics(song.videoId, nil, .none) }
        } catch {
            // Player-Fenster geschlossen (Task abgebrochen): kein Fehler, beim nächsten Öffnen neu laden.
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                if lyricsVideoId == song.videoId { lyricsVideoId = nil; lyricsState = .idle; lyrics = nil }
            } else { finishLyrics(song.videoId, nil, .failed) }
        }
    }

    private func finishLyrics(_ videoId: String, _ text: MusicLyrics?, _ state: LyricsState) {
        guard lyricsVideoId == videoId else { return } // inzwischen anderer Titel
        lyrics = text; lyricsState = state
    }

    private func trackEnded() {
        // Nur reagieren, wenn der beendete Titel wirklich der Musiktitel ist (nicht ein später gestartetes Video).
        guard let cur = queue.current, app.isMusicPlayback(of: cur.videoId) else { return }
        let effect = queue.trackEnded(using: &rng)
        // Nichts folgt: anhalten, auch wenn der Strom noch weiterläuft.
        if effect.play == nil, !effect.restartCurrent { app.player.pause() }
        run(effect)
    }

    private func run(_ e: MusicQueueEffect) {
        if let song = e.play { start(song) }
        else if e.restartCurrent { app.player.seek(toMs: 0); app.player.resume() }
        if let seed = e.refillSeed { Task { await refill(seed, startWhenLoaded: e.refillStartsPlayback) } }
        else if e.play != nil, queue.upcoming.count < MusicQueueState.refillBelow, let seed = queue.radioSeed {
            Task { await refill(seed, startWhenLoaded: false) }
        }
    }

    static func video(_ song: MusicSong) -> VideoItem {
        VideoItem(videoId: song.videoId, title: song.title, channelName: song.artists,
                  thumbnailUrl: song.thumbnailUrl ?? InnerTubeParser.fallbackThumbnail(song.videoId), durationSeconds: song.durationSeconds)
    }

    private func start(_ song: MusicSong) {
        let item = Self.video(song)
        Task { [library] in await library.recordMusicPlay(item) } // Musik-Verlauf („Zuletzt gehört“)
        // showPlayer unverändert lassen: sonst schließt jeder Titelwechsel den offenen Now-Playing-Bildschirm (tvOS).
        app.play(item, audioOnly: true, showPlayer: app.showPlayer, context: .music)
    }

    /// Radio-Nachschub (`next` mit `RDAMVM<id>`, wie Android).
    private func refill(_ seed: String, startWhenLoaded: Bool) async {
        // Nachschub ohne Start nicht doppelt anfragen, solange derselbe Seed schon lädt; ein Nachschub mit Start läuft immer.
        guard refillGate.begin(seed: seed, startWhenLoaded: startWhenLoaded) else { return }
        defer { refillGate.end(seed: seed) }
        do {
            let json = try await musicCall("next", [("videoId", .string(seed)), ("playlistId", .string("RDAMVM\(seed)")),
                                                    ("isAudioOnly", .bool(true))])
            let songs = MusicParser.parseQueue(json).songs
            // Inzwischen beendet, Video gestartet oder anderer Titel: nicht mehr die Wiedergabe übernehmen.
            if startWhenLoaded, !(app.isMusicPlayback(of: seed) && queue.current?.videoId == seed) { return }
            let result = queue.applyRadio(songs, startWhenLoaded: startWhenLoaded, using: &rng)
            if let song = result.effect.play { start(song) }
        } catch { self.error = GTError.text(error) }
    }
}

/// Verhindert parallele Radio-Nachschub-Anfragen für denselben Seed (jeder Titelwechsel unter der Schwelle löste eine aus).
struct RefillGate {
    private var running: Set<String> = []
    /// `true` = Anfrage darf starten. Mit `startWhenLoaded` immer, weil dann der Nutzer auf den Start wartet.
    mutating func begin(seed: String, startWhenLoaded: Bool) -> Bool {
        if !startWhenLoaded, running.contains(seed) { return false }
        running.insert(seed)
        return true
    }
    mutating func end(seed: String) { running.remove(seed) }
}
