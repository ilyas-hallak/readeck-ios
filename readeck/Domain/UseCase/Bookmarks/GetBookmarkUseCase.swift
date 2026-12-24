import Foundation

protocol PGetBookmarkUseCase: Sendable {
    func execute(id: String) async throws -> BookmarkDetail
}

final class GetBookmarkUseCase: PGetBookmarkUseCase {
    private let repository: PBookmarksRepository
    private let pendingChangesRepository: PPendingBookmarkChangesRepository

    init(repository: PBookmarksRepository, pendingChangesRepository: PPendingBookmarkChangesRepository) {
        self.repository = repository
        self.pendingChangesRepository = pendingChangesRepository
    }

    func execute(id: String) async throws -> BookmarkDetail {
        // A change can finish syncing while the request runs, and the response may still be
        // older than it, so what was pending before counts as well.
        let pendingBefore = await pendingChangesRepository.pendingChanges()[id]
        let detail = try await repository.fetchBookmark(id: id)
        let pendingAfter = await pendingChangesRepository.pendingChanges()[id]

        return [pendingBefore, pendingAfter].compactMap(\.self).reduce(detail) { $1.applied(to: $0) }
    }
}
