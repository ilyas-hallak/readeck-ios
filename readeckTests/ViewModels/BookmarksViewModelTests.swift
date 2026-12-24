import Testing
import Foundation
import Combine
@testable import readeck

@Suite("BookmarksViewModel Tests")
@MainActor
struct BookmarksViewModelTests {

    private func createSUT() -> (BookmarksViewModel, TestUseCaseFactory) {
        let factory = TestUseCaseFactory()
        let vm = BookmarksViewModel(factory)
        return (vm, factory)
    }

    private func bookmark(id: String) -> Bookmark {
        Bookmark(
            id: id, title: id, url: "https://example.com/\(id)", href: "https://example.com/\(id)",
            description: "", authors: [], created: "", published: "", updated: "",
            siteName: "example.com", site: "https://example.com", readingTime: 2, wordCount: 20,
            hasArticle: true, isArchived: false, isDeleted: false, isMarked: false, labels: [],
            lang: "EN", loaded: false, readProgress: 0, documentType: "", state: 0,
            textDirection: "ltr", type: "",
            resources: .init(article: nil, icon: nil, image: nil, log: nil, props: nil, thumbnail: nil)
        )
    }

    // MARK: - Load Bookmarks

    @Test("Load bookmarks populates list")
    func loadBookmarksPopulatesList() async {
        let (vm, factory) = createSUT()
        let page = BookmarksPage(
            bookmarks: [.mock],
            currentPage: 1,
            totalCount: 1,
            totalPages: 1,
            links: nil
        )
        factory.mockGetBookmarks.result = .success(page)

        await vm.loadBookmarks()

        #expect(vm.bookmarks?.bookmarks.count == 1)
        #expect(vm.bookmarks?.bookmarks.first?.id == Bookmark.mock.id)
        #expect(vm.errorMessage == nil)
        #expect(vm.isLoading == false)
    }

    @Test("Load bookmarks with empty result")
    func loadBookmarksEmpty() async {
        let (vm, factory) = createSUT()
        let emptyPage = BookmarksPage(
            bookmarks: [],
            currentPage: 1,
            totalCount: 0,
            totalPages: 1,
            links: nil
        )
        factory.mockGetBookmarks.result = .success(emptyPage)

        await vm.loadBookmarks()

        #expect(vm.bookmarks?.bookmarks.isEmpty == true)
        #expect(vm.errorMessage == nil)
    }

    @Test("Load bookmarks failure sets error state")
    func loadBookmarksFailure() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(TestError.networkError)

        await vm.loadBookmarks()

        #expect(vm.errorMessage?.hasPrefix("Error loading bookmarks") == true)
        #expect(vm.isLoading == false)
    }

    // MARK: - Toggle Archive

    @Test("Toggle archive calls update use case")
    func toggleArchive() async {
        let (vm, factory) = createSUT()
        // Pre-populate so loadBookmarks inside toggleArchive succeeds
        let page = BookmarksPage(
            bookmarks: [.mock],
            currentPage: 1,
            totalCount: 1,
            totalPages: 1,
            links: nil
        )
        factory.mockGetBookmarks.result = .success(page)

        await vm.toggleArchive(bookmark: .mock)

        #expect(factory.mockUpdateBookmark.toggleArchiveCalled == true)
    }

    @Test("Archiving takes the row out of Unread even when the list can't be reloaded")
    func toggleArchiveWithDeadServerRemovesRow() async {
        let (vm, factory) = createSUT()
        let page = BookmarksPage(bookmarks: [bookmark(id: "1"), bookmark(id: "2")], currentPage: 1, totalCount: 2, totalPages: 1, links: nil)
        factory.mockGetBookmarks.result = .success(page)
        await vm.loadBookmarks(state: .unread)
        factory.mockGetBookmarks.result = .failure(URLError(.cannotConnectToHost))
        factory.mockSyncPendingBookmarkChanges.pendingChangesValue = [
            "1": PendingBookmarkChange(bookmarkId: "1").merging(.archive(true))
        ]

        await vm.toggleArchive(bookmark: bookmark(id: "1"))

        #expect(vm.bookmarks?.bookmarks.map(\.id) == ["2"])
    }

    @Test("In All the row shows the new state, so the next swipe can undo it")
    func toggleArchiveWithDeadServerUpdatesRowInAll() async {
        let (vm, factory) = createSUT()
        let page = BookmarksPage(bookmarks: [bookmark(id: "1")], currentPage: 1, totalCount: 1, totalPages: 1, links: nil)
        factory.mockGetBookmarks.result = .success(page)
        await vm.loadBookmarks(state: .all)
        factory.mockGetBookmarks.result = .failure(URLError(.cannotConnectToHost))
        factory.mockSyncPendingBookmarkChanges.pendingChangesValue = [
            "1": PendingBookmarkChange(bookmarkId: "1").merging(.archive(true))
        ]

        await vm.toggleArchive(bookmark: bookmark(id: "1"))

        #expect(vm.bookmarks?.bookmarks.first?.isArchived == true)
    }

    @Test("An open article that left Favorites still knows which article comes next")
    func removedFavoriteKeepsItsPlace() async {
        let (vm, factory) = createSUT()
        let favorites = ["1", "2", "3"].map { id in
            var favorite = bookmark(id: id)
            favorite.isMarked = true
            return favorite
        }
        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: favorites, currentPage: 1, totalCount: 3, totalPages: 1, links: nil)
        )
        await vm.loadBookmarks(state: .favorite)
        factory.mockGetBookmarks.result = .failure(URLError(.cannotConnectToHost))
        factory.mockSyncPendingBookmarkChanges.pendingChangesValue = [
            "2": PendingBookmarkChange(bookmarkId: "2").merging(.favorite(false))
        ]
        await vm.toggleFavorite(bookmark: favorites[1])

        #expect(vm.bookmarks?.bookmarks.map(\.id) == ["1", "3"])
        #expect(nextSelection(after: "2", in: vm.bookmarkIds(keeping: "2")) == .next("3"))
        #expect(nextSelection(after: "2", in: vm.bookmarkIds(keeping: nil)) == .noop)
    }

    @Test("Archiving preserves the active type filter (regression: Codeberg #39)")
    func toggleArchivePreservesTypeFilter() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [.mock], currentPage: 1, totalCount: 1, totalPages: 1, links: nil)
        )
        // Load the Unread tab showing all types (articles, videos, photos).
        await vm.loadBookmarks(state: .unread, type: [.article, .video, .photo])

        await vm.toggleArchive(bookmark: .mock)

        // The reload after archiving must keep the active filter instead of falling back to
        // [.article]; otherwise videos/photos vanish from the list until the tab is switched.
        #expect(factory.mockGetBookmarks.lastType == [.article, .video, .photo])
    }

    @Test("A load requested while a refresh is in flight keeps its filter (regression: Codeberg #39)")
    func loadDuringRefreshKeepsRequestedFilter() async {
        let (vm, factory) = createSUT()
        let allTypes: [BookmarkType] = [.article, .video, .photo]

        // At launch a network change triggers a refresh before the view has set its filter.
        factory.mockGetBookmarks.holdNextCall = true
        let refresh = Task { await vm.refreshBookmarks() }
        while factory.mockGetBookmarks.heldCall == nil { await Task.yield() }

        // The view's own initial load arrives while that refresh is still running.
        await vm.loadBookmarks(state: .unread, type: allTypes)
        factory.mockGetBookmarks.releaseHeldCall()
        await refresh.value

        #expect(vm.currentType == allTypes)
        #expect(factory.mockGetBookmarks.lastType == allTypes)

        await vm.toggleArchive(bookmark: .mock)
        #expect(factory.mockGetBookmarks.lastType == allTypes)
    }

    @Test("A load requested while more pages are loading still runs with its filter")
    func loadDuringLoadMoreRunsAfterwards() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [.mock], currentPage: 1, totalCount: 2, totalPages: 2, links: nil)
        )
        await vm.loadBookmarks(state: .unread, type: [.article])

        factory.mockGetBookmarks.holdNextCall = true
        let loadMore = Task { await vm.loadMoreBookmarks() }
        while factory.mockGetBookmarks.heldCall == nil { await Task.yield() }

        await vm.loadBookmarks(state: .unread, type: [.video])
        factory.mockGetBookmarks.releaseHeldCall()
        await loadMore.value

        #expect(factory.mockGetBookmarks.lastType == [.video])
    }

    @Test("A filter change while loading the next page discards that stale page (regression: Codeberg #39)")
    func filterChangeDuringLoadMoreDiscardsStalePage() async {
        let (vm, factory) = createSUT()
        let firstBookmark = bookmark(id: "page1")
        let staleBookmark = bookmark(id: "stale-page2")
        let newFilterBookmark = bookmark(id: "video-page1")

        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [firstBookmark], currentPage: 1, totalCount: 2, totalPages: 2, links: nil)
        )
        await vm.loadBookmarks(state: .unread, type: [.article])

        // The in-flight "load more" call still targets the old filter.
        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [staleBookmark], currentPage: 2, totalCount: 2, totalPages: 2, links: nil)
        )
        factory.mockGetBookmarks.holdNextCall = true
        let loadMore = Task { await vm.loadMoreBookmarks() }
        while factory.mockGetBookmarks.heldCall == nil { await Task.yield() }

        // The filter changes while that request is still in flight.
        await vm.loadBookmarks(state: .unread, type: [.video])

        // Hold the refresh's own fetch too, so we can inspect the state right after the
        // stale page's request resolves but before the refresh has replaced the list.
        factory.mockGetBookmarks.holdNextCall = true
        factory.mockGetBookmarks.releaseHeldCall()
        while factory.mockGetBookmarks.heldCall == nil { await Task.yield() }

        #expect(vm.bookmarks?.bookmarks.contains(where: { $0.id == staleBookmark.id }) == false)

        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [newFilterBookmark], currentPage: 1, totalCount: 1, totalPages: 1, links: nil)
        )
        factory.mockGetBookmarks.releaseHeldCall()
        await loadMore.value

        #expect(vm.bookmarks?.bookmarks.map(\.id) == [newFilterBookmark.id])
    }

    // MARK: - Toggle Favorite

    @Test("Toggle favorite calls update use case")
    func toggleFavorite() async {
        let (vm, factory) = createSUT()
        let page = BookmarksPage(
            bookmarks: [.mock],
            currentPage: 1,
            totalCount: 1,
            totalPages: 1,
            links: nil
        )
        factory.mockGetBookmarks.result = .success(page)

        await vm.toggleFavorite(bookmark: .mock)

        #expect(factory.mockUpdateBookmark.toggleFavoriteCalled == true)
    }

    // MARK: - Delete with Undo

    @Test("Delete bookmark with undo tracks pending delete")
    func deleteBookmarkWithUndo() {
        let (vm, _) = createSUT()
        let bookmark = Bookmark.mock

        vm.deleteBookmarkWithUndo(bookmark: bookmark)

        #expect(vm.pendingDeletes[bookmark.id] != nil)
        #expect(vm.pendingDeletes[bookmark.id]?.bookmark.id == bookmark.id)

        // Clean up: cancel the pending delete to avoid background task leaking
        vm.undoDelete(bookmarkId: bookmark.id)
    }

    // MARK: - Error Mapping

    @Test("Network-level errors are flagged as network errors")
    func loadBookmarksNetworkErrorSetsNetworkFlag() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(URLError(.notConnectedToInternet))

        await vm.loadBookmarks()

        #expect(vm.isNetworkError == true)
        #expect(vm.errorMessage == "No internet connection")
    }

    @Test("Other URLErrors are not flagged as network errors")
    func loadBookmarksOtherURLErrorKeepsNetworkFlagOff() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(URLError(.badServerResponse))

        await vm.loadBookmarks()

        #expect(vm.isNetworkError == false)
        #expect(vm.errorMessage?.hasPrefix("Network error") == true)
    }

    @Test("401 maps to a session-expired message")
    func loadBookmarksUnauthorizedMessage() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(APIError.serverError(401))

        await vm.loadBookmarks()

        #expect(vm.errorMessage == "Session expired. Please log in again.")
        #expect(vm.isNetworkError == false)
    }

    @Test("5xx maps to a retryable server error message")
    func loadBookmarksServerErrorMessage() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(APIError.serverError(503))

        await vm.loadBookmarks()

        #expect(vm.errorMessage == "Server error (code: 503). Please try again later.")
    }

    @Test("Invalid URL maps to a settings hint")
    func loadBookmarksInvalidURLMessage() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(APIError.invalidURL)

        await vm.loadBookmarks()

        #expect(vm.errorMessage == "Invalid server URL. Please check your settings.")
    }

    @Test("Server errors carrying a message surface that message instead of failing silently")
    func loadBookmarksServerErrorWithMessageIsSurfaced() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(
            APIError.serverErrorWithMessage(statusCode: 422, message: "Invalid sort field")
        )

        await vm.loadBookmarks()

        // Used to leave errorMessage nil, so the list looked healthy while nothing loaded.
        #expect(vm.errorMessage == "Invalid sort field")
    }

    @Test("A failed reload keeps the previously loaded bookmarks visible")
    func loadBookmarksFailureKeepsExistingData() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [.mock], currentPage: 1, totalCount: 1, totalPages: 1, links: nil)
        )
        await vm.loadBookmarks()

        factory.mockGetBookmarks.result = .failure(TestError.networkError)
        await vm.loadBookmarks()

        #expect(vm.bookmarks?.bookmarks.count == 1)
        #expect(vm.errorMessage != nil)
    }

    @Test("Retrying clears the previous error state")
    func retryLoadingClearsErrorState() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .failure(URLError(.notConnectedToInternet))
        await vm.loadBookmarks()
        #expect(vm.isNetworkError == true)

        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [.mock], currentPage: 1, totalCount: 1, totalPages: 1, links: nil)
        )
        await vm.retryLoading()

        #expect(vm.errorMessage == nil)
        #expect(vm.isNetworkError == false)
    }

    // MARK: - Mutation Error Paths

    @Test("Archive failure is reported as an action error, not as a list error (regression: Codeberg #54)")
    func toggleArchiveFailure() async {
        let (vm, factory) = createSUT()
        factory.mockUpdateBookmark.result = .failure(TestError.networkError)

        await vm.toggleArchive(bookmark: .mock)

        // errorMessage is only shown when the list is empty, so a failed swipe went unnoticed.
        #expect(vm.actionErrorMessage == NSLocalizedString("Could not change the archive status. Check your connection and try again.", comment: ""))
        #expect(vm.errorMessage == nil)
    }

    @Test("Favorite failure is reported as an action error, not as a list error (regression: Codeberg #54)")
    func toggleFavoriteFailure() async {
        let (vm, factory) = createSUT()
        factory.mockUpdateBookmark.result = .failure(TestError.networkError)

        await vm.toggleFavorite(bookmark: .mock)

        #expect(vm.actionErrorMessage == NSLocalizedString("Could not change the favorite status. Check your connection and try again.", comment: ""))
        #expect(vm.errorMessage == nil)
    }

    @Test("Reset read progress failure is reported as an action error")
    func resetReadProgressFailure() async {
        let (vm, factory) = createSUT()
        factory.mockUpdateBookmark.result = .failure(TestError.networkError)

        await vm.resetReadProgress(bookmark: .mock)

        #expect(vm.actionErrorMessage == NSLocalizedString("Could not reset the reading progress. Check your connection and try again.", comment: ""))
        #expect(vm.errorMessage == nil)
    }

    @Test("A failed delete keeps the row once and reports an action error (regression: Codeberg #54)")
    func deleteFailureKeepsSingleRow() async {
        let (vm, factory) = createSUT()
        let bookmark = bookmark(id: "a")
        factory.mockGetBookmarks.result = .success(BookmarksPage(bookmarks: [bookmark], currentPage: 1, totalCount: 1, totalPages: 1, links: nil))
        factory.mockDeleteBookmark.result = .failure(TestError.networkError)
        await vm.loadBookmarks()

        vm.deleteBookmarkWithUndo(bookmark: bookmark)
        // Waits out the undo window, then the delete itself.
        await vm.pendingDeletes[bookmark.id]?.deleteTask?.value

        #expect(vm.bookmarks?.bookmarks.map(\.id) == ["a"])
        #expect(vm.actionErrorMessage == NSLocalizedString("Could not delete the bookmark. Check your connection and try again.", comment: ""))
        #expect(vm.errorMessage == nil)
    }

    // MARK: - Offline Fallback

    @Test("Offline load falls back to cached bookmarks")
    func loadCachedBookmarksFromUIUsesCache() async {
        let (vm, factory) = createSUT()
        factory.mockGetCachedBookmarks.result = .success([.mock])

        await vm.loadCachedBookmarksFromUI()

        #expect(factory.mockGetCachedBookmarks.executeCalled == true)
        #expect(vm.bookmarks?.bookmarks.count == 1)
        #expect(vm.isNetworkError == true)
        #expect(vm.errorMessage == "No internet connection")
    }

    @Test("Offline fallback only reads the cache on the Unread tab")
    func cachedBookmarksSkippedOutsideUnread() async {
        let (vm, factory) = createSUT()
        factory.mockGetBookmarks.result = .success(
            BookmarksPage(bookmarks: [.mock], currentPage: 1, totalCount: 1, totalPages: 1, links: nil)
        )
        await vm.loadBookmarks(state: .archived)

        await vm.loadCachedBookmarksFromUI()

        // Only the Unread list is cached for offline use; the other tabs must not
        // silently show unread items.
        #expect(factory.mockGetCachedBookmarks.executeCalled == false)
    }

    @Test("A failing cache read leaves the offline error message in place")
    func cachedBookmarksFailureKeepsOfflineMessage() async {
        let (vm, factory) = createSUT()
        factory.mockGetCachedBookmarks.result = .failure(TestError.networkError)

        await vm.loadCachedBookmarksFromUI()

        #expect(vm.bookmarks == nil)
        #expect(vm.errorMessage == "No internet connection")
    }

    @Test("Go Offline and Go Online toggle the forced offline mode")
    func goOfflineAndOnlineToggleForcedOffline() {
        let (vm, factory) = createSUT()
        var forced: [Bool] = []
        let sub = factory.mockNetworkMonitor.isForcedOffline.sink { forced.append($0) }

        vm.goOffline()
        vm.goOnline()

        #expect(forced == [false, true, false])
        sub.cancel()
    }

    // MARK: - Pending changes

    @Test("The pending changes count loads on init")
    func pendingChangesCountLoadsOnInit() async {
        let factory = TestUseCaseFactory()
        factory.mockSyncPendingBookmarkChanges.pendingCountValue = 3

        let vm = BookmarksViewModel(factory)

        while vm.pendingChangesCount != 3 { await Task.yield() }
        #expect(vm.pendingChangesCount == 3)
    }

    @Test("The pending changes count refreshes when the queue changes")
    func pendingChangesCountRefreshesOnNotification() async {
        let (vm, factory) = createSUT()
        while vm.pendingChangesCount != 0 { await Task.yield() }

        factory.mockSyncPendingBookmarkChanges.pendingCountValue = 2
        NotificationCenter.default.post(name: .pendingBookmarkChangesDidChange, object: nil)

        while vm.pendingChangesCount != 2 { await Task.yield() }
        #expect(vm.pendingChangesCount == 2)
    }
}
