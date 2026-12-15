import Foundation

protocol PPendingBookmarkChangesRepository: Sendable {
    func enqueue(_ change: BookmarkChange, bookmarkId: String) async throws
    func pendingChanges() async -> [String: PendingBookmarkChange]
    func pendingCount() async -> Int
    func sync() async
}
