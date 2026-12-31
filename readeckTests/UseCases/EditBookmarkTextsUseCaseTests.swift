import Foundation
import Testing
@testable import readeck

@Suite("EditBookmarkTextsUseCase")
struct EditBookmarkTextsUseCaseTests {
    private let server = StubSyncServer()
    private let original = BookmarkTexts(title: "Title", description: "Description", note: "Note")

    private func save(
        _ edited: BookmarkTexts,
        original: BookmarkTexts? = nil,
        serverHas serverTexts: BookmarkTexts? = nil,
        attempts: [BookmarkTexts] = []
    ) async throws -> BookmarkTexts {
        var detail = BookmarkDetail.empty
        detail.texts = serverTexts ?? self.original
        server.onFetchBookmark = { [detail] _ in detail }
        let sut = EditBookmarkTextsUseCase(
            repository: server,
            offlineCacheRepository: OfflineCacheRepository(coreDataManager: .inMemory())
        )
        return try await sut.execute(
            bookmarkId: "bm1", original: original ?? self.original, edited: edited, attempts: attempts
        )
    }

    @Test("Sends only the changed field")
    func sendsOnlyChanges() async throws {
        var edited = original
        edited.note = ""

        #expect(try await save(edited) == edited)
        #expect(server.textChanges == [[.note: ""]])
    }

    @Test("A field changed elsewhere is not overwritten")
    func reportsConflict() async {
        var edited = original
        edited.title = "Mine"
        edited.note = "My note"
        var serverTexts = original
        serverTexts.title = "Theirs"

        await #expect(throws: EditBookmarkTextsError.changedOnServer(serverTexts, fields: [.title])) {
            _ = try await save(edited, serverHas: serverTexts)
        }
        #expect(server.textChanges.isEmpty)
    }

    @Test("The user's own text from an unanswered save is no conflict", arguments: ["Longer", "Title"])
    func ownAttemptIsNoConflict(title: String) async throws {
        var sent = original
        sent.title = "Long"
        var edited = original
        edited.title = title

        #expect(try await save(edited, serverHas: sent, attempts: [sent]) == edited)
        #expect(server.textChanges == [[.title: title]])
    }

    @Test("Somebody else's text is still a conflict after an unanswered save")
    func foreignTextAfterAttempt() async {
        var sent = original
        sent.title = "Long"
        var edited = original
        edited.title = "Longer"
        var theirs = original
        theirs.title = "Theirs"

        await #expect(throws: EditBookmarkTextsError.changedOnServer(theirs, fields: [.title])) {
            _ = try await save(edited, serverHas: theirs, attempts: [sent])
        }
    }

    @Test("Changes elsewhere in other fields are kept and do not ask")
    func keepsUnrelatedServerChanges() async throws {
        var edited = original
        edited.title = "Mine"
        var serverTexts = original
        serverTexts.description = "Theirs"

        let result = try await save(edited, serverHas: serverTexts)

        #expect(result == BookmarkTexts(title: "Mine", description: "Theirs", note: "Note"))
        #expect(server.textChanges == [[.title: "Mine"]])
    }

    @Test("The same change made elsewhere is nothing to save")
    func sameChangeElsewhere() async throws {
        var edited = original
        edited.title = "Same"

        #expect(try await save(edited, serverHas: edited) == edited)
        #expect(server.textChanges.isEmpty)
    }

    @Test("The server's spelling wins, it folds line breaks in descriptions")
    func adoptsServerSpelling() async throws {
        server.onUpdateTexts = { _ in [.description: "one two"] }
        var edited = original
        edited.description = "one\ntwo"

        #expect(try await save(edited).description == "one two")
    }

    @Test("Line breaks the server turned into spaces are no change made elsewhere")
    func foldedLineBreaksAreNoConflict() async throws {
        var edited = original
        edited.description = "one\ntwo"
        var serverTexts = original
        serverTexts.description = "one two"

        // An earlier try was stored although its answer got lost.
        #expect(try await save(edited, serverHas: serverTexts) == serverTexts)
        #expect(server.textChanges.isEmpty)
    }

    @Test("A changed line break alone is still sent")
    func sendsChangedLineBreak() async throws {
        var edited = original
        edited.description = "one\ntwo"
        let before = BookmarkTexts(title: "Title", description: "one two", note: "Note")

        _ = try await save(edited, original: before, serverHas: before)
        #expect(server.textChanges == [[.description: "one\ntwo"]])
    }

    @Test("A field missing in the answer was not saved, even with status 200")
    func detectsDroppedFields() async {
        server.onUpdateTexts = { $0.filter { $0.key == .title } }
        var edited = original
        edited.title = "Mine"
        edited.description = "Mine too"
        var serverTexts = original
        serverTexts.title = "Mine"

        await #expect(throws: EditBookmarkTextsError.notSaved(serverTexts, fields: [.description])) {
            _ = try await save(edited)
        }
    }
}
