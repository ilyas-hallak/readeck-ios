import Foundation
import Testing
@testable import readeck

@Suite("SearchBookmarksViewModel Tests")
@MainActor
struct SearchBookmarksViewModelTests {
    private func makeSUTWithResults() async -> (SearchBookmarksViewModel, TestUseCaseFactory) {
        let factory = TestUseCaseFactory()
        let vm = SearchBookmarksViewModel(factory)
        vm.searchQuery = "title"
        await vm.search()
        return (vm, factory)
    }

    @Test("Swiping delete keeps the row for the undo time instead of doing nothing")
    func deleteIsPendingUntilUndo() async {
        let (vm, factory) = await makeSUTWithResults()

        vm.handleSwipeAction(.delete, bookmark: .mock, urlOpener: .inAppBrowser)

        #expect(vm.pendingDeletes[Bookmark.mock.id] != nil)
        #expect(vm.bookmarks?.bookmarks.count == 1)

        vm.undoDelete(bookmarkId: Bookmark.mock.id)

        #expect(vm.pendingDeletes.isEmpty)
        #expect(!factory.mockDeleteBookmark.deleteCalled)
    }

    @Test("A delete still runs after the search was left")
    func deleteRunsAfterLeavingSearch() async throws {
        let (vm, factory) = await makeSUTWithResults()

        vm.handleSwipeAction(.delete, bookmark: .mock, urlOpener: .inAppBrowser)
        vm.searchQuery = ""
        await vm.search()
        #expect(vm.bookmarks == nil)

        let deadline = ContinuousClock.now + .seconds(10)
        while !vm.pendingDeletes.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }

        #expect(factory.mockDeleteBookmark.lastDeletedId == Bookmark.mock.id)
        #expect(vm.pendingDeletes.isEmpty)
    }

    @Test("A deleted bookmark leaves the results")
    func deletedBookmarkLeavesResults() async {
        let (vm, _) = await makeSUTWithResults()

        await vm.delete(.mock)

        #expect(vm.bookmarks?.bookmarks.isEmpty == true)
        #expect(vm.actionErrorMessage == nil)
    }

    @Test("A failed delete keeps the results and reports the error")
    func failedDeleteKeepsResults() async {
        let (vm, factory) = await makeSUTWithResults()
        factory.mockDeleteBookmark.result = .failure(URLError(.timedOut))

        await vm.delete(.mock)

        #expect(vm.bookmarks?.bookmarks.count == 1)
        #expect(vm.actionErrorMessage != nil)
        #expect(vm.errorMessage == nil)
    }

    @Test("Archive and favorite reach the server and refresh the results")
    func togglesRefreshResults() async {
        let (vm, factory) = await makeSUTWithResults()
        let searches = factory.mockSearchBookmarks.executeCallCount

        await vm.toggleArchive(bookmark: .mock)
        await vm.toggleFavorite(bookmark: .mock)

        #expect(factory.mockUpdateBookmark.toggleArchiveCalled)
        #expect(factory.mockUpdateBookmark.toggleFavoriteCalled)
        #expect(factory.mockSearchBookmarks.executeCallCount == searches + 2)
    }

    @Test("An archived or favorited row changes even if the results can't be loaded again")
    func togglesShowWithoutRefresh() async {
        let (vm, factory) = await makeSUTWithResults()
        factory.mockSearchBookmarks.result = .failure(URLError(.notConnectedToInternet))

        await vm.toggleArchive(bookmark: .mock)
        await vm.toggleFavorite(bookmark: .mock)

        #expect(vm.bookmarks?.bookmarks.first?.isArchived == !Bookmark.mock.isArchived)
        #expect(vm.bookmarks?.bookmarks.first?.isMarked == !Bookmark.mock.isMarked)
    }

    @Test("Undo comes too late once the delete was sent, so it must not cut the request off")
    func undoDoesNotInterruptRunningDelete() async throws {
        let queue = PendingDeletionQueue()
        var isRunning = false
        var wasCancelled: [Bool] = []

        queue.schedule(.mock) { _ in
            isRunning = true
            try? await Task.sleep(for: .milliseconds(300))
            wasCancelled.append(Task.isCancelled)
        }
        try await waitUntil { isRunning }
        queue.undo(bookmarkId: Bookmark.mock.id)
        try await waitUntil { !wasCancelled.isEmpty }

        #expect(wasCancelled == [false])
        try await waitUntil { queue.items.isEmpty }
        #expect(queue.items.isEmpty)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
