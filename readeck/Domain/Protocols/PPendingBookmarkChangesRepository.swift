import Foundation

protocol PPendingBookmarkChangesRepository: Sendable {
    func enqueue(_ change: BookmarkChange, bookmarkId: String) async throws
    func pendingChanges() async -> [String: PendingBookmarkChange]
    func pendingCount() async -> Int
    func sync() async
    /// Brings the metadata of already cached articles up to date with fetched bookmarks.
    func refreshCache(with bookmarks: [Bookmark]) async
}

extension PPendingBookmarkChangesRepository {
    /// Shows waiting changes on a fetched page and keeps the cache in step with it.
    func overlay(onto fetch: () async throws -> BookmarksPage) async rethrows -> BookmarksPage {
        // A change can finish syncing while the request runs, and the response may still be
        // older than it, so what was pending before counts as well.
        let pendingBefore = await pendingChanges()
        let page = try await fetch().applying(pendingBefore).applying(await pendingChanges())
        await refreshCache(with: page.bookmarks)
        return page
    }
}
