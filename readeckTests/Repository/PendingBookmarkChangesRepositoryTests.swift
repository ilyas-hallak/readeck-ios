import Testing
import Foundation
import CoreData
@preconcurrency import Combine
@testable import readeck

@Suite("PendingBookmarkChangesRepository")
struct PendingBookmarkChangesRepositoryTests {

    // MARK: - Fakes

    private final class StubBookmarksRepository: PBookmarksRepository, @unchecked Sendable {
        var fetchBookmarkHandler: ((String) async throws -> BookmarkDetail)?
        var updateBookmarkHandler: ((String, BookmarkUpdateRequest) async throws -> Void)?
        private(set) var updateBookmarkCalls: [(id: String, request: BookmarkUpdateRequest)] = []

        // swiftlint:disable:next discouraged_optional_collection
        func fetchBookmarks(state: BookmarkState?, limit: Int?, offset: Int?, search: String?, type: [BookmarkType]?, tag: String?, sort: String?) async throws -> BookmarksPage {
            fatalError("unused")
        }

        func fetchBookmark(id: String) async throws -> BookmarkDetail {
            guard let fetchBookmarkHandler else { fatalError("fetchBookmark not stubbed") }
            return try await fetchBookmarkHandler(id)
        }

        func fetchBookmarkArticle(id: String) async throws -> String { fatalError("unused") }
        func createBookmark(createRequest: CreateBookmarkRequest) async throws -> String { fatalError("unused") }

        func updateBookmark(id: String, updateRequest: BookmarkUpdateRequest) async throws {
            updateBookmarkCalls.append((id, updateRequest))
            try await updateBookmarkHandler?(id, updateRequest)
        }

        func deleteBookmark(id: String) async throws { fatalError("unused") }
        func searchBookmarks(search: String) async throws -> BookmarksPage { fatalError("unused") }
        func createShareLink(id: String) async throws -> URL { fatalError("unused") }
        func shareByEmail(id: String, email: String, format: EmailShareFormat) async throws {}
    }

    private func makeSUT(
        bookmarksRepository: StubBookmarksRepository = StubBookmarksRepository(),
        networkMonitor: MockNetworkMonitorRepository = MockNetworkMonitorRepository()
    ) -> PendingBookmarkChangesRepository {
        PendingBookmarkChangesRepository(
            coreDataManager: .inMemory(),
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: networkMonitor
        )
    }

    // MARK: - Enqueue

    @Test("Two changes to the same bookmark merge into a single entry")
    func enqueueMergesIntoOneEntry() async throws {
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true) // keep the auto-sync from clearing the queue mid-test
        let sut = makeSUT(networkMonitor: networkMonitor)

        try await sut.enqueue(.archive(true), bookmarkId: "bm1")
        try await sut.enqueue(.favorite(true), bookmarkId: "bm1")

        let changes = await sut.pendingChanges()
        #expect(changes.count == 1)
        #expect(changes["bm1"]?.isArchived == true)
        #expect(changes["bm1"]?.isMarked == true)
        #expect(await sut.pendingCount() == 1)
    }

    @Test("Enqueue updates the cached bookmark entity right away")
    func enqueueUpdatesCachedEntity() async throws {
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true) // keep the auto-sync from touching the entity mid-test
        let coreDataManager = CoreDataManager.inMemory()
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: StubBookmarksRepository(),
            networkMonitorRepository: networkMonitor
        )
        let context = coreDataManager.context
        try await context.perform {
            TestCachedBookmark.insert(id: "bm1", isArchived: false, into: context)
            try context.save()
        }

        try await sut.enqueue(.archive(true), bookmarkId: "bm1")

        let isArchived: Bool = try await context.perform {
            let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "id == %@", "bm1")
            return try #require(context.fetch(fetchRequest).first).isArchived
        }
        #expect(isArchived)
    }

    @Test("Offline, enqueue never reaches the server")
    func enqueueOfflineDoesNotCallServer() async throws {
        let bookmarksRepository = StubBookmarksRepository()
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true)
        let sut = makeSUT(bookmarksRepository: bookmarksRepository, networkMonitor: networkMonitor)

        try await sut.enqueue(.archive(true), bookmarkId: "bm1")
        await sut.sync()

        #expect(bookmarksRepository.updateBookmarkCalls.isEmpty)
        #expect(await sut.pendingCount() == 1)
    }

    // MARK: - Sync outcomes

    private func seed(_ change: PendingBookmarkChange, in context: NSManagedObjectContext) throws {
        try context.performAndWait {
            let entity = PendingBookmarkChangeEntity(context: context)
            entity.bookmarkId = change.bookmarkId
            entity.payload = try JSONEncoder().encode(change)
            entity.updatedAt = Date()
            try context.save()
        }
    }

    @Test("A successful sync removes the entry")
    func syncSuccessRemovesEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubBookmarksRepository()
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository()
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 0)
        #expect(bookmarksRepository.updateBookmarkCalls.contains { $0.id == "bm1" })
    }

    @Test("A connection failure stops the run and keeps the entry")
    func syncConnectivityFailureKeepsEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubBookmarksRepository()
        bookmarksRepository.updateBookmarkHandler = { _, _ in throw URLError(.notConnectedToInternet) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository()
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 1)
    }

    @Test("A 5xx server error keeps the entry for a later retry")
    func syncServerErrorKeepsEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubBookmarksRepository()
        bookmarksRepository.updateBookmarkHandler = { _, _ in throw APIError.serverError(503) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository()
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 1)
    }

    @Test("A 404 discards the entry instead of retrying forever")
    func syncNotFoundDiscardsEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubBookmarksRepository()
        bookmarksRepository.updateBookmarkHandler = { _, _ in throw APIError.serverError(404) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository()
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 0)
    }

    @Test("An error that says nothing about the change keeps the entry", arguments: [401, 403, 408, 429])
    func syncTemporaryClientErrorKeepsEntry(statusCode: Int) async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubBookmarksRepository()
        bookmarksRepository.updateBookmarkHandler = { _, _ in throw APIError.serverError(statusCode) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository()
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 1)
    }

    @Test("A label removed while its add is being sent is removed on the server too")
    func labelRemovedDuringSyncIsSent() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubBookmarksRepository()
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository()
        )
        bookmarksRepository.updateBookmarkHandler = { id, request in
            guard request.addLabels == ["tech"] else { return }
            try await sut.enqueue(.removeLabels(["tech"]), bookmarkId: id)
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.addLabels(["tech"])), in: coreDataManager.context)

        await sut.sync()
        await sut.sync()

        #expect(bookmarksRepository.updateBookmarkCalls.last?.request.removeLabels == ["tech"])
        #expect(await sut.pendingCount() == 0)
    }

    @Test("A progress update fetches the server value first, and sends only when it is higher")
    func syncProgressFetchesServerValueFirst() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubBookmarksRepository()
        bookmarksRepository.fetchBookmarkHandler = { _ in
            BookmarkDetail(id: "bm1", title: "", url: "", description: "", siteName: "", authors: [], created: "", updated: "", wordCount: 0, readingTime: 0, hasArticle: true, loaded: true, isMarked: false, isArchived: false, labels: [], thumbnailUrl: "", imageUrl: "", lang: "en", readProgress: 90)
        }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository()
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.progress(30, anchor: "a")), in: coreDataManager.context)

        await sut.sync()

        // The server was already further along, so nothing needed to be sent, and the entry is done.
        #expect(bookmarksRepository.updateBookmarkCalls.isEmpty)
        #expect(await sut.pendingCount() == 0)
    }
}

/// Minimal cached BookmarkEntity for tests that only need enough fields for `toDomain()` to succeed.
private enum TestCachedBookmark {
    @discardableResult
    static func insert(id: String, isArchived: Bool, into context: NSManagedObjectContext) -> BookmarkEntity {
        let entity = BookmarkEntity(context: context)
        entity.id = id
        entity.title = "Title"
        entity.url = "https://example.com/\(id)"
        entity.href = "https://api.example.com/bookmarks/\(id)"
        entity.created = "2026-01-01T00:00:00Z"
        entity.update = "2026-01-01T00:00:00Z"
        entity.siteName = "example.com"
        entity.site = "https://example.com"
        entity.isArchived = isArchived
        entity.isMarked = false
        entity.hasArticle = true
        entity.loaded = true
        entity.hasDeleted = false
        entity.documentType = "article"
        entity.textDirection = "ltr"
        entity.type = "article"
        return entity
    }
}
