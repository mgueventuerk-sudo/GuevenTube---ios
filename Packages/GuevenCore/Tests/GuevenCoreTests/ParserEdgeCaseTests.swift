import XCTest
@testable import GuevenCore

/// Randfälle der Antwort-Parser mit kleinen, eingebetteten JSON-Dokumenten (die großen Fixtures decken den Normalfall ab).
final class ParserEdgeCaseTests: XCTestCase {
    private func json(_ s: String) throws -> JSON { try JSONParser.parse(s) }
    private func searchRoot(_ items: String) throws -> JSON {
        try json(#"{"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"sectionListRenderer":{"contents":[{"itemSectionRenderer":{"contents":[\#(items)]}}]}}}}}"#)
    }

    // MARK: Konto

    func testAccountPrefersSelectedItem() throws {
        let root = try json(#"{"a":[{"accountItem":{"accountName":{"simpleText":"Erste"}}},{"accountItem":{"isSelected":true,"accountName":{"simpleText":"Gewählt"},"accountByline":{"simpleText":"@gewaehlt"},"accountPhoto":{"thumbnails":[{"url":"https://t/a.jpg","width":88,"height":88}]},"serviceEndpoint":{"browseEndpoint":{"browseId":"UC1"}}}}]}"#)
        let a = try XCTUnwrap(InnerTubeParser.parseAccount(root))
        XCTAssertEqual(a.displayName, "Gewählt"); XCTAssertEqual(a.byline, "@gewaehlt"); XCTAssertEqual(a.channelId, "UC1")
        XCTAssertNotNil(a.avatarUrl)
    }

    func testAccountFallsBackToFirstAndHandle() throws {
        let root = try json(#"{"x":{"accountItemRenderer":{"accountName":{"simpleText":"Nur einer"},"channelHandle":{"simpleText":"@nur"}}}}"#)
        let a = try XCTUnwrap(InnerTubeParser.parseAccount(root))
        XCTAssertEqual(a.displayName, "Nur einer"); XCTAssertEqual(a.byline, "@nur"); XCTAssertNil(a.channelId)
    }

    func testAccountMissingOrNamelessIsNil() throws {
        XCTAssertNil(InnerTubeParser.parseAccount(try json("{}")))
        XCTAssertNil(InnerTubeParser.parseAccount(try json(#"{"accountItem":{"isSelected":true}}"#)))
    }

    // MARK: Fortsetzungs-Token

    func testContinuationFromAppendAndReloadActions() throws {
        let tok = #"{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"TOK"}}}}"#
        XCTAssertEqual(InnerTubeParser.findPageContinuation(try json(#"{"onResponseReceivedActions":[{"appendContinuationItemsAction":{"continuationItems":[{"x":1},\#(tok)]}}]}"#)), "TOK")
        XCTAssertEqual(InnerTubeParser.findPageContinuation(try json(#"{"onResponseReceivedCommands":[{"reloadContinuationItemsCommand":{"continuationItems":[\#(tok)]}}]}"#)), "TOK")
    }

    func testContinuationFromNextContinuationDataAndGridContents() throws {
        XCTAssertEqual(InnerTubeParser.findPageContinuation(try json(#"{"sectionListContinuation":{"continuations":[{"nextContinuationData":{"continuation":"NEXT"}}]}}"#)), "NEXT")
        XCTAssertEqual(InnerTubeParser.findPageContinuation(try json(#"{"richGridRenderer":{"contents":[{"a":1},{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"GRID"}}}}]}}"#)), "GRID")
    }

    func testContinuationAbsentOrMalformedIsNil() throws {
        XCTAssertNil(InnerTubeParser.findPageContinuation(try json("{}")))
        XCTAssertNil(InnerTubeParser.findPageContinuation(try json(#"{"onResponseReceivedActions":[{"somethingElse":{}},{"appendContinuationItemsAction":{"continuationItems":[{"x":1}]}}]}"#)))
    }

    // MARK: Kapitel

    func testChaptersFromMacroMarkersSortedDedupedAndOverflowSafe() throws {
        func marker(_ s: String, _ t: String) -> String { #"{"macroMarkersListItemRenderer":{"title":{"simpleText":"\#(t)"},"onTap":{"watchEndpoint":{"startTimeSeconds":\#(s)}}}}"# }
        let root = try json("{\"m\":[\(marker("90", "B")),\(marker("0", "A")),\(marker("90", "Doppelt")),\(marker("99999999999999", "Absurd")),\(marker("-5", "Negativ"))]}")
        let c = InnerTubeParser.parseChapters(root)
        XCTAssertEqual(c.map(\.title), ["A", "B"], "sortiert, erste Dublette gewinnt, absurde Werte entfallen")
        XCTAssertEqual(c.map(\.startMs), [0, 90_000])
    }

    func testChapterRendererWinsOverMacroMarkers() throws {
        let root = try json(#"{"a":{"chapterRenderer":{"timeRangeStartMillis":5000,"title":{"simpleText":"Kapitel"}}},"b":{"macroMarkersListItemRenderer":{"title":{"simpleText":"Marker"},"onTap":{"watchEndpoint":{"startTimeSeconds":1}}}}}"#)
        XCTAssertEqual(InnerTubeParser.parseChapters(root).map(\.title), ["Kapitel"])
    }

    func testChaptersFromDescriptionTimestamps() {
        let text = "Mein Video\n\n0:00 Intro\n(1:35) - Hauptteil (kurz)\n▶ 1:02:03 | Ende\nUm 12:00 gehts live"
        let c = InnerTubeParser.parseChapters(description: text)
        XCTAssertEqual(c.map(\.title), ["Intro", "Hauptteil (kurz)", "Ende"])
        XCTAssertEqual(c.map(\.startMs), [0, 95_000, 3_723_000])
    }

    func testDescriptionTimestampsThatAreNoChapters() {
        XCTAssertEqual(InnerTubeParser.parseChapters(description: "0:00 A\n1:00 B"), [], "zu wenige")
        XCTAssertEqual(InnerTubeParser.parseChapters(description: "0:10 A\n1:00 B\n2:00 C"), [], "beginnt nicht bei 0")
        XCTAssertEqual(InnerTubeParser.parseChapters(description: "0:00 A\n2:00 B\n1:00 C"), [], "nicht aufsteigend")
        XCTAssertEqual(InnerTubeParser.parseChapters(description: ""), [])
    }

    // MARK: Suche

    func testLegacySearchWalksTreeAndDedupes() throws {
        let root = try json(#"{"x":[{"videoRenderer":{"videoId":"v1","title":{"simpleText":"Eins"}}},{"channelRenderer":{"channelId":"UC1","title":{"simpleText":"Kanal"}}},{"deep":{"videoRenderer":{"videoId":"v1","title":{"simpleText":"Eins"}}}},{"videoRenderer":{"videoId":"v2","title":{"simpleText":"Zwei"}}}]}"#)
        let page = InnerTubeParser.parseSearch(root)
        XCTAssertEqual(page.channels.map(\.channelId), ["UC1"])
        XCTAssertEqual(page.videos.map(\.videoId), ["v1", "v2"], "Dublette entfällt")
        guard case .channel = page.results.first else { return XCTFail("Kanäle stehen im Legacy-Pfad vor den Videos") }
    }

    func testLegacySearchFindsTileChannelAndSkipsMalformed() throws {
        let root = try json(#"{"a":{"tileRenderer":{"contentType":"TILE_CONTENT_TYPE_CHANNEL","contentId":"UC9","metadata":{"tileMetadataRenderer":{"title":{"simpleText":"Tile-Kanal"},"lines":[{"lineRenderer":{"items":[{"lineItemRenderer":{"text":{"simpleText":"1 Mio. Abos"}}}]}}]}}}},"b":{"videoRenderer":{"title":{"simpleText":"ohne Id"}}}}"#)
        let page = InnerTubeParser.parseSearch(root)
        let c = try XCTUnwrap(page.channels.first)
        XCTAssertEqual(c.channelId, "UC9"); XCTAssertEqual(c.name, "Tile-Kanal"); XCTAssertEqual(c.subscriberText, "1 Mio. Abos")
        XCTAssertTrue(page.videos.isEmpty)
    }

    func testSearchParsesPlaylistAndMixRenderers() throws {
        let page = InnerTubeParser.parseSearch(try searchRoot(#"{"playlistRenderer":{"playlistId":"PL1","title":{"simpleText":"Liste"},"shortBylineText":{"runs":[{"text":"Besitzer"}]},"thumbnails":[{"thumbnails":[{"url":"https://t/a.jpg","width":100,"height":100}]}],"videoCountText":{"simpleText":"12 Videos"}}},{"radioRenderer":{"playlistId":"RDabc","title":{"simpleText":"Mix"}}},{"playlistRenderer":{"title":{"simpleText":"ohne Id"}}}"#))
        XCTAssertEqual(page.playlists.map(\.playlistId), ["PL1", "RDabc"])
        let list = page.playlists[0], mix = page.playlists[1]
        XCTAssertFalse(list.isMix); XCTAssertEqual(list.ownerName, "Besitzer"); XCTAssertEqual(list.videoCountText, "12 Videos"); XCTAssertNotNil(list.thumbnailUrl)
        XCTAssertTrue(mix.isMix)
    }

    func testSearchParsesReelShelfAndDropsEmptyOnes() throws {
        let page = InnerTubeParser.parseSearch(try searchRoot(#"{"reelShelfRenderer":{"title":{"simpleText":"Kurzvideos"},"items":[{"reelItemRenderer":{"videoId":"s1","headline":{"simpleText":"Short eins"},"thumbnail":{"thumbnails":[{"url":"https://t/s.jpg","width":10,"height":10}]}}},{"reelItemRenderer":{"headline":{"simpleText":"ohne Id"}}}]}},{"reelShelfRenderer":{"items":[{"somethingElse":{}}]}}"#))
        XCTAssertEqual(page.results.count, 1, "leere Reihe entfällt")
        guard case .row(let title, let items, let isShorts) = page.results[0] else { return XCTFail("Reihe erwartet") }
        XCTAssertEqual(title, "Kurzvideos"); XCTAssertTrue(isShorts)
        XCTAssertEqual(items.map(\.videoId), ["s1"]); XCTAssertTrue(items[0].isShort)
    }

    func testSearchContinuationAndCorrection() throws {
        let page = InnerTubeParser.parseSearch(try json(#"{"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"sectionListRenderer":{"contents":[{"itemSectionRenderer":{"contents":[{"showingResultsForRenderer":{"correctedQuery":{"simpleText":"daft punk"},"originalQuery":{"simpleText":"daft pnk"}}}]}},{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"MORE"}}}}]}}}}}"#))
        XCTAssertEqual(page.continuation, "MORE")
        XCTAssertEqual(page.correction?.correctedQuery, "daft punk"); XCTAssertEqual(page.correction?.autoCorrected, true)
        XCTAssertTrue(page.results.isEmpty)
    }

    func testHostileThumbnailWidthDoesNotTrap() throws {
        // Früher: `abs(width - preferredWidth)` lief bei Int.min über (Absturz).
        let thumbs = try XCTUnwrap(JSONParser.parse(#"[{"url":"https://t/a.jpg","width":-9223372036854775808},{"url":"https://t/b.jpg","width":640}]"#).arrayValue)
        XCTAssertEqual(thumbs.bestThumbnailUrl(), "https://t/b.jpg")
    }
}
