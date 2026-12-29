import Foundation

/// Offline-Transport für UI-Tests (Startargument `-offlineMock YES`): feste Treffer für Video- und Musiksuche, eine feste
/// Musik-Startseite und für `/player` eine lokal erzeugte, stumme Tonspur; alles andere HTTP 404. So laufen UI-Tests in CI
/// ohne Anfragen an die YouTube-API. Videobild und echte Stream-Adressen lassen sich so nicht prüfen.
public struct OfflineMockTransport: HTTPTransport {
    public static let videoIds = ["mockVideo01", "mockVideo02", "mockVideo03"]
    public static let titles = ["Mock Ergebnis Eins", "Mock Ergebnis Zwei", "Mock Ergebnis Drei"]
    public static let songTitles = ["Mock Titel Eins", "Mock Titel Zwei", "Mock Titel Drei"]
    static let songSeconds = 60

    public init() {}

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let body = request.body.map { String(decoding: $0, as: UTF8.self) } ?? ""
        let music = body.contains("WEB_REMIX")
        let path = request.url.path
        let json: String
        // Die globale Suche fragt Videos und Musik zugleich ab. Musiktreffer nur auf die Anfrage `musik`, sonst schöben sie
        // in den Video-Tests die Videotreffer aus dem sichtbaren Bereich.
        if path.hasSuffix("/search"), !music { json = Self.searchJSON }
        else if path.hasSuffix("/search"), body.contains(#""query":"musik""#) { json = Self.musicJSON }
        else if path.hasSuffix("/browse"), music { json = Self.musicJSON }
        else if path.hasSuffix("/player") { json = try Self.playerJSON() }
        else { return HTTPResponse(code: 404) }
        return HTTPResponse(code: 200, body: Data(json.utf8))
    }

    static var musicJSON: String {
        let items = zip(videoIds, songTitles).map { id, title in
            #"{"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"\#(id)"},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"\#(title)"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Mock Band"}]}}}],"fixedColumns":[{"musicResponsiveListItemFixedColumnRenderer":{"text":{"runs":[{"text":"1:00"}]}}}]}}"#
        }.joined(separator: ",")
        return #"{"contents":{"sectionListRenderer":{"contents":[{"musicShelfRenderer":{"title":{"runs":[{"text":"Mock Auswahl"}]},"contents":["# + items + #"]}}]}}}"#
    }

    static func playerJSON() throws -> String {
        let url = try silentWav().absoluteString
        return #"{"playabilityStatus":{"status":"OK"},"streamingData":{"expiresInSeconds":"3600","adaptiveFormats":[{"itag":140,"url":"\#(url)","mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","bitrate":128000,"approxDurationMs":"\#(songSeconds * 1000)"}]}}"#
    }

    /// Stumme PCM-WAV-Datei (8 kHz, mono, 16 Bit) im temporären Ordner; wird nur einmal geschrieben.
    static func silentWav() throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("offline-mock-silence.wav")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        let rate = 8_000, bytes = rate * 2 * songSeconds
        var data = Data()
        func text(_ t: String) { data.append(contentsOf: Array(t.utf8)) }
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { data.append(contentsOf: $0) } }
        text("RIFF"); u32(36 + bytes); text("WAVEfmt "); u32(16); u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        text("data"); u32(bytes); data.append(Data(count: bytes))
        try data.write(to: file, options: .atomic)
        return file
    }

    static var searchJSON: String {
        let items = zip(videoIds, titles).map { id, title in
            #"{"videoRenderer":{"videoId":"\#(id)","title":{"simpleText":"\#(title)"},"ownerText":{"simpleText":"Mock Kanal"},"lengthText":{"simpleText":"3:33"},"viewCountText":{"simpleText":"1.234 Aufrufe"},"publishedTimeText":{"simpleText":"vor 1 Tag"}}}"#
        }.joined(separator: ",")
        return #"{"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"sectionListRenderer":{"contents":[{"itemSectionRenderer":{"contents":["# + items + #"]}}]}}}}}"#
    }
}
