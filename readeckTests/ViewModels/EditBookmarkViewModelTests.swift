import Combine
import Foundation
import Testing
@testable import readeck

@Suite("EditBookmarkViewModel")
@MainActor
struct EditBookmarkViewModelTests {
    private let factory = TestUseCaseFactory()
    private let original = BookmarkTexts(title: "Title", description: "Description", note: "Note")

    private func makeLoadedSUT(version: String = "0.23.6", texts: BookmarkTexts? = nil) async -> EditBookmarkViewModel {
        var detail = BookmarkDetail.empty
        detail.texts = texts ?? original
        factory.mockGetBookmark.result = .success(detail)
        factory.mockGetServerInfo.result = .success(ServerInfo(version: version, isReachable: true, features: nil))
        let sut = EditBookmarkViewModel(bookmarkId: "bm1", factory: factory)
        await sut.load()
        return sut
    }

    @Test("Fields follow the server version", arguments: [
        ("0.20.2", false, false),
        ("0.21.6", false, false),
        ("0.22.3", true, false),
        ("0.23.6", true, true)
    ])
    func fieldsFollowVersion(version: String, canEditDescription: Bool, canEditNote: Bool) async {
        let sut = await makeLoadedSUT(version: version)

        #expect(sut.loadState == .loaded)
        #expect(sut.canEditDescription == canEditDescription)
        #expect(sut.canEditNote == canEditNote)
    }

    @Test("Without the server's texts there is nothing to edit")
    func loadFailure() async {
        let sut = await makeLoadedSUT()
        factory.mockGetBookmark.result = .failure(URLError(.timedOut))
        let failing = EditBookmarkViewModel(bookmarkId: "bm1", factory: factory)
        await failing.load()

        #expect(sut.loadState == .loaded)
        #expect(failing.loadState == .failed)
    }

    @Test("Empty and too long titles cannot be saved, counted in code points", arguments: [
        ("", false),
        ("  \n ", false),
        (String(repeating: "😀", count: 1024), true),
        (String(repeating: "😀", count: 1025), false),
        (String(repeating: "e\u{301}", count: 513), false),
        (" " + String(repeating: "a", count: 1024) + " ", true)
    ])
    func titleRules(title: String, canSave: Bool) async {
        let sut = await makeLoadedSUT()
        sut.draft.title = title
        #expect(sut.canSave == canSave)
    }

    @Test("A bookmark without a title can still get a note")
    func missingTitleDoesNotBlockNote() async {
        let sut = await makeLoadedSUT(texts: BookmarkTexts())
        #expect(!sut.canSave)
        sut.draft.note = "Note"
        #expect(sut.canSave)
    }

    @Test("Whitespace the server drops is no change")
    func whitespaceIsNoChange() async {
        let sut = await makeLoadedSUT()
        sut.draft.title = " Title "
        sut.draft.note = "Note\n"
        #expect(!sut.hasChanges)
    }

    @Test("Saving tells the open lists and readers")
    func savePostsChange() async throws {
        let sut = await makeLoadedSUT()
        sut.draft.title = "New"
        var changes: [BookmarkTextsChange] = []
        let subscription = NotificationCenter.default.publisher(for: .bookmarkTextsChanged)
            .compactMap { $0.object as? BookmarkTextsChange }
            .sink { changes.append($0) }
        defer { subscription.cancel() }

        #expect(await sut.save())

        let change = try #require(changes.first { $0.bookmarkId == "bm1" })
        #expect(change.texts.title == "New")
    }

    @Test("A failed save keeps the text and shows the error")
    func failedSaveKeepsDraft() async {
        let sut = await makeLoadedSUT()
        sut.draft.note = "Long thought"
        factory.mockEditBookmarkTexts.result = .failure(URLError(.notConnectedToInternet))

        #expect(await !sut.save())
        #expect(sut.draft.note == "Long thought")
        #expect(sut.errorMessage != nil)
        #expect(sut.canSave)
    }

    @Test("Keeping the own version saves it over the server's")
    func keepOwnVersion() async throws {
        let sut = await makeLoadedSUT()
        let conflict = try await runIntoConflict(sut)
        factory.mockEditBookmarkTexts.result = nil

        #expect(await sut.keepOwnVersion(of: conflict))

        let call = try #require(factory.mockEditBookmarkTexts.calls.last)
        #expect(call.original.title == "Theirs")
        #expect(call.edited.title == "Mine")
    }

    @Test("Using the server version keeps changes to other fields")
    func useServerVersion() async throws {
        let sut = await makeLoadedSUT()
        sut.draft.note = "My note"
        let conflict = try await runIntoConflict(sut)

        sut.useServerVersion(of: conflict)

        #expect(sut.draft.title == "Theirs")
        #expect(sut.draft.note == "My note")
        #expect(sut.canSave)
    }

    @Test("Open screens show the server's texts after a conflict and a partly failed save", .timeLimit(.minutes(1)))
    func announcesServerTexts() async {
        let server = BookmarkTexts(title: "Theirs", description: "Description", note: "Note")
        for error in [
            EditBookmarkTextsError.changedOnServer(server, fields: [.title]),
            .notSaved(server, fields: [.note])
        ] {
            var announced: [BookmarkTexts] = []
            let observer = NotificationCenter.default.publisher(for: .bookmarkTextsChanged)
                .compactMap { $0.object as? BookmarkTextsChange }
                .filter { $0.bookmarkId == "bm1" }
                .sink { announced.append($0.texts) }
            let sut = await makeLoadedSUT()
            sut.draft.title = "Mine"
            factory.mockEditBookmarkTexts.result = .failure(error)

            #expect(await !sut.save())
            #expect(announced == [server])
            observer.cancel()
        }
    }

    @Test("A stopped save keeps the text and shows no error")
    func cancelledSave() async {
        let sut = await makeLoadedSUT()
        sut.draft.title = "Mine"
        factory.mockEditBookmarkTexts.result = .failure(URLError(.cancelled))

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await sut.save()
        }

        #expect(await !task.value)
        #expect(sut.draft.title == "Mine")
        #expect(sut.errorMessage == nil)
        #expect(sut.canSave)
    }

    @Test("Saving again after an unanswered save passes on what was sent, also when typed back")
    func remembersUnansweredSave() async throws {
        let sut = await makeLoadedSUT()
        sut.draft.title = "Long"
        factory.mockEditBookmarkTexts.result = .failure(URLError(.timedOut))
        #expect(await !sut.save())

        sut.draft.title = original.title
        #expect(sut.canSave)
        factory.mockEditBookmarkTexts.result = nil
        #expect(await sut.save())
        #expect(factory.mockEditBookmarkTexts.calls.last?.attempts.map(\.title) == ["Long"])
    }

    @Test("A partly failed save counts the saved fields as saved")
    func partlySavedFieldIsNoConflict() async {
        let sut = await makeLoadedSUT()
        sut.draft.title = "Mine"
        sut.draft.note = "My note"
        let server = BookmarkTexts(title: "Mine", description: "Theirs", note: "Note")
        factory.mockEditBookmarkTexts.result = .failure(EditBookmarkTextsError.notSaved(server, fields: [.note]))
        #expect(await !sut.save())

        _ = await sut.save()

        let expected = BookmarkTexts(title: "Mine", description: "Description", note: "Note")
        #expect(factory.mockEditBookmarkTexts.calls.last?.original == expected)
    }

    @Test("Closing after an unanswered save tells the open screens what the server has", .timeLimit(.minutes(1)))
    func closingAfterUnansweredSave() async {
        var announced: [BookmarkTexts] = []
        let observer = NotificationCenter.default.publisher(for: .bookmarkTextsChanged)
            .compactMap { $0.object as? BookmarkTextsChange }
            .filter { $0.bookmarkId == "bm1" }
            .sink { announced.append($0.texts) }
        defer { observer.cancel() }
        let sut = await makeLoadedSUT()
        sut.draft.title = "Mine"
        let server = sut.draft
        factory.mockEditBookmarkTexts.current = .success(server)

        await sut.announceUnansweredSave()
        #expect(announced.isEmpty, "Nothing was sent yet")

        factory.mockEditBookmarkTexts.result = .failure(URLError(.cancelled))
        _ = await sut.save()
        await sut.announceUnansweredSave()
        #expect(announced == [server])
    }

    @Test("The conflict shows where the server's text was changed")
    func excerptAroundChange() {
        let start = String(repeating: "a", count: 500)
        let conflict = EditBookmarkViewModel.Conflict(
            original: BookmarkTexts(title: "Old", note: start + "old end"),
            server: BookmarkTexts(title: "New", note: start + "new end"),
            fields: [.note]
        )

        #expect(conflict.serverExcerpt(of: .note).hasSuffix("new end"))
        #expect(conflict.serverExcerpt(of: .note).hasPrefix("…a"))
        #expect(conflict.serverExcerpt(of: .title) == "New")
    }

    private func runIntoConflict(_ sut: EditBookmarkViewModel) async throws -> EditBookmarkViewModel.Conflict {
        sut.draft.title = "Mine"
        var serverTexts = original
        serverTexts.title = "Theirs"
        factory.mockEditBookmarkTexts.result = .failure(
            EditBookmarkTextsError.changedOnServer(serverTexts, fields: [.title])
        )
        #expect(await !sut.save())
        return try #require(sut.conflict)
    }
}

@Suite("Edited texts in open screens")
@MainActor
struct BookmarkTextsChangeTests {
    private let factory = TestUseCaseFactory()
    private let page = BookmarksPage(bookmarks: [.mock], currentPage: 1, totalCount: 1, totalPages: 1, links: nil)

    private let change = BookmarkTextsChange(
        bookmarkId: Bookmark.mock.id,
        texts: BookmarkTexts(title: "Edited", description: "Edited description", note: "Edited note")
    )

    private func postChange() {
        NotificationCenter.default.post(name: .bookmarkTextsChanged, object: change)
    }

    @Test("List shows the new title without a reload", .timeLimit(.minutes(1)))
    func listFollows() async {
        factory.mockGetBookmarks.result = .success(page)
        let sut = BookmarksViewModel(factory)
        await sut.loadBookmarks()

        postChange()

        while sut.bookmarks?.bookmarks.first?.title != "Edited" { await Task.yield() }
        #expect(sut.bookmarks?.bookmarks.first?.description == "Edited description")
    }

    @Test("Search results show the new title", .timeLimit(.minutes(1)))
    func searchFollows() async {
        factory.mockSearchBookmarks.result = .success(page)
        let sut = SearchBookmarksViewModel(factory)
        sut.searchQuery = "query"
        await sut.search()

        postChange()

        while sut.bookmarks?.bookmarks.first?.title != "Edited" { await Task.yield() }
        #expect(sut.bookmarks?.bookmarks.count == 1)
    }

    @Test("Reader shows all three texts", .timeLimit(.minutes(1)))
    func readerFollows() async {
        factory.mockGetBookmark.result = .success(Bookmark.mock.toBookmarkDetail())
        let sut = BookmarkDetailViewModel(factory)
        await sut.loadReader(id: Bookmark.mock.id)

        postChange()

        while sut.bookmarkDetail.title != "Edited" { await Task.yield() }
        #expect(sut.readerDescription == "Edited description")
        #expect(sut.bookmarkDetail.note == "Edited note")
    }
}
