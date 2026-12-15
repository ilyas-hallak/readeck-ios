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
        var allBookmarks = try await repository.fetchBookmarks(state: state, limit: limit, offset: offset, search: search, type: type, tag: tag, sort: sort)

        let pendingChanges = await pendingChangesRepository.pendingChanges()
        if !pendingChanges.isEmpty {
            allBookmarks.bookmarks = allBookmarks.bookmarks.map { bookmark in
                pendingChanges[bookmark.id]?.applied(to: bookmark) ?? bookmark
            }
        }

        if let state {
            allBookmarks.bookmarks = allBookmarks.bookmarks.filter { bookmark in
                switch state {
                case .all:
                    return true
                case .unread:
                    return !bookmark.isArchived
                case .favorite:
                    return bookmark.isMarked
                case .archived:
                    return bookmark.isArchived
                }
            }
        }

        return allBookmarks
    }
}
