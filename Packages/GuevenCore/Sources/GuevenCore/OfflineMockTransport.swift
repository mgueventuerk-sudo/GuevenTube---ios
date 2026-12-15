import Foundation

/// Offline-Transport für UI-Tests (Startargument `-offlineMock YES`): beantwortet `/youtubei/v1/search` mit festen Treffern,
/// alles andere mit HTTP 404. So laufen UI-Tests in CI ohne Anfragen an YouTube. Wiedergabe lässt sich so nicht prüfen.
public struct OfflineMockTransport: HTTPTransport {
    public static let videoIds = ["mockVideo01", "mockVideo02", "mockVideo03"]
    public static let titles = ["Mock Ergebnis Eins", "Mock Ergebnis Zwei", "Mock Ergebnis Drei"]

    public init() {}

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        guard request.url.path.hasSuffix("/search") else { return HTTPResponse(code: 404) }
        return HTTPResponse(code: 200, body: Data(Self.searchJSON.utf8))
    }

    static var searchJSON: String {
        let items = zip(videoIds, titles).map { id, title in
            #"{"videoRenderer":{"videoId":"\#(id)","title":{"simpleText":"\#(title)"},"ownerText":{"simpleText":"Mock Kanal"},"lengthText":{"simpleText":"3:33"},"viewCountText":{"simpleText":"1.234 Aufrufe"},"publishedTimeText":{"simpleText":"vor 1 Tag"}}}"#
        }.joined(separator: ",")
        return #"{"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"sectionListRenderer":{"contents":[{"itemSectionRenderer":{"contents":["# + items + #"]}}]}}}}}"#
    }
}
