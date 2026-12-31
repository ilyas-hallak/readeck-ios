import Testing
import Foundation
@testable import readeck

@Suite("UpdateBookmarkUseCase queues the changes the offline sync covers")
struct UpdateBookmarkUseCaseTests {

    private final class StubBookmarksRepository: PBookmarksRepository, @unchecked Sendable {
        private(set) var updateBookmarkCalls: [(id: String, request: BookmarkUpdateRequest)] = []

        // swiftlint:disable:next discouraged_optional_collection
        func fetchBookmarks(state: BookmarkState?, limit: Int?, offset: Int?, search: String?, type: [BookmarkType]?, tag: String?, sort: String?) async throws -> BookmarksPage {
            fatalError("unused")
        }
        func fetchBookmark(id: String) async throws -> BookmarkDetail { fatalError("unused") }
        func fetchBookmarkArticle(id: String) async throws -> String { fatalError("unused") }
        func createBookmark(createRequest: CreateBookmarkRequest) async throws -> String { fatalError("unused") }
        func updateBookmark(id: String, updateRequest: BookmarkUpdateRequest) async throws {
            updateBookmarkCalls.append((id, updateRequest))
        }
        func updateBookmarkTexts(id: String, changes: [BookmarkTexts.Field: String]) async throws -> [BookmarkTexts.Field: String] { fatalError("unused") }
        func deleteBookmark(id: String) async throws { fatalError("unused") }
        func searchBookmarks(search: String) async throws -> BookmarksPage { fatalError("unused") }
        func createShareLink(id: String) async throws -> URL { fatalError("unused") }
        func shareByEmail(id: String, email: String, format: EmailShareFormat) async throws {}
    }

    private func makeSUT() -> (UpdateBookmarkUseCase, StubBookmarksRepository, StubPendingBookmarkChangesRepository) {
        let repository = StubBookmarksRepository()
        let pendingChangesRepository = StubPendingBookmarkChangesRepository()
        return (
            UpdateBookmarkUseCase(repository: repository, pendingChangesRepository: pendingChangesRepository),
            repository,
            pendingChangesRepository
        )
    }

    @Test("Archive is queued, not sent directly")
    func toggleArchiveEnqueues() async throws {
        let (sut, repository, pendingChanges) = makeSUT()
        try await sut.toggleArchive(bookmarkId: "bm1", isArchived: true)

        #expect(pendingChanges.enqueuedChanges.map(\.change) == [.archive(true)])
        #expect(repository.updateBookmarkCalls.isEmpty)
    }

    @Test("Favorite is queued, not sent directly")
    func toggleFavoriteEnqueues() async throws {
        let (sut, repository, pendingChanges) = makeSUT()
        try await sut.toggleFavorite(bookmarkId: "bm1", isMarked: true)

        #expect(pendingChanges.enqueuedChanges.map(\.change) == [.favorite(true)])
        #expect(repository.updateBookmarkCalls.isEmpty)
    }

    @Test("Read progress is queued, not sent directly")
    func updateReadProgressEnqueues() async throws {
        let (sut, repository, pendingChanges) = makeSUT()
        try await sut.updateReadProgress(bookmarkId: "bm1", progress: 42, anchor: "a")

        #expect(pendingChanges.enqueuedChanges.map(\.change) == [.progress(42, anchor: "a")])
        #expect(repository.updateBookmarkCalls.isEmpty)
    }

    @Test("Resetting progress is queued as its own change")
    func resetReadProgressEnqueues() async throws {
        let (sut, repository, pendingChanges) = makeSUT()
        try await sut.resetReadProgress(bookmarkId: "bm1")

        #expect(pendingChanges.enqueuedChanges.map(\.change) == [.resetProgress])
        #expect(repository.updateBookmarkCalls.isEmpty)
    }

    @Test("Delete, title and the full label list stay direct, since they are disabled offline")
    func deleteTitleAndLabelsStayDirect() async throws {
        let (sut, repository, pendingChanges) = makeSUT()

        try await sut.markAsDeleted(bookmarkId: "bm1")
        try await sut.updateTitle(bookmarkId: "bm1", title: "New title")
        try await sut.updateLabels(bookmarkId: "bm1", labels: ["a"])

        #expect(repository.updateBookmarkCalls.count == 3)
        #expect(pendingChanges.enqueuedChanges.isEmpty)
    }
}

@Suite("Label use cases queue their change")
struct LabelUseCaseQueueTests {
    @Test("Adding labels is queued")
    func addLabelsEnqueues() async throws {
        let pendingChanges = StubPendingBookmarkChangesRepository()
        let sut = AddLabelsToBookmarkUseCase(pendingChangesRepository: pendingChanges)

        try await sut.execute(bookmarkId: "bm1", labels: ["tech", "news"])

        #expect(pendingChanges.enqueuedChanges.count == 1)
        guard case .addLabels(let labels) = pendingChanges.enqueuedChanges.first?.change else {
            Issue.record("Expected an .addLabels change")
            return
        }
        // The use case dedupes through a Set, so the order isn't guaranteed.
        #expect(Set(labels) == Set(["tech", "news"]))
    }

    @Test("Adding only blank labels still throws")
    func addLabelsRejectsBlank() async throws {
        let pendingChanges = StubPendingBookmarkChangesRepository()
        let sut = AddLabelsToBookmarkUseCase(pendingChangesRepository: pendingChanges)

        await #expect(throws: BookmarkUpdateError.self) {
            try await sut.execute(bookmarkId: "bm1", labels: ["  "])
        }
    }

    @Test("Removing labels is queued")
    func removeLabelsEnqueues() async throws {
        let pendingChanges = StubPendingBookmarkChangesRepository()
        let sut = RemoveLabelsFromBookmarkUseCase(pendingChangesRepository: pendingChanges)

        try await sut.execute(bookmarkId: "bm1", labels: ["tech"])

        #expect(pendingChanges.enqueuedChanges.map(\.change) == [.removeLabels(["tech"])])
    }
}
