import Foundation
import Testing
@testable import readeck

@Suite("Bookmark texts API")
@MainActor
struct BookmarkTextsAPITests {
    private func makeAPI(_ json: String) -> (API, MockHTTPSession) {
        let session = MockHTTPSession(.json(json))
        return (API(tokenProvider: TestMockTokenProvider(), session: session), session)
    }

    @Test("Sends only the given fields, an empty one clears the text")
    func sendsOnlyGivenFields() async throws {
        let (api, session) = makeAPI(#"{"href":"x","id":"abc","note":"","updated":"2026-12-31T11:03:58Z"}"#)

        let saved = try await api.updateBookmarkTexts(id: "abc", changes: BookmarkTextsDto(note: ""))

        #expect(saved == BookmarkTextsDto(note: ""))
        let request = try #require(session.lastRequest)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.absoluteString == "https://mock.example.com/api/bookmarks/abc")
        let body = try JSONSerialization.jsonObject(with: #require(request.httpBody)) as? [String: String]
        #expect(body == ["note": ""])
    }

    @Test("Server 0.21.6 answers with 200 but without the dropped field")
    func olderServerDropsField() async throws {
        let (api, _) = makeAPI(#"{"href":"x","id":"abc"}"#)
        let saved = try await api.updateBookmarkTexts(id: "abc", changes: BookmarkTextsDto(description: "New"))
        #expect(saved.toDomain().isEmpty)
    }

    @Test("A bookmark is never read from the local HTTP cache")
    func bookmarkIgnoresCache() async throws {
        let (api, session) = makeAPI("{}")
        _ = try? await api.getBookmark(id: "abc")
        #expect(session.lastRequest?.cachePolicy == .reloadIgnoringLocalCacheData)
    }
}
