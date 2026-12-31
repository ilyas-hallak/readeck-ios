import Foundation
import Testing
@testable import readeck

@Suite("OfflineCacheSyncUseCase Tests")
struct OfflineCacheSyncUseCaseTests {
    /// Pages like the server: never more than 100 bookmarks per request.
    private final class FakeServer: PBookmarksRepository, @unchecked Sendable {
        var ids: [String]
        var articleError: Error?
        var onArticleRequest: (Int) -> Void = { _ in }
        private(set) var requestedPages: [Int] = []
        private(set) var requestedArticles: [String] = []

        init(count: Int) {
            ids = (0..<count).map { "id-\($0)" }
        }

        // swiftlint:disable:next discouraged_optional_collection
        func fetchBookmarks(state: BookmarkState?, limit: Int?, offset: Int?, search: String?, type: [BookmarkType]?, tag: String?, sort: String?) async throws -> BookmarksPage {
            let limit = limit ?? 50
            guard limit <= 100 else { throw APIError.serverError(422) }
            requestedPages.append(offset ?? 0)
            let page = ids.dropFirst(offset ?? 0).prefix(limit).map(Self.makeBookmark)
            return BookmarksPage(bookmarks: page, currentPage: nil, totalCount: ids.count, totalPages: nil, links: nil)
        }

        func fetchBookmarkArticle(id: String) async throws -> String {
            requestedArticles.append(id)
            onArticleRequest(requestedArticles.count)
            if let articleError { throw articleError }
            return "<p>\(id)</p>"
        }

        func fetchBookmark(id: String) async throws -> BookmarkDetail { throw APIError.invalidResponse }
        func createBookmark(createRequest: CreateBookmarkRequest) async throws -> String { "" }
        func updateBookmark(id: String, updateRequest: BookmarkUpdateRequest) async throws {}
        func updateBookmarkTexts(id: String, changes: [BookmarkTexts.Field: String]) async throws -> [BookmarkTexts.Field: String] { [:] }
        func deleteBookmark(id: String) async throws {}
        func searchBookmarks(search: String) async throws -> BookmarksPage { throw APIError.invalidResponse }
        func createShareLink(id: String) async throws -> URL { throw APIError.invalidResponse }
        func shareByEmail(id: String, email: String, format: EmailShareFormat) async throws {}

        private static func makeBookmark(id: String) -> Bookmark {
            Bookmark(
                id: id,
                title: id,
                url: "https://example.com/\(id)",
                href: "",
                description: "",
                authors: [],
                created: "2026-01-01T00:00:00Z",
                published: nil,
                updated: "2026-01-01T00:00:00Z",
                siteName: "",
                site: "",
                readingTime: 1,
                wordCount: 1,
                hasArticle: true,
                isArchived: false,
                isDeleted: false,
                isMarked: false,
                labels: [],
                lang: "en",
                loaded: true,
                readProgress: 0,
                documentType: "article",
                state: 0,
                textDirection: "ltr",
                type: "article",
                resources: BookmarkResources(article: nil, icon: nil, image: nil, log: nil, props: nil, thumbnail: nil)
            )
        }
    }

    private func makeSUT(
        server: FakeServer,
        limit: Double,
        settingsRepository: RecordingSettingsRepository = RecordingSettingsRepository()
    ) -> (OfflineCacheSyncUseCase, OfflineCacheRepository) {
        settingsRepository.offlineSettings = settings(limit: limit)
        let cache = OfflineCacheRepository(coreDataManager: .inMemory())
        let useCase = OfflineCacheSyncUseCase(
            offlineCacheRepository: cache,
            bookmarksRepository: server,
            settingsRepository: settingsRepository,
            pendingChangesRepository: StubPendingBookmarkChangesRepository(),
            retryDelay: .milliseconds(1)
        )
        return (useCase, cache)
    }

    private func settings(limit: Double) -> OfflineSettings {
        OfflineSettings(enabled: true, maxUnreadArticles: limit)
    }

    @Test("All unread loads every page", .timeLimit(.minutes(1)))
    func allUnreadLoadsEveryPage() async throws {
        let server = FakeServer(count: 230)
        let (useCase, cache) = makeSUT(server: server, limit: OfflineSettings.unlimited)

        await useCase.syncOfflineArticles(settings: settings(limit: OfflineSettings.unlimited))

        #expect(server.requestedPages == [0, 100, 200])
        #expect(try await cache.cachedArticleIds() == Set(server.ids))
    }

    @Test("A limit above 100 is loaded in pages and respected", .timeLimit(.minutes(1)))
    func limitAboveOnePage() async throws {
        let server = FakeServer(count: 300)
        let (useCase, cache) = makeSUT(server: server, limit: 150)

        await useCase.syncOfflineArticles(settings: settings(limit: 150))

        #expect(try await cache.cachedArticleIds() == Set(server.ids.prefix(150)))
    }

    @Test("A new article replaces the oldest one, not the newest", .timeLimit(.minutes(1)))
    func keepsTheNewestArticles() async throws {
        let server = FakeServer(count: 3)
        let (useCase, cache) = makeSUT(server: server, limit: 3)
        await useCase.syncOfflineArticles(settings: settings(limit: 3))

        server.ids.insert("new", at: 0)
        await useCase.syncOfflineArticles(settings: settings(limit: 3))

        #expect(try await cache.cachedArticleIds() == ["new", "id-0", "id-1"])
        // What was cached before is not downloaded again.
        #expect(server.requestedArticles.count == 4)
    }

    @Test("Stops when the connection is gone instead of trying every article", .timeLimit(.minutes(1)))
    func stopsWhenConnectionIsGone() async {
        let server = FakeServer(count: 50)
        server.articleError = URLError(.notConnectedToInternet)
        let (useCase, _) = makeSUT(server: server, limit: 50)

        await useCase.syncOfflineArticles(settings: settings(limit: 50))

        #expect(server.requestedArticles.count == 3)
    }

    @Test("A second sync does not start while one is running", .timeLimit(.minutes(1)))
    func doesNotRunTwice() async {
        let server = FakeServer(count: 5)
        let (useCase, _) = makeSUT(server: server, limit: 5)

        async let first: Void = useCase.syncOfflineArticles(settings: settings(limit: 5))
        async let second: Void = useCase.syncOfflineArticles(settings: settings(limit: 5))
        _ = await (first, second)

        #expect(server.requestedPages == [0])
    }

    @Test("Stops when offline reading is turned off meanwhile", .timeLimit(.minutes(1)))
    func stopsWhenTurnedOff() async {
        let server = FakeServer(count: 50)
        let repository = RecordingSettingsRepository()
        server.onArticleRequest = { if $0 == 2 { repository.offlineSettings.enabled = false } }
        let (useCase, _) = makeSUT(server: server, limit: 50, settingsRepository: repository)

        await useCase.syncOfflineArticles(settings: settings(limit: 50))

        #expect(server.requestedArticles.count == 2)
        #expect(repository.offlineSettings.lastSyncDate == nil)
    }

    @Test("Stops when the user signs out meanwhile", .timeLimit(.minutes(1)))
    func stopsWhenSignedOut() async {
        let server = FakeServer(count: 50)
        let repository = RecordingSettingsRepository()
        server.onArticleRequest = { if $0 == 2 { repository.hasFinishedSetup = false } }
        let (useCase, _) = makeSUT(server: server, limit: 50, settingsRepository: repository)

        await useCase.syncOfflineArticles(settings: settings(limit: 50))

        #expect(server.requestedArticles.count == 2)
    }

    @Test("Nothing is cached any more once the sync was stopped", .timeLimit(.minutes(1)))
    func stopSyncWaitsForTheRunningArticle() async throws {
        let server = FakeServer(count: 50)
        let (useCase, cache) = makeSUT(server: server, limit: 50)
        let (started, continuation) = AsyncStream<Void>.makeStream()
        server.onArticleRequest = { if $0 == 2 { continuation.yield() } }

        let sync = Task { await useCase.syncOfflineArticles(settings: settings(limit: 50)) }
        for await _ in started { break }
        try await useCase.withSyncStopped {
            try await cache.clearCache()
            // For example "Sync Now" while the logout is still running.
            await useCase.syncOfflineArticles(settings: settings(limit: 50))
        }
        await sync.value
        #expect(try await cache.cachedArticleIds().isEmpty)
        #expect(server.requestedArticles.count < 50)

        await useCase.syncOfflineArticles(settings: settings(limit: 50))
        #expect(try await cache.cachedArticleIds().count == 50)
    }

    @Test("An expired session stops the sync at once", .timeLimit(.minutes(1)))
    func stopsWhenSessionExpired() async {
        let server = FakeServer(count: 50)
        server.articleError = APIError.serverError(401)
        let (useCase, _) = makeSUT(server: server, limit: 50)

        await useCase.syncOfflineArticles(settings: settings(limit: 50))

        #expect(server.requestedArticles.count == 1)
    }

    @Test("Stops when the proxy only reports a dead server", .timeLimit(.minutes(1)))
    func stopsWhenGatewayFails() async {
        let server = FakeServer(count: 50)
        server.articleError = APIError.serverError(502)
        let (useCase, _) = makeSUT(server: server, limit: 50)

        await useCase.syncOfflineArticles(settings: settings(limit: 50))

        // Three articles, each with two retries.
        #expect(server.requestedArticles.count == 9)
    }
}
