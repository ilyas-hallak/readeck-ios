import Foundation

protocol PSearchBookmarksUseCase: Sendable {
    func execute(search: String) async throws -> BookmarksPage
}

final class SearchBookmarksUseCase: PSearchBookmarksUseCase {
    private let repository: PBookmarksRepository
    private let pendingChangesRepository: PPendingBookmarkChangesRepository

    init(repository: PBookmarksRepository, pendingChangesRepository: PPendingBookmarkChangesRepository) {
        self.repository = repository
        self.pendingChangesRepository = pendingChangesRepository
    }

    func execute(search: String) async throws -> BookmarksPage {
        try await pendingChangesRepository.overlay {
            try await repository.searchBookmarks(search: search)
        }
    }
}
