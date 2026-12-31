import Testing
import Foundation
import CoreData
import Synchronization
@preconcurrency import Combine
@testable import readeck

@Suite("PendingBookmarkChangesRepository")
struct PendingBookmarkChangesRepositoryTests {

    private let account = "me@https://a.example"

    private func makeSUT(
        bookmarksRepository: StubSyncServer = StubSyncServer(),
        networkMonitor: MockNetworkMonitorRepository = MockNetworkMonitorRepository()
    ) -> PendingBookmarkChangesRepository {
        PendingBookmarkChangesRepository(
            coreDataManager: .inMemory(),
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: networkMonitor,
            accountProvider: StubAccountProvider(account)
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
            bookmarksRepository: StubSyncServer(),
            networkMonitorRepository: networkMonitor,
            accountProvider: StubAccountProvider(account)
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
        let bookmarksRepository = StubSyncServer()
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true)
        let sut = makeSUT(bookmarksRepository: bookmarksRepository, networkMonitor: networkMonitor)

        try await sut.enqueue(.archive(true), bookmarkId: "bm1")
        await sut.sync()

        #expect(bookmarksRepository.updateCalls.isEmpty)
        #expect(await sut.pendingCount() == 1)
    }

    // MARK: - Sync outcomes

    private func seed(_ change: PendingBookmarkChange, in context: NSManagedObjectContext) throws {
        try seed(change, account: account, in: context)
    }

    private func seed(_ change: PendingBookmarkChange, account: String?, in context: NSManagedObjectContext) throws {
        try context.performAndWait {
            let entity = PendingBookmarkChangeEntity(context: context)
            entity.account = account
            entity.bookmarkId = change.bookmarkId
            entity.payload = try JSONEncoder().encode(change)
            entity.updatedAt = Date()
            try context.save()
        }
    }

    @Test("A successful sync removes the entry")
    func syncSuccessRemovesEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubSyncServer()
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider(account)
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 0)
        #expect(bookmarksRepository.updateCalls.contains { $0.id == "bm1" })
    }

    @Test("A connection failure stops the run and keeps the entry")
    func syncConnectivityFailureKeepsEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubSyncServer()
        bookmarksRepository.onUpdate = { _, _ in throw URLError(.notConnectedToInternet) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider(account)
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 1)
    }

    @Test("A 5xx server error keeps the entry for a later retry")
    func syncServerErrorKeepsEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubSyncServer()
        bookmarksRepository.onUpdate = { _, _ in throw APIError.serverError(503) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider(account)
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 1)
    }

    @Test("A 404 discards the entry instead of retrying forever")
    func syncNotFoundDiscardsEntry() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubSyncServer()
        bookmarksRepository.onUpdate = { _, _ in throw APIError.serverError(404) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider(account)
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 0)
    }

    @Test("An error that says nothing about the change keeps the entry", arguments: [401, 403, 408, 429])
    func syncTemporaryClientErrorKeepsEntry(statusCode: Int) async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubSyncServer()
        bookmarksRepository.onUpdate = { _, _ in throw APIError.serverError(statusCode) }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider(account)
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 1)
    }

    @Test("A label removed while its add is being sent is removed on the server too")
    func labelRemovedDuringSyncIsSent() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubSyncServer()
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider(account)
        )
        bookmarksRepository.onUpdate = { id, request in
            guard request.addLabels == ["tech"] else { return }
            try await sut.enqueue(.removeLabels(["tech"]), bookmarkId: id)
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.addLabels(["tech"])), in: coreDataManager.context)

        await sut.sync()
        await sut.sync()

        #expect(bookmarksRepository.updateCalls.last?.request.removeLabels == ["tech"])
        #expect(await sut.pendingCount() == 0)
    }

    @Test("A progress update fetches the server value first, and sends only when it is higher")
    func syncProgressFetchesServerValueFirst() async throws {
        let coreDataManager = CoreDataManager.inMemory()
        let bookmarksRepository = StubSyncServer()
        bookmarksRepository.onFetchBookmark = { _ in
            BookmarkDetail(id: "bm1", title: "", url: "", description: "", siteName: "", authors: [], created: "", updated: "", wordCount: 0, readingTime: 0, hasArticle: true, loaded: true, isMarked: false, isArchived: false, labels: [], thumbnailUrl: "", imageUrl: "", lang: "en", readProgress: 90)
        }
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: bookmarksRepository,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider(account)
        )
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.progress(30, anchor: "a")), in: coreDataManager.context)

        await sut.sync()

        // The server was already further along, so nothing needed to be sent, and the entry is done.
        #expect(bookmarksRepository.updateCalls.isEmpty)
        #expect(await sut.pendingCount() == 0)
    }

    // MARK: - Unavailable server

    @Test("A 404 while Readeck itself does not answer keeps the whole queue")
    func notFoundFromProxyKeepsQueue() async throws {
        let (sut, server, coreDataManager) = makeSyncSUT()
        server.onUpdate = { _, _ in throw APIError.serverError(404) }
        server.onFetchBookmarks = { throw APIError.serverError(404) }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)
        try seed(PendingBookmarkChange(bookmarkId: "bm2").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(await sut.pendingCount() == 2)
        #expect(server.updateCalls.count == 1)
    }

    @Test("A 404 from a proxy just before Readeck is back does not lose the change")
    func notFoundOnlyOnceIsSentAgain() async throws {
        let (sut, server, coreDataManager) = makeSyncSUT()
        server.onUpdate = { [unowned server] _, _ in
            if server.updateCalls.count == 1 { throw APIError.serverError(404) }
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(server.updateCalls.count == 2)
        #expect(await sut.pendingCount() == 0)
    }

    @Test("An expired session or a dead gateway stops the pass", arguments: [401, 502, 503, 504])
    func stopsPass(statusCode: Int) async throws {
        let (sut, server, coreDataManager) = makeSyncSUT()
        server.onUpdate = { _, _ in throw APIError.serverError(statusCode) }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)
        try seed(PendingBookmarkChange(bookmarkId: "bm2").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(server.updateCalls.count == 1)
        #expect(await sut.pendingCount() == 2)
    }

    @Test("When only the server comes back, the queue is sent without any other trigger")
    func retriesOnceServerIsBack() async throws {
        let (sut, server, coreDataManager) = makeSyncSUT(retryInterval: .milliseconds(20))
        server.onUpdate = { [unowned server] _, _ in
            if server.updateCalls.count < 3 { throw URLError(.cannotConnectToHost) }
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()
        for _ in 0..<200 where await sut.pendingCount() > 0 {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(await sut.pendingCount() == 0)
        #expect(server.updateCalls.count == 3)
    }

    @Test("A passing server error is retried without any other trigger", arguments: [500, 530])
    func retriesAfterServerError(statusCode: Int) async throws {
        let (sut, server, coreDataManager) = makeSyncSUT(retryInterval: .milliseconds(20))
        server.onUpdate = { [unowned server] _, _ in
            if server.updateCalls.count == 1 { throw APIError.serverError(statusCode) }
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()
        try await waitUntilSent(sut)

        #expect(await sut.pendingCount() == 0)
    }

    @Test("An HTML page instead of the reading progress is retried without any other trigger")
    func retriesAfterHTMLPageForProgress() async throws {
        let (sut, server, coreDataManager) = makeSyncSUT(retryInterval: .milliseconds(20))
        let fetchCount = Mutex(0)
        server.onFetchBookmark = { _ in
            let count = fetchCount.withLock { $0 += 1; return $0 }
            return count == 1 ? try JSONDecoder().decode(NoBookmark.self, from: Data("<html>".utf8)).detail : .empty
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.progress(30, anchor: nil)), in: coreDataManager.context)

        await sut.sync()
        try await waitUntilSent(sut)

        #expect(await sut.pendingCount() == 0)
    }

    @Test("A missing permission does not start the retries")
    func forbiddenIsNotRetried() async throws {
        let (sut, server, coreDataManager) = makeSyncSUT(retryInterval: .milliseconds(20))
        server.onUpdate = { _, _ in throw APIError.serverError(403) }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()
        try await Task.sleep(for: .milliseconds(300))

        #expect(server.updateCalls.count == 1)
        #expect(await sut.pendingCount() == 1)
    }

    private struct NoBookmark: Decodable {
        var detail: BookmarkDetail { .empty }
    }

    private func waitUntilSent(_ sut: PendingBookmarkChangesRepository) async throws {
        for _ in 0..<200 where await sut.pendingCount() > 0 {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: - Accounts

    @Test("Changes stay with their account through a sign-out and a different login")
    func changesStayWithTheirAccount() async throws {
        let accounts = StubAccountProvider("me@https://a.example")
        let (sut, server, coreDataManager) = makeSyncSUT(accountProvider: accounts)
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.addLabels(["private"])), in: coreDataManager.context)

        for other in [nil, "me@https://b.example", "you@https://a.example"] {
            accounts.account = other
            await sut.sync()
            #expect(server.updateCalls.isEmpty)
            #expect(await sut.pendingCount() == 0)
            #expect(await sut.pendingChanges().isEmpty)
        }

        accounts.account = "me@https://a.example"
        #expect(await sut.pendingCount() == 1)
        await sut.sync()
        #expect(server.updateCalls.map(\.request.addLabels) == [["private"]])
    }

    @Test("A login to another account while the progress is fetched sends nothing to it")
    func accountSwitchDuringProgressFetch() async throws {
        let accounts = StubAccountProvider(account)
        let (sut, server, coreDataManager) = makeSyncSUT(accountProvider: accounts)
        server.onFetchBookmark = { _ in
            accounts.account = "me@https://b.example"
            return .empty
        }
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.progress(30, anchor: nil)).merging(.addLabels(["private"]))
        try seed(change, in: coreDataManager.context)

        await sut.sync()

        #expect(server.updateCalls.isEmpty)
        accounts.account = account
        #expect(await sut.pendingCount() == 1)
    }

    @Test("A login to another account during a rejected request keeps the change", arguments: [1, 2])
    func accountSwitchDuringRejectedRequest(switchAtCall: Int) async throws {
        let accounts = StubAccountProvider(account)
        let (sut, server, coreDataManager) = makeSyncSUT(accountProvider: accounts)
        server.onUpdate = { [unowned server] _, _ in
            if server.updateCalls.count == switchAtCall { accounts.account = "me@https://b.example" }
            throw APIError.serverError(404)
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.addLabels(["private"])), in: coreDataManager.context)

        await sut.sync()

        #expect(server.updateCalls.count == switchAtCall)
        accounts.account = account
        #expect(await sut.pendingCount() == 1)
    }

    @Test("An expired session stops asking for entries without an account")
    func expiredSessionStopsAdoption() async throws {
        let (sut, server, coreDataManager) = makeSyncSUT()
        let fetchCount = Mutex(0)
        server.onFetchBookmark = { _ in
            fetchCount.withLock { $0 += 1 }
            throw APIError.serverError(401)
        }
        for id in ["bm1", "bm2", "bm3"] {
            try seed(PendingBookmarkChange(bookmarkId: id).merging(.archive(true)), account: nil, in: coreDataManager.context)
        }
        try seed(PendingBookmarkChange(bookmarkId: "bm4").merging(.archive(true)), in: coreDataManager.context)

        await sut.sync()

        #expect(fetchCount.withLock { $0 } == 1)
        #expect(server.updateCalls.isEmpty)
    }

    @Test("Two accounts can change the same bookmark id without touching each other's entry")
    func sameBookmarkInTwoAccounts() async throws {
        let accounts = StubAccountProvider("me@https://a.example")
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true)
        let (sut, _, _) = makeSyncSUT(accountProvider: accounts, networkMonitor: networkMonitor)

        try await sut.enqueue(.archive(true), bookmarkId: "bm1")
        accounts.account = "me@https://b.example"
        try await sut.enqueue(.favorite(true), bookmarkId: "bm1")

        #expect(await sut.pendingChanges()["bm1"]?.isArchived == nil)
        accounts.account = "me@https://a.example"
        #expect(await sut.pendingChanges()["bm1"]?.isArchived == true)
        #expect(await sut.pendingChanges()["bm1"]?.isMarked == nil)
    }

    @Test("An entry without an account is not sent when this account does not have the bookmark")
    func unboundEntryOfAnotherAccountStays() async throws {
        let (sut, server, coreDataManager) = makeSyncSUT()
        server.onFetchBookmark = { _ in throw APIError.serverError(404) }
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.addLabels(["private"])), account: nil, in: coreDataManager.context)

        await sut.sync()

        #expect(server.updateCalls.isEmpty)
        #expect(await sut.pendingCount() == 0)
        let context = coreDataManager.context
        let stored = try await context.perform { try context.count(for: PendingBookmarkChangeEntity.fetchRequest()) }
        #expect(stored == 1)
    }

    @Test("A new change to the same bookmark takes over the entry without an account")
    func enqueueMergesIntoUnboundEntry() async throws {
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true)
        let (sut, _, coreDataManager) = makeSyncSUT(networkMonitor: networkMonitor)
        try seed(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true)), account: nil, in: coreDataManager.context)

        try await sut.enqueue(.favorite(true), bookmarkId: "bm1")

        #expect(await sut.pendingCount() == 1)
        #expect(await sut.pendingChanges()["bm1"]?.isArchived == true)
        #expect(await sut.pendingChanges()["bm1"]?.isMarked == true)
    }

    // MARK: - Cache

    @Test("Labels changed offline are kept in the cached bookmark")
    func enqueueStoresLabelsInCache() async throws {
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true)
        let (sut, _, coreDataManager) = makeSyncSUT(networkMonitor: networkMonitor)
        try await insertCached(id: "bm1", isArchived: false, in: coreDataManager)

        try await sut.enqueue(.addLabels(["tech, news"]), bookmarkId: "bm1")

        #expect(try await cachedBookmark("bm1", in: coreDataManager).labels == ["tech, news"])
    }

    @Test("Fetched bookmarks update the cache, waiting changes still win")
    func refreshCacheUpdatesMetadata() async throws {
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true)
        let (sut, _, coreDataManager) = makeSyncSUT(networkMonitor: networkMonitor)
        try await insertCached(id: "bm1", isArchived: true, in: coreDataManager)
        try await insertCached(id: "bm2", isArchived: false, in: coreDataManager)
        try await sut.enqueue(.archive(true), bookmarkId: "bm2")
        var fetched = try await [cachedBookmark("bm1", in: coreDataManager), cachedBookmark("bm2", in: coreDataManager)]
        fetched[0].isArchived = false
        fetched[0].labels = ["web"]
        fetched[1].isArchived = false

        await sut.refreshCache(with: fetched)

        #expect(try await cachedBookmark("bm1", in: coreDataManager).isArchived == false)
        #expect(try await cachedBookmark("bm1", in: coreDataManager).labels == ["web"])
        #expect(try await cachedBookmark("bm2", in: coreDataManager).isArchived == true)
    }

    @Test("A title or description changed elsewhere reaches the cache")
    func refreshCacheUpdatesTexts() async throws {
        let (sut, _, coreDataManager) = makeSyncSUT()
        try await insertCached(id: "bm1", isArchived: false, in: coreDataManager)
        var fetched = try await cachedBookmark("bm1", in: coreDataManager)

        fetched.title = "Changed in the web"
        await sut.refreshCache(with: [fetched])
        #expect(try await cachedBookmark("bm1", in: coreDataManager).title == "Changed in the web")

        fetched.description = "New description"
        await sut.refreshCache(with: [fetched])
        #expect(try await cachedBookmark("bm1", in: coreDataManager).description == "New description")
    }

    @Test("Edited texts reach the cache and leave a waiting change alone")
    func editedTextsKeepWaitingChanges() async throws {
        let networkMonitor = MockNetworkMonitorRepository()
        networkMonitor.setForcedOffline(true)
        let (sut, _, coreDataManager) = makeSyncSUT(networkMonitor: networkMonitor)
        try await insertCached(id: "bm1", isArchived: false, in: coreDataManager)
        try await sut.enqueue(.archive(true), bookmarkId: "bm1")

        await OfflineCacheRepository(coreDataManager: coreDataManager)
            .updateCachedTexts(BookmarkTexts(title: "Mine", description: "Also mine"), bookmarkId: "bm1")

        let cached = try await cachedBookmark("bm1", in: coreDataManager)
        #expect(cached.title == "Mine")
        #expect(cached.description == "Also mine")
        #expect(cached.isArchived)
        #expect(await sut.pendingChanges()["bm1"]?.isArchived == true)
    }

    @Test("The cached article is only written when its texts changed")
    func sameTextsAreNotWritten() async throws {
        let (_, _, coreDataManager) = makeSyncSUT()
        try await insertCached(id: "bm1", isArchived: false, in: coreDataManager)
        let sut = OfflineCacheRepository(coreDataManager: coreDataManager)
        let saves = SaveCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: nil, queue: nil
        ) { notification in
            let coordinator = (notification.object as? NSManagedObjectContext)?.persistentStoreCoordinator
            if coordinator === coreDataManager.context.persistentStoreCoordinator { saves.count += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await sut.updateCachedTexts(BookmarkTexts(title: "New", description: "Text"), bookmarkId: "bm1")
        #expect(saves.count == 1)
        await sut.updateCachedTexts(BookmarkTexts(title: "New", description: "Text"), bookmarkId: "bm1")
        #expect(saves.count == 1)
    }

    private final class SaveCounter: @unchecked Sendable {
        var count = 0
    }

    private func insertCached(id: String, isArchived: Bool, in coreDataManager: CoreDataManager) async throws {
        let context = coreDataManager.context
        try await context.perform {
            TestCachedBookmark.insert(id: id, isArchived: isArchived, into: context)
            try context.save()
        }
    }

    private func cachedBookmark(_ id: String, in coreDataManager: CoreDataManager) async throws -> Bookmark {
        let context = coreDataManager.context
        return try await context.perform {
            let request: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
            request.predicate = NSPredicate(format: "id == %@", id)
            return try #require(context.fetch(request).first?.toDomain())
        }
    }

    private func makeSyncSUT(
        accountProvider: StubAccountProvider? = nil,
        networkMonitor: MockNetworkMonitorRepository = MockNetworkMonitorRepository(),
        retryInterval: Duration = .seconds(60)
    ) -> (PendingBookmarkChangesRepository, StubSyncServer, CoreDataManager) {
        let coreDataManager = CoreDataManager.inMemory()
        let server = StubSyncServer()
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: coreDataManager,
            bookmarksRepository: server,
            networkMonitorRepository: networkMonitor,
            accountProvider: accountProvider ?? StubAccountProvider(account),
            retryInterval: retryInterval
        )
        return (sut, server, coreDataManager)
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
