import Foundation

protocol PGetBookmarksUseCase: Sendable {
    // swiftlint:disable:next discouraged_optional_collection
    func execute(state: BookmarkState?, limit: Int?, offset: Int?, search: String?, type: [BookmarkType]?, tag: String?, sort: String?) async throws -> BookmarksPage
}

final class GetBookmarksUseCase: PGetBookmarksUseCase {
    private let repository: PBookmarksRepository
    private let pendingChangesRepository: PPendingBookmarkChangesRepository

    init(repository: PBookmarksRepository, pendingChangesRepository: PPendingBookmarkChangesRepository) {
        self.repository = repository
        self.pendingChangesRepository = pendingChangesRepository
    }

    // swiftlint:disable:next discouraged_optional_collection
    func execute(state: BookmarkState? = nil, limit: Int? = nil, offset: Int? = nil, search: String? = nil, type: [BookmarkType]? = nil, tag: String? = nil, sort: String? = nil) async throws -> BookmarksPage {
        let page = try await pendingChangesRepository.overlay {
            try await repository.fetchBookmarks(state: state, limit: limit, offset: offset, search: search, type: type, tag: tag, sort: sort)
        }

        guard let state else { return page }
        return page.filtered(by: state)
    }
}
