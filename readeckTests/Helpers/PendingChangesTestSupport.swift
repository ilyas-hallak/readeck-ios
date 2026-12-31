import Foundation
@testable import readeck

final class StubPendingBookmarkChangesRepository: PPendingBookmarkChangesRepository, @unchecked Sendable {
    var changes: [String: PendingBookmarkChange] = [:]
    private(set) var enqueuedChanges: [(change: BookmarkChange, bookmarkId: String)] = []
    private(set) var syncCallCount = 0

    func enqueue(_ change: BookmarkChange, bookmarkId: String) async throws {
        enqueuedChanges.append((change, bookmarkId))
        let current = changes[bookmarkId] ?? PendingBookmarkChange(bookmarkId: bookmarkId)
        changes[bookmarkId] = current.merging(change)
    }

    func pendingChanges() async -> [String: PendingBookmarkChange] { changes }

    func pendingCount() async -> Int { changes.count }

    func sync() async { syncCallCount += 1 }

    private(set) var cacheRefreshes: [[Bookmark]] = []
    func refreshCache(with bookmarks: [Bookmark]) async { cacheRefreshes.append(bookmarks) }
}

final class StubAccountProvider: PCurrentAccountProvider, @unchecked Sendable {
    var account: String?

    init(_ account: String?) { self.account = account }

    func currentAccount() -> String? { account }
}

/// Accepts everything unless a handler says otherwise.
final class StubSyncServer: PBookmarksRepository, @unchecked Sendable {
    var onFetchBookmark: ((String) async throws -> BookmarkDetail)?
    var onFetchBookmarks: (() throws -> Void)?
    var onUpdate: ((String, BookmarkUpdateRequest) async throws -> Void)?
    /// Confirms every field unless a test says otherwise.
    var onUpdateTexts: (([BookmarkTexts.Field: String]) throws -> [BookmarkTexts.Field: String])?
    private(set) var textChanges: [[BookmarkTexts.Field: String]] = []
    private(set) var updateCalls: [(id: String, request: BookmarkUpdateRequest)] = []

    // swiftlint:disable:next discouraged_optional_collection
    func fetchBookmarks(state: BookmarkState?, limit: Int?, offset: Int?, search: String?, type: [BookmarkType]?, tag: String?, sort: String?) async throws -> BookmarksPage {
        try onFetchBookmarks?()
        return BookmarksPage(bookmarks: [], currentPage: 1, totalCount: 0, totalPages: 1, links: nil)
    }

    func fetchBookmark(id: String) async throws -> BookmarkDetail {
        try await onFetchBookmark?(id) ?? .empty
    }

    func updateBookmark(id: String, updateRequest: BookmarkUpdateRequest) async throws {
        updateCalls.append((id, updateRequest))
        try await onUpdate?(id, updateRequest)
    }

    func updateBookmarkTexts(id: String, changes: [BookmarkTexts.Field: String]) async throws -> [BookmarkTexts.Field: String] {
        textChanges.append(changes)
        return try onUpdateTexts?(changes) ?? changes
    }

    func fetchBookmarkArticle(id: String) async throws -> String { fatalError("unused") }
    func createBookmark(createRequest: CreateBookmarkRequest) async throws -> String { fatalError("unused") }
    func deleteBookmark(id: String) async throws { fatalError("unused") }
    func searchBookmarks(search: String) async throws -> BookmarksPage { fatalError("unused") }
    func createShareLink(id: String) async throws -> URL { fatalError("unused") }
    func shareByEmail(id: String, email: String, format: EmailShareFormat) async throws {}
}
