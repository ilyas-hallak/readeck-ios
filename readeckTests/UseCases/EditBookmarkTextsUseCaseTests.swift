import Foundation
import Testing
@testable import readeck

@Suite("EditBookmarkTextsUseCase")
struct EditBookmarkTextsUseCaseTests {
    private let server = StubSyncServer()
    private let original = BookmarkTexts(title: "Title", description: "Description", note: "Note")

    private func save(_ edited: BookmarkTexts, serverHas serverTexts: BookmarkTexts? = nil) async throws -> BookmarkTexts {
        var detail = BookmarkDetail.empty
        detail.texts = serverTexts ?? original
        server.onFetchBookmark = { [detail] _ in detail }
        let sut = EditBookmarkTextsUseCase(
            repository: server,
            offlineCacheRepository: OfflineCacheRepository(coreDataManager: .inMemory())
        )
        return try await sut.execute(bookmarkId: "bm1", original: original, edited: edited)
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

    @Test("A field missing in the answer was not saved, even with status 200")
    func detectsDroppedFields() async {
        server.onUpdateTexts = { $0.filter { $0.key == .title } }
        var edited = original
        edited.title = "Mine"
        edited.description = "Mine too"

        await #expect(throws: EditBookmarkTextsError.notSaved([.description])) {
            _ = try await save(edited)
        }
    }
}
