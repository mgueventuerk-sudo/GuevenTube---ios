import XCTest
@testable import GuevenCore
#if canImport(CryptoKit)
import CryptoKit
#endif

final class EnumTableTests: XCTestCase {
    func testSkipModeNamesAreDistinctAndNonEmpty() {
        let names = SkipMode.allCases.map(\.displayName)
        XCTAssertEqual(Set(names).count, SkipMode.allCases.count); XCTAssertFalse(names.contains(""))
        XCTAssertEqual(SkipMode(rawValue: "AUTO_SKIP"), .autoSkip)
    }

    func testSponsorCategoryTables() {
        XCTAssertEqual(SponsorCategory.allCases.count, 8)
        XCTAssertEqual(Set(SponsorCategory.allCases.map(\.displayName)).count, 8)
        XCTAssertEqual(Set(SponsorCategory.allCases.map(\.colorArgb)).count, 8, "Jede Kategorie braucht eine eigene Farbe")
        for c in SponsorCategory.allCases {
            XCTAssertEqual(c.colorArgb >> 24, 0xFF, "\(c): voll deckend")
            XCTAssertEqual(SponsorCategory.fromApiKey(c.apiKey), c)
        }
        XCTAssertNil(SponsorCategory.fromApiKey("gibt-es-nicht"))
        XCTAssertEqual(SponsorCategory.sponsor.defaultMode, .autoSkip)
        XCTAssertEqual(SponsorCategory.intro.defaultMode, .showInSeekbar)
        XCTAssertEqual(SponsorCategory.music_offtopic.defaultMode, .manualSkip)
        XCTAssertEqual(SponsorCategory.filler.defaultMode, .disabled)
    }

    func testSubscriptionSortCyclesThroughAllCases() {
        var s = SubscriptionSort.youtube; var seen: [SubscriptionSort] = []
        for _ in SubscriptionSort.allCases { seen.append(s); s = s.next() }
        XCTAssertEqual(s, .youtube, "Nach einem Durchlauf wieder am Anfang")
        XCTAssertEqual(Set(seen).count, SubscriptionSort.allCases.count)
        XCTAssertEqual(Set(SubscriptionSort.allCases.map(\.label)).count, SubscriptionSort.allCases.count)
    }
}

final class Pbkdf2ExtraTests: XCTestCase {
    // RFC-7914-Testwerte für PBKDF2-HMAC-SHA256 ("password"/"salt").
    private let pw = Array("password".utf8), salt = Array("salt".utf8)
    private func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02x", $0) }.joined() }

    func testKnownVectors() {
        XCTAssertEqual(hex(Pbkdf2.deriveKey(password: pw, salt: salt, iterations: 1)), "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")
        XCTAssertEqual(hex(Pbkdf2.deriveKey(password: pw, salt: salt, iterations: 2)), "ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43")
    }

    func testPureSwiftMatchesPlatformImplementation() {
        for iterations in [1, 2, 50] {
            XCTAssertEqual(Pbkdf2.pureSwift(password: pw, salt: salt, iterations: iterations, length: 32),
                           Pbkdf2.deriveKey(password: pw, salt: salt, iterations: iterations))
        }
    }

    func testLongerOutputUsesSeveralBlocksAndEmptyPasswordWorks() {
        let long = Pbkdf2.pureSwift(password: pw, salt: salt, iterations: 3, length: 70)
        XCTAssertEqual(long.count, 70)
        XCTAssertEqual(Array(long.prefix(32)), Pbkdf2.pureSwift(password: pw, salt: salt, iterations: 3, length: 32))
        XCTAssertEqual(Pbkdf2.deriveKey(password: [], salt: salt, iterations: 1).count, 32)
    }

    func testLongHmacKeyIsHashedFirst() {
        let key = [UInt8](repeating: 0x41, count: 100)
        XCTAssertEqual(Pbkdf2.hmacSHA256(key: key, message: [1, 2, 3]), Pbkdf2.hmacSHA256(key: SHA256Hash.digest(key), message: [1, 2, 3]))
    }
}

#if canImport(CryptoKit)
final class CryptoKitLinkPrimitivesTests: XCTestCase {
    private let p = CryptoKitLinkPrimitives()

    func testRandomBytesLengthAndVariation() {
        XCTAssertEqual(p.randomBytes(0).count, 0)
        XCTAssertEqual(p.randomBytes(32).count, 32)
        XCTAssertNotEqual(p.randomBytes(32), p.randomBytes(32))
    }

    func testEcdhIsSymmetric() throws {
        let a = try p.newKeyPair(), b = try p.newKeyPair()
        let s1 = try p.ecdh(privateKey: a.privateKey, peerPublicKey: b.publicKey)
        let s2 = try p.ecdh(privateKey: b.privateKey, peerPublicKey: a.publicKey)
        XCTAssertEqual(s1, s2); XCTAssertEqual(s1.count, 32)
        let c = try p.newKeyPair()
        XCTAssertNotEqual(s1, try p.ecdh(privateKey: a.privateKey, peerPublicKey: c.publicKey))
    }

    func testEcdhRejectsGarbageKeys() throws {
        let a = try p.newKeyPair()
        XCTAssertThrowsError(try p.ecdh(privateKey: a.privateKey, peerPublicKey: Data([1, 2, 3])))
        XCTAssertThrowsError(try p.ecdh(privateKey: Data([1, 2, 3]), peerPublicKey: a.publicKey))
    }

    func testSignAndVerify() throws {
        let k = try p.newKeyPair(); let m = Data("Nachricht".utf8)
        let sig = try p.sign(privateKey: k.privateKey, message: m)
        XCTAssertTrue(p.verify(publicKey: k.publicKey, message: m, signature: sig))
        XCTAssertFalse(p.verify(publicKey: k.publicKey, message: Data("andere".utf8), signature: sig))
        XCTAssertFalse(p.verify(publicKey: try p.newKeyPair().publicKey, message: m, signature: sig))
        XCTAssertFalse(p.verify(publicKey: k.publicKey, message: m, signature: Data([0, 1, 2])), "Kaputte Signatur: false statt Absturz")
        XCTAssertFalse(p.verify(publicKey: Data([9]), message: m, signature: sig), "Kaputter Schlüssel: false statt Absturz")
    }

    private func sealed(_ text: Data) throws -> (key: Data, nonce: Data, box: Data) {
        let key = p.randomBytes(32), nonce = p.randomBytes(12)
        return (key, nonce, try p.seal(key: key, nonce: nonce, plaintext: text))
    }

    func testSealOpenRoundTrip() throws {
        let text = Data("geheim ✓".utf8); let s = try sealed(text)
        XCTAssertEqual(s.box.count, text.count + 16, "Chiffretext ‖ 16-Byte-Tag")
        XCTAssertEqual(try p.open(key: s.key, nonce: s.nonce, ciphertext: s.box), text)
    }

    func testOpenRejectsTamperedCiphertext() throws {
        let s = try sealed(Data("geheim".utf8))
        var bad = Data(s.box); bad[bad.startIndex] ^= 1
        XCTAssertThrowsError(try p.open(key: s.key, nonce: s.nonce, ciphertext: bad))
    }

    func testOpenRejectsWrongKey() throws {
        let s = try sealed(Data("geheim".utf8))
        XCTAssertThrowsError(try p.open(key: p.randomBytes(32), nonce: s.nonce, ciphertext: s.box))
    }

    func testOpenRejectsWrongNonce() throws {
        let s = try sealed(Data("geheim".utf8))
        XCTAssertThrowsError(try p.open(key: s.key, nonce: p.randomBytes(12), ciphertext: s.box))
    }

    func testOpenRejectsTooShortFrame() throws {
        XCTAssertThrowsError(try p.open(key: p.randomBytes(32), nonce: p.randomBytes(12), ciphertext: Data([1, 2, 3])))
    }

    func testEmptyPlaintext() throws {
        let key = p.randomBytes(32), nonce = p.randomBytes(12)
        let sealed = try p.seal(key: key, nonce: nonce, plaintext: Data())
        XCTAssertEqual(sealed.count, 16)
        XCTAssertEqual(try p.open(key: key, nonce: nonce, ciphertext: sealed), Data())
    }
}
#endif

#if canImport(Security)
final class KeychainSecretBackendTests: XCTestCase {
    private let backend = KeychainSecretBackend(service: "de.gueventube.tests.\(UUID().uuidString)")

    override func tearDown() { backend.delete("a"); backend.delete("b") }

    func testWriteReadOverwriteDelete() throws {
        XCTAssertEqual(backend.read("a"), .missing)
        do { try backend.write("a", Data("eins".utf8)) }
        catch { throw XCTSkip("Schlüsselbund im Testlauf nicht beschreibbar: \(error)") }
        XCTAssertEqual(backend.read("a"), .value(Data("eins".utf8)))
        try backend.write("a", Data("zwei".utf8))
        XCTAssertEqual(backend.read("a"), .value(Data("zwei".utf8)))
        XCTAssertEqual(backend.read("b"), .missing, "Schlüssel sind getrennt")
        backend.delete("a")
        XCTAssertEqual(backend.read("a"), .missing)
        backend.delete("a")
    }
}
#endif
