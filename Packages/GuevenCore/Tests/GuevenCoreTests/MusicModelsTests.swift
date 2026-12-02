import XCTest
@testable import GuevenCore

final class MusicModelsTests: XCTestCase {
    private let song = MusicSong(videoId: "abc", title: "One More Time", artists: "Daft Punk", album: "Discovery", thumbnailUrl: "https://t/x.jpg", durationSeconds: 320)
    private let col = MusicCollection(browseId: "MPRE1", kind: .album, title: "Discovery", subtitle: "Album · 2001", thumbnailUrl: "https://t/c.jpg", playlistId: "OLAK1")

    func testSongKeyAndSubtitle() {
        XCTAssertEqual(song.key, "song:abc")
        XCTAssertEqual(song.subtitle, "Daft Punk · Discovery")
    }

    func testSubtitleWithOnlyOnePartOrNone() {
        var s = song; s.album = nil
        XCTAssertEqual(s.subtitle, "Daft Punk")
        s.artists = nil; s.album = "Discovery"
        XCTAssertEqual(s.subtitle, "Discovery")
        s.album = nil
        XCTAssertNil(s.subtitle)
    }

    func testCollectionKey() { XCTAssertEqual(col.key, "col:MPRE1") }

    func testMusicItemForwardsToSong() {
        let i = MusicItem.song(song)
        XCTAssertEqual(i.key, "song:abc"); XCTAssertEqual(i.title, "One More Time")
        XCTAssertEqual(i.subtitle, "Daft Punk · Discovery"); XCTAssertEqual(i.thumbnailUrl, "https://t/x.jpg")
    }

    func testMusicItemForwardsToCollection() {
        let i = MusicItem.collection(col)
        XCTAssertEqual(i.key, "col:MPRE1"); XCTAssertEqual(i.title, "Discovery")
        XCTAssertEqual(i.subtitle, "Album · 2001"); XCTAssertEqual(i.thumbnailUrl, "https://t/c.jpg")
    }

    func testSongAndCollectionWithSameIdDoNotCollide() {
        let c = MusicCollection(browseId: "abc", kind: .playlist, title: "t", subtitle: nil, thumbnailUrl: nil)
        XCTAssertNotEqual(MusicItem.song(song).key, MusicItem.collection(c).key)
        XCTAssertEqual(Set([MusicItem.song(song), .collection(c), .song(song)]).count, 2)
    }

    func testCodableRoundTrip() throws {
        let enc = JSONEncoder(), dec = JSONDecoder()
        var s = song; s.playlistId = "PL1"; s.artistBrowseId = "UC1"; s.albumBrowseId = "MPRE1"
        XCTAssertEqual(try dec.decode(MusicSong.self, from: enc.encode(s)), s)
        XCTAssertEqual(try dec.decode(MusicCollection.self, from: enc.encode(col)), col)
        for k in [MusicCollection.Kind.album, .playlist, .artist] {
            XCTAssertEqual(try dec.decode(MusicCollection.Kind.self, from: enc.encode(k)), k)
        }
    }

    func testContainersKeepTheirValues() {
        let sec = MusicSection(title: "Neu", items: [.song(song), .collection(col)])
        let page = MusicPage(sections: [sec], continuation: "tok")
        XCTAssertEqual(page.sections.first?.items.count, 2); XCTAssertEqual(page.continuation, "tok")
        XCTAssertNil(MusicPage(sections: []).continuation)
        let q = MusicQueue(songs: [song], lyricsBrowseId: "MPLY", relatedBrowseId: "MPTR", selected: song)
        XCTAssertEqual(q.songs, [song]); XCTAssertEqual(q.lyricsBrowseId, "MPLY"); XCTAssertEqual(q.selected, song)
        XCTAssertNil(MusicQueue(songs: [], lyricsBrowseId: nil).relatedBrowseId)
        let d = MusicDetail(title: "T", subtitle: nil, thumbnailUrl: nil, tracks: [song], sections: [])
        XCTAssertEqual(d.tracks.count, 1)
        XCTAssertEqual(MusicLyrics(text: "la", source: "Quelle").source, "Quelle")
    }
}
