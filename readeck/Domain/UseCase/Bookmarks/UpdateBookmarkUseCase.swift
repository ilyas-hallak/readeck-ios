import Foundation

protocol PUpdateBookmarkUseCase: Sendable {
    func execute(bookmarkId: String, updateRequest: BookmarkUpdateRequest) async throws
    func toggleArchive(bookmarkId: String, isArchived: Bool) async throws
    func toggleFavorite(bookmarkId: String, isMarked: Bool) async throws
    func markAsDeleted(bookmarkId: String) async throws
    func updateReadProgress(bookmarkId: String, progress: Int, anchor: String?) async throws
    func resetReadProgress(bookmarkId: String) async throws
    func updateTitle(bookmarkId: String, title: String) async throws
    func updateLabels(bookmarkId: String, labels: [String]) async throws
    func addLabels(bookmarkId: String, labels: [String]) async throws
    func removeLabels(bookmarkId: String, labels: [String]) async throws
}

final class UpdateBookmarkUseCase: PUpdateBookmarkUseCase {
    private let repository: PBookmarksRepository
    private let pendingChangesRepository: PPendingBookmarkChangesRepository

    init(repository: PBookmarksRepository, pendingChangesRepository: PPendingBookmarkChangesRepository) {
        self.repository = repository
        self.pendingChangesRepository = pendingChangesRepository
    }

    func execute(bookmarkId: String, updateRequest: BookmarkUpdateRequest) async throws {
        try await repository.updateBookmark(id: bookmarkId, updateRequest: updateRequest)
    }

    // Queued: archive, favorite, read progress and its reset wait for a connection instead of failing outright.

    func toggleArchive(bookmarkId: String, isArchived: Bool) async throws {
        try await pendingChangesRepository.enqueue(.archive(isArchived), bookmarkId: bookmarkId)
    }

    func toggleFavorite(bookmarkId: String, isMarked: Bool) async throws {
        try await pendingChangesRepository.enqueue(.favorite(isMarked), bookmarkId: bookmarkId)
    }

    func updateReadProgress(bookmarkId: String, progress: Int, anchor: String? = nil) async throws {
        try await pendingChangesRepository.enqueue(.progress(progress, anchor: anchor), bookmarkId: bookmarkId)
    }

    func resetReadProgress(bookmarkId: String) async throws {
        try await pendingChangesRepository.enqueue(.resetProgress, bookmarkId: bookmarkId)
    }

    // Direct: deleting, the title and setting the full label list stay synchronous and offline-disabled.

    func markAsDeleted(bookmarkId: String) async throws {
        try await execute(bookmarkId: bookmarkId, updateRequest: .delete(true))
    }

    func updateTitle(bookmarkId: String, title: String) async throws {
        try await execute(bookmarkId: bookmarkId, updateRequest: .updateTitle(title))
    }

    func updateLabels(bookmarkId: String, labels: [String]) async throws {
        try await execute(bookmarkId: bookmarkId, updateRequest: .updateLabels(labels))
    }

    func addLabels(bookmarkId: String, labels: [String]) async throws {
        try await execute(bookmarkId: bookmarkId, updateRequest: .addLabels(labels))
    }

    func removeLabels(bookmarkId: String, labels: [String]) async throws {
        try await execute(bookmarkId: bookmarkId, updateRequest: .removeLabels(labels))
    }
}
