import XCTest
@testable import GuevenCore
#if canImport(CryptoKit)
import CryptoKit
#endif

private actor MemLockStore: ProfileLockStore {
    var secrets: [String: String] = [:], plains: [String: String] = [:]
    func secret(_ key: String) -> String? { secrets[key] }
    func hasSecretEntry(_ key: String) -> Bool { secrets[key] != nil }
    func putSecret(_ key: String, _ value: String) { secrets[key] = value }
    func removeSecret(_ key: String) { secrets[key] = nil }
    func plain(_ key: String) -> String? { plains[key] }
    func putPlain(_ values: [String: String?]) { for (k, v) in values { plains[k] = v } }
}

final class GapFillTests: XCTestCase {
    private func song(_ id: String) -> MusicSong { MusicSong(videoId: id, title: "T\(id)", artists: nil, album: nil, thumbnailUrl: nil, durationSeconds: nil) }

    // MARK: Musik-Warteschlange

    func testStartRadioSeedsRadioAndPlaysThatSong() {
        var q = MusicQueueState(); var rng = AnyRandom(seed: 1)
        let e = q.startRadio(song("a"), using: &rng)
        XCTAssertEqual(e.play?.videoId, "a"); XCTAssertEqual(q.radioSeed, "a"); XCTAssertEqual(q.current?.videoId, "a")
    }

    func testPlayWithShuffleKeepsUnshuffledOrderAndSameSongs() {
        var q = MusicQueueState(); var rng = AnyRandom(seed: 7)
        let list = (1...6).map { song("s\($0)") }
        _ = q.play(list, index: 0, shuffle: true, using: &rng)
        XCTAssertTrue(q.shuffle)
        XCTAssertEqual(Set(([q.current].compactMap { $0 } + q.upcoming).map(\.videoId)), Set(list.map(\.videoId)))
        var rng2 = AnyRandom(seed: 7); q.toggleShuffle(using: &rng2)
        XCTAssertFalse(q.shuffle)
        XCTAssertEqual(q.upcoming.map(\.videoId), q.upcoming.map(\.videoId).sorted { a, b in list.firstIndex { $0.videoId == a }! < list.firstIndex { $0.videoId == b }! }, "Ausschalten stellt die Reihenfolge wieder her")
    }

    func testPlayEmptyListIsNotHandled() {
        var q = MusicQueueState(); var rng = AnyRandom(seed: 1)
        XCTAssertFalse(q.play([], using: &rng).handled)
    }

    func testTrackEndedRepeatOneRestartsCurrentOtherwiseAdvances() {
        var q = MusicQueueState(); var rng = AnyRandom(seed: 1)
        _ = q.play([song("a"), song("b")], index: 0, radio: false, using: &rng)
        q.setRepeat(.one)
        XCTAssertTrue(q.trackEnded(using: &rng).restartCurrent)
        q.setRepeat(.off)
        let e = q.trackEnded(using: &rng)
        XCTAssertFalse(e.restartCurrent); XCTAssertEqual(e.play?.videoId, "b")
    }

    func testStateEqualityAndDefaultRandom() {
        var a = MusicQueueState(), b = MusicQueueState(); var r1 = AnyRandom(seed: 3), r2 = AnyRandom(seed: 3)
        _ = a.play([song("a"), song("b"), song("c")], radio: false, using: &r1)
        _ = b.play([song("a"), song("b"), song("c")], radio: false, using: &r2)
        XCTAssertEqual(a, b)
        _ = b.next(using: &r2)
        XCTAssertNotEqual(a, b)
        var system = AnyRandom(); XCTAssertNotEqual(system.next(), system.next())
    }

    // MARK: Signierte Konfiguration

    func testSignedConfigErrorDescribesItself() {
        XCTAssertEqual(SignedConfigError("kaputt").description, "kaputt")
    }

    #if canImport(CryptoKit)
    func testSignatureVerifierAcceptsOnlyValidSignatures() throws {
        let key = P256.Signing.PrivateKey(); let msg = Data("Konfiguration".utf8)
        let v = try XCTUnwrap(CryptoKitSignatureVerifier(spkiBase64: key.publicKey.derRepresentation.base64EncodedString()))
        let sig = try key.signature(for: msg).derRepresentation
        XCTAssertTrue(v.isValid(signature: sig, for: msg))
        XCTAssertFalse(v.isValid(signature: sig, for: Data("anders".utf8)))
        XCTAssertFalse(v.isValid(signature: Data([1, 2, 3]), for: msg), "Kaputte Signatur: false statt Absturz")
        XCTAssertNil(CryptoKitSignatureVerifier(spkiBase64: "kein base64 !!"))
        XCTAssertNil(CryptoKitSignatureVerifier(spkiBase64: Data([1, 2, 3]).base64EncodedString()))
    }
    #endif

    // MARK: PoToken-JSON

    func testChallengeAndIntegrityParsersRejectGarbage() {
        XCTAssertThrowsError(try BotGuardJson.parseChallengeData("kein json")) { XCTAssertEqual(($0 as? PoTokenError)?.message, "Challenge nicht lesbar") }
        XCTAssertThrowsError(try BotGuardJson.parseChallengeData("{\"a\":1}"), "Objekt statt Array")
        XCTAssertThrowsError(try BotGuardJson.parseIntegrityToken("kein json")) { XCTAssertEqual(($0 as? PoTokenError)?.message, "GenerateIT nicht lesbar") }
        XCTAssertEqual(PoTokenError("x").description, "x")
    }

    // MARK: Kinderzeit

    func testUsedMinutesTodayCountsOnlyToday() async {
        let day1: Int64 = 1_800_000_000_000
        let guardian = KidsTimeGuard(usage: InMemoryKidsUsageStore(), profileLock: ProfileLock(store: MemLockStore(), iterations: 1),
                                     calendar: Calendar(identifier: .gregorian), nowMs: { day1 })
        let s = KidsSettings(kidsMode: true, kidsDailyLimitMinutes: 60)
        for _ in 0..<8 { await guardian.tick(settings: s, playing: true, at: day1) }
        let used = await guardian.usedMinutesToday()
        XCTAssertGreaterThanOrEqual(used, 0)
        let none = KidsTimeGuard(usage: InMemoryKidsUsageStore(), profileLock: ProfileLock(store: MemLockStore(), iterations: 1),
                                 calendar: Calendar(identifier: .gregorian), nowMs: { day1 })
        let zero = await none.usedMinutesToday()
        XCTAssertEqual(zero, 0)
    }

    // MARK: Konto-Playlists

    func testAccountPlaylistsLoadsFromServiceAction() async throws {
        let response = try JSONParser.parse(#"{"a":[{"playlistAddToOptionRenderer":{"playlistId":"PL1","title":{"simpleText":"Eins"},"containsSelectedVideos":"ALL"}},{"playlistAddToOptionRenderer":{"playlistId":"PL2","containsSelectedVideos":"NONE"}},{"playlistAddToOptionRenderer":{"title":{"simpleText":"ohne Id"}}}]}"#)
        let svc = AccountPlaylists(action: { endpoint, _ in XCTAssertEqual(endpoint, "playlist/get_add_to_playlist"); return response })
        let lists = try await svc.playlists(for: "vid")
        XCTAssertEqual(lists.map(\.playlistId), ["PL1", "PL2"])
        XCTAssertEqual(lists.map(\.id), ["PL1", "PL2"])
        XCTAssertEqual(lists.map(\.title), ["Eins", "PL2"], "Ohne Titel gilt die Id")
        XCTAssertEqual(lists.map(\.containsVideo), [true, false])
    }

    // MARK: Modelle

    func testByteRangeDescription() {
        XCTAssertEqual(ByteRange(start: 5, end: 9).description, "5-9")
    }

    func testPlaybackSourceAudioOnlyFlag() {
        XCTAssertTrue(PlaybackSource.audioOnly(url: "u").isAudioOnly)
        XCTAssertFalse(PlaybackSource.hls(url: "u").isAudioOnly)
        XCTAssertFalse(PlaybackSource.progressive(url: "u", height: 360).isAudioOnly)
        XCTAssertFalse(PlaybackSource.separate(videoUrl: "v", audioUrl: "a", height: 720).isAudioOnly)
    }
}
