import Testing
import Foundation
@testable import readeck

@Suite("UpdateAnnotationUseCase Tests")
@MainActor
struct UpdateAnnotationUseCaseTests {
    private let seen = Annotation.stub(color: "yellow", note: "old")

    /// Runs the real repository and API against a server that has `current` and answers with `updated`.
    private func update(
        _ change: AnnotationChange,
        current: (color: String, note: String?),
        updated: (color: String, note: String?) = ("", nil)
    ) async throws -> (annotation: Annotation, body: [String: String], request: URLRequest) {
        let session = MockHTTPSession([
            .json("[\(Self.json(current))]"),
            .json(#"{"annotations":[\#(Self.json(updated))],"updated":"2026-12-31T09:00:00Z"}"#)
        ])
        let api = API(tokenProvider: TestMockTokenProvider(), session: session)
        let sut = UpdateAnnotationUseCase(repository: AnnotationsRepository(api: api))

        let annotation = try await sut.execute(bookmarkId: "42", annotation: seen, change: change)
        // A cached list would hide what changed on the web.
        #expect(session.requests.first?.cachePolicy == .reloadIgnoringLocalCacheData)
        let request = try #require(session.lastRequest)
        let body = try JSONSerialization.jsonObject(with: #require(request.httpBody)) as? [String: String]
        return (annotation, body ?? [:], request)
    }

    private static func json(_ state: (color: String, note: String?)) -> String {
        let note = state.note.map { #","note":"\#($0)""# } ?? ""
        return #"{"id":"a","text":"text","created":"","start_offset":0,"end_offset":4,"start_selector":"p","end_selector":"p","color":"\#(state.color)"\#(note)}"#
    }

    @Test("A color change never sends the note")
    func colorOnly() async throws {
        let result = try await update(.color("blue"), current: ("yellow", "old"), updated: ("blue", "old"))

        #expect(result.request.httpMethod == "PATCH")
        #expect(result.request.url?.path == "/api/bookmarks/42/annotations/a")
        #expect(result.body == ["color": "blue"])
        #expect(result.annotation.color == "blue")
        #expect(result.annotation.note == "old")
    }

    @Test("A note change sends back whatever color the server has", arguments: ["none", "bogus", "red"])
    func noteKeepsServerColor(color: String) async throws {
        let result = try await update(.note("new"), current: (color, "old"), updated: (color, "new"))

        #expect(result.body == ["color": color, "note": "new"])
        #expect(result.annotation.color == color)
    }

    @Test("Deleting a note sends it empty")
    func deletesNote() async throws {
        let result = try await update(.note(""), current: ("yellow", "old"), updated: ("yellow", ""))

        #expect(result.body == ["color": "yellow", "note": ""])
        #expect(result.annotation.note.isEmpty)
    }

    @Test("A color change ignores a note changed elsewhere, and the other way round")
    func otherFieldIsNoConflict() async throws {
        let color = try await update(.color("blue"), current: ("yellow", "web"), updated: ("blue", "web"))
        #expect(color.annotation.note == "web")

        let note = try await update(.note("new"), current: ("green", "old"), updated: ("green", "new"))
        #expect(note.annotation.color == "green")
    }

    @Test("The same field changed elsewhere is a conflict", arguments: [AnnotationChange.color("blue"), .note("new")])
    func conflict(change: AnnotationChange) async {
        var server = seen
        server.color = "green"
        server.note = "web"

        await #expect(throws: AnnotationUpdateError.changedOnServer(server)) {
            _ = try await update(change, current: ("green", "web"))
        }
    }

    @Test("A note the server dropped without an error is reported")
    func droppedNote() async {
        await #expect(throws: AnnotationUpdateError.noteNotSaved) {
            _ = try await update(.note("new"), current: ("yellow", "old"), updated: ("yellow", nil))
        }
    }

    @Test("A highlight removed elsewhere is reported")
    func removedHighlight() async {
        let api = API(tokenProvider: TestMockTokenProvider(), session: MockHTTPSession(.json("[]")))
        let sut = UpdateAnnotationUseCase(repository: AnnotationsRepository(api: api))

        await #expect(throws: AnnotationUpdateError.removedOnServer) {
            _ = try await sut.execute(bookmarkId: "42", annotation: seen, change: .color("blue"))
        }
    }
}
