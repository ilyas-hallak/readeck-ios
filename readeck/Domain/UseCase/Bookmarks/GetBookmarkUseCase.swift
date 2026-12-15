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
        let detail = try await repository.fetchBookmark(id: id)
        guard let pendingChange = await pendingChangesRepository.pendingChanges()[id] else {
            return detail
        }
        return pendingChange.applied(to: detail)
    }
}
