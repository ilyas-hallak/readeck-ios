import Foundation
import Combine
import SwiftUI

@MainActor
@Observable
final class SearchBookmarksViewModel {
    private let searchBookmarksUseCase: PSearchBookmarksUseCase
    private let updateBookmarkUseCase: PUpdateBookmarkUseCase
    private let deleteBookmarkUseCase: PDeleteBookmarkUseCase
    private let deletionQueue = PendingDeletionQueue()

    var searchQuery = "" {
        didSet {
            throttleSearch()
        }
    }
    var bookmarks: BookmarksPage?
    var isLoading = false
    var errorMessage: String?
    /// A failed swipe action, shown as an alert so the results stay on screen.
    var actionErrorMessage: String?
    var showTagsBookmark: Bookmark?
    var pendingDeletes: [String: PendingDelete] { deletionQueue.items }

    private var searchWorkItem: DispatchWorkItem?

    init(_ factory: UseCaseFactory = DefaultUseCaseFactory.shared) {
        self.searchBookmarksUseCase = factory.makeSearchBookmarksUseCase()
        self.updateBookmarkUseCase = factory.makeUpdateBookmarkUseCase()
        self.deleteBookmarkUseCase = factory.makeDeleteBookmarkUseCase()
    }

    private func throttleSearch() {
        searchWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task {
                await self.search()
            }
        }
        searchWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    func search() async {
        guard !searchQuery.isEmpty else {
            bookmarks = nil
            return
        }
        isLoading = true
        errorMessage = nil
        do {
            let result = try await searchBookmarksUseCase.execute(search: searchQuery)
            bookmarks = result
        } catch {
            errorMessage = "Fehler bei der Suche"
            bookmarks = nil
        }
        isLoading = false
    }

    /// Fetches the results again without replacing the list by the loading view.
    func refresh() async {
        let query = searchQuery
        guard !query.isEmpty else { return }
        do {
            let result = try await searchBookmarksUseCase.execute(search: query)
            guard query == searchQuery else { return }
            bookmarks = result
        } catch {
            Logger.viewModel.error("Failed to refresh search results: \(error.localizedDescription)")
        }
    }

    // MARK: - Swipe actions

    func handleSwipeAction(_ action: SwipeAction, bookmark: Bookmark, urlOpener: UrlOpener) {
        switch action {
        case .archive:
            Task { await toggleArchive(bookmark: bookmark) }
        case .favorite:
            Task { await toggleFavorite(bookmark: bookmark) }
        case .delete:
            deletionQueue.schedule(bookmark) { await self.delete($0) }
        case .showTags:
            showTagsBookmark = bookmark
        case .openInBrowser:
            URLUtil.open(url: bookmark.url, urlOpener: urlOpener)
        }
    }

    func undoDelete(bookmarkId: String) {
        deletionQueue.undo(bookmarkId: bookmarkId)
    }

    func toggleArchive(bookmark: Bookmark) async {
        do {
            try await updateBookmarkUseCase.toggleArchive(bookmarkId: bookmark.id, isArchived: !bookmark.isArchived)
            updateRow(id: bookmark.id) { $0.isArchived = !bookmark.isArchived }
            await refresh()
        } catch {
            Logger.viewModel.error("❌ Failed to change archive status: \(error.localizedDescription)")
            actionErrorMessage = NSLocalizedString(
                "Could not change the archive status. Check your connection and try again.",
                comment: "Archive error"
            )
        }
    }

    func toggleFavorite(bookmark: Bookmark) async {
        do {
            try await updateBookmarkUseCase.toggleFavorite(bookmarkId: bookmark.id, isMarked: !bookmark.isMarked)
            updateRow(id: bookmark.id) { $0.isMarked = !bookmark.isMarked }
            await refresh()
        } catch {
            Logger.viewModel.error("❌ Failed to change favorite status: \(error.localizedDescription)")
            actionErrorMessage = NSLocalizedString(
                "Could not change the favorite status. Check your connection and try again.",
                comment: "Favorite error"
            )
        }
    }

    /// Shows a change at once, also when the results can't be loaded again.
    private func updateRow(id: String, _ change: (inout Bookmark) -> Void) {
        guard var page = bookmarks, let index = page.bookmarks.firstIndex(where: { $0.id == id }) else { return }
        change(&page.bookmarks[index])
        bookmarks = page
    }

    func delete(_ bookmark: Bookmark) async {
        do {
            try await deleteBookmarkUseCase.execute(bookmarkId: bookmark.id)
            bookmarks?.bookmarks.removeAll { $0.id == bookmark.id }
        } catch {
            Logger.viewModel.error("❌ Failed to delete bookmark: \(error.localizedDescription)")
            actionErrorMessage = NSLocalizedString(
                "Could not delete the bookmark. Check your connection and try again.",
                comment: "Bookmark delete error"
            )
        }
    }
}
