import Foundation
import Combine
import SwiftUI

@MainActor
@Observable
final class BookmarksViewModel {
    private let getBooksmarksUseCase: PGetBookmarksUseCase
    private let updateBookmarkUseCase: PUpdateBookmarkUseCase
    private let deleteBookmarkUseCase: PDeleteBookmarkUseCase
    private let loadCardLayoutUseCase: PLoadCardLayoutUseCase
    private let getCachedBookmarksUseCase: PGetCachedBookmarksUseCase
    private let networkMonitorUseCase: PNetworkMonitorUseCase
    private let syncPendingBookmarkChangesUseCase: PSyncPendingBookmarkChangesUseCase
    private let logger = Logger.viewModel

    var bookmarks: BookmarksPage? {
        didSet { updateKnownOrder() }
    }
    /// Order of the rows, including those that only dropped out since.
    @ObservationIgnored private var knownOrder: [String] = []
    var isLoading = false
    var isInitialLoading = true
    var errorMessage: String?
    /// A failed swipe or menu action, shown as an alert. Kept apart from `errorMessage`,
    /// which replaces the list when it fails to load.
    var actionErrorMessage: String?
    var isNetworkError = false
    var currentState: BookmarkState = .unread
    var currentType = [BookmarkType.article]
    var currentTag: String?
    var cardLayoutStyle: CardLayoutStyle = .magazine
    /// Changes queued offline (or while the server was unreachable) and not yet synced.
    var pendingChangesCount = 0

    weak var appSettings: AppSettings?

    var showTagsBookmark: Bookmark?

    var showingAddBookmarkFromShare = false
    var shareURL = ""
    var shareTitle = ""

    // Undo delete functionality
    var pendingDeletes: [String: PendingDelete] = [:] // bookmarkId -> PendingDelete

    // Prevent concurrent updates
    private var isUpdating = false
    private var needsReload = false

    private var cancellables = Set<AnyCancellable>()
    private var limit = 50
    private var offset = 0
    private var hasMoreData = true
    private var searchWorkItem: DispatchWorkItem?

    var searchQuery = "" {
        didSet {
            throttleSearch()
        }
    }

    init(_ factory: UseCaseFactory = DefaultUseCaseFactory.shared) {
        getBooksmarksUseCase = factory.makeGetBookmarksUseCase()
        updateBookmarkUseCase = factory.makeUpdateBookmarkUseCase()
        deleteBookmarkUseCase = factory.makeDeleteBookmarkUseCase()
        loadCardLayoutUseCase = factory.makeLoadCardLayoutUseCase()
        getCachedBookmarksUseCase = factory.makeGetCachedBookmarksUseCase()
        networkMonitorUseCase = factory.makeNetworkMonitorUseCase()
        syncPendingBookmarkChangesUseCase = factory.makeSyncPendingBookmarkChangesUseCase()

        setupNotificationObserver()

        Task {
            await loadCardLayout()
        }
        Task {
            await loadPendingChangesCount()
        }
    }

    private func setupNotificationObserver() {
        // Listen for card layout changes
        NotificationCenter.default
            .publisher(for: .cardLayoutChanged)
            .sink { notification in
                if let layout = notification.object as? CardLayoutStyle {
                    Task { @MainActor in
                        self.cardLayoutStyle = layout
                    }
                }
            }
            .store(in: &cancellables)

        // Listen for settings changed (including sort order)
        NotificationCenter.default
            .publisher(for: .settingsChanged)
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.refreshBookmarks()
                }
            }
            .store(in: &cancellables)

        // Refresh when a bookmark is deleted from the reading view
        NotificationCenter.default
            .publisher(for: .bookmarkDeleted)
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.refreshBookmarks()
                }
            }
            .store(in: &cancellables)

        // Edited texts go onto the loaded rows, a reload would lose the scroll position.
        NotificationCenter.default
            .publisher(for: .bookmarkTextsChanged)
            .compactMap { $0.object as? BookmarkTextsChange }
            .sink { [weak self] change in
                Task { @MainActor in
                    self?.bookmarks = self?.bookmarks?.applying(change)
                }
            }
            .store(in: &cancellables)

        // Listen for
        NotificationCenter.default
            .publisher(for: .addBookmarkFromShare)
            .sink { [weak self] notification in
                self?.handleShareNotification(notification)
            }
            .store(in: &cancellables)

        // Keeps the "N changes waiting to sync" hint current as the queue changes.
        NotificationCenter.default
            .publisher(for: .pendingBookmarkChangesDidChange)
            .sink { [weak self] _ in
                Task { @MainActor in
                    await self?.showPendingChanges()
                    await self?.loadPendingChangesCount()
                }
            }
            .store(in: &cancellables)
    }

    private func updateKnownOrder() {
        let ids = bookmarks?.bookmarks.map(\.id) ?? []
        let visible = Set(ids)
        if knownOrder.filter(visible.contains) != ids {
            knownOrder = ids
        }
    }

    /// The listed ids. The open article keeps its place even if its row is gone,
    /// e.g. after it was removed from Favorites in the reader.
    func bookmarkIds(keeping openId: String?) -> [String] {
        let visible = Set(bookmarks?.bookmarks.map(\.id) ?? [])
        return knownOrder.filter { visible.contains($0) || $0 == openId }
    }

    /// Offline or with a dead server the list can't be reloaded, so changes go onto the loaded rows.
    private func showPendingChanges() async {
        let pendingChanges = await syncPendingBookmarkChangesUseCase.pendingChanges()
        guard !pendingChanges.isEmpty, let bookmarks else { return }
        self.bookmarks = bookmarks.applying(pendingChanges).filtered(by: currentState)
    }

    private func loadPendingChangesCount() async {
        let count = await syncPendingBookmarkChangesUseCase.pendingCount()
        guard count > pendingChangesCount, appSettings?.isNetworkConnected != false else {
            pendingChangesCount = count
            return
        }
        // Online, a change is usually sent within a moment. Waiting keeps the hint from
        // flashing up and pushing the list down every time.
        try? await Task.sleep(for: .seconds(1))
        pendingChangesCount = await syncPendingBookmarkChangesUseCase.pendingCount()
    }

    private func handleShareNotification(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let url = userInfo["url"] as? String,
              !url.isEmpty else {
            return
        }

        DispatchQueue.main.async {
            self.shareURL = url
            self.shareTitle = userInfo["title"] as? String ?? ""
            self.showingAddBookmarkFromShare = true
        }
    }

    private func throttleSearch() {
        searchWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            Task {
                await self.loadBookmarks(state: self.currentState, type: self.currentType, tag: self.currentTag)
            }
        }

        searchWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    func loadBookmarks(state: BookmarkState = .unread, type: [BookmarkType] = [.article], tag: String? = nil) async {
        currentState = state
        currentType = type
        currentTag = tag

        // A load that is already running may use outdated filters, so run again once it is done.
        guard !isUpdating else {
            Logger.viewModel.debug("⏭️ Load already running - queueing a reload")
            needsReload = true
            return
        }
        isUpdating = true
        defer { isUpdating = false }

        repeat {
            needsReload = false
            await loadFirstPage()
        } while needsReload
    }

    private func loadFirstPage() async {
        let state = currentState
        let type = currentType
        let tag = currentTag

        isLoading = true
        errorMessage = nil
        offset = 0
        hasMoreData = true

        // Check if offline BEFORE making API call
        Logger.viewModel.info("🔍 Checking network status - appSettings: \(appSettings != nil), isNetworkConnected: \(appSettings?.isNetworkConnected ?? false)")
        if let appSettings, !appSettings.isNetworkConnected {
            Logger.viewModel.info("📱 Device is offline - loading cached bookmarks")
            isNetworkError = true
            errorMessage = "No internet connection"
            await loadCachedBookmarks()
            isLoading = false
            isInitialLoading = false
            return
        }

        Logger.viewModel.info("🌐 Device appears online - making API request")
        do {
            let sortToken = buildSortToken()
            logger.debug("Loading bookmarks - state: \(state.rawValue), type: \(type.map(\.rawValue)), tag: \(tag ?? "none"), search: \(searchQuery.isEmpty ? "none" : searchQuery)")
            let newBookmarks = try await getBooksmarksUseCase.execute(
                state: state,
                limit: limit,
                offset: offset,
                search: searchQuery,
                type: type,
                tag: tag,
                sort: sortToken
            )
            bookmarks = newBookmarks
            hasMoreData = newBookmarks.currentPage != newBookmarks.totalPages // check if more data is available
            isNetworkError = false
            logger.info("Successfully loaded \(newBookmarks.bookmarks.count) bookmarks")
        } catch {
            handleError(error, context: "load bookmarks (state: \(state.rawValue), type: \(type.map(\.rawValue)), tag: \(tag ?? "none"))")
            // Don't clear bookmarks on error - keep existing data visible
        }

        isLoading = false
        isInitialLoading = false
    }

    private func loadCachedBookmarks() async {
        Logger.viewModel.info("📱 loadCachedBookmarks called for state: \(currentState.displayName)")

        // Only load cached bookmarks for "Unread" tab
        // Other tabs (Archive, Starred, All) should show "offline unavailable" message
        guard currentState == .unread else {
            Logger.viewModel.info("📱 Skipping cache load for '\(currentState.displayName)' tab - only Unread is cached")
            return
        }

        do {
            Logger.viewModel.info("📱 Fetching cached bookmarks from use case...")
            let cachedBookmarks = try await getCachedBookmarksUseCase.execute()
            Logger.viewModel.info("📱 Retrieved \(cachedBookmarks.count) cached bookmarks")

            if !cachedBookmarks.isEmpty {
                // Create a BookmarksPage from cached bookmarks
                bookmarks = BookmarksPage(
                    bookmarks: cachedBookmarks,
                    currentPage: 1,
                    totalCount: cachedBookmarks.count,
                    totalPages: 1,
                    links: nil
                )
                hasMoreData = false
                Logger.viewModel.info("✅ Loaded \(cachedBookmarks.count) cached bookmarks for offline mode")
            } else {
                Logger.viewModel.warning("⚠️ No cached bookmarks found")
            }
        } catch {
            Logger.viewModel.error("Failed to load cached bookmarks: \(error.localizedDescription)")
        }
    }

    func loadCachedBookmarksFromUI() async {
        isNetworkError = true
        errorMessage = "No internet connection"
        await loadCachedBookmarks()
    }

    func loadMoreBookmarks() async {
        guard !isLoading && hasMoreData && !isUpdating else { return } // prevent multiple loads
        isUpdating = true
        await loadNextPage()
        isUpdating = false

        if needsReload {
            // The filter changed while the page above was in flight, so that page (if any)
            // was for the old filter and got discarded. Refresh from page one for the filter
            // that is current now.
            await refreshBookmarks()
        }
    }

    private func loadNextPage() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            offset += limit // inc. offset
            let sortToken = buildSortToken()
            logger.debug("Loading more bookmarks - offset: \(offset), limit: \(limit)")
            let newBookmarks = try await getBooksmarksUseCase.execute(
                state: currentState,
                limit: limit,
                offset: offset,
                search: nil,
                type: currentType,
                tag: currentTag,
                sort: sortToken
            )

            // The filter may have changed while this request was in flight. Don't apply a
            // page fetched for the old filter; loadMoreBookmarks() will trigger a full
            // first-page refresh for the new filter right after this returns.
            guard !needsReload else { return }

            bookmarks?.bookmarks.append(contentsOf: newBookmarks.bookmarks)
            hasMoreData = newBookmarks.currentPage != newBookmarks.totalPages
            logger.info("Successfully loaded \(newBookmarks.bookmarks.count) more bookmarks")
        } catch {
            handleError(error, context: "load more bookmarks (offset: \(offset), limit: \(limit))")
        }
    }

    func refreshBookmarks() async {
        await loadBookmarks(state: currentState, type: currentType, tag: currentTag)
    }

    /// Switches the app to offline mode, which also cuts off the requests still waiting.
    func goOffline() {
        networkMonitorUseCase.setForcedOffline(true)
    }

    /// Leaves offline mode. The list reloads once the app reports itself online again.
    func goOnline() {
        networkMonitorUseCase.setForcedOffline(false)
    }

    func retryLoading() async {
        errorMessage = nil
        isNetworkError = false
        await loadBookmarks(state: currentState, type: currentType, tag: currentTag)
    }

    private func buildSortToken() -> String? {
        guard let appSettings else { return nil }
        // Search usually has its own relevance sorting
        if !searchQuery.isEmpty {
            return nil
        }

        let field = appSettings.bookmarkSortField.rawValue
        let direction = appSettings.bookmarkSortDirection == .descending ? "-" : ""
        return "\(direction)\(field)"
    }

    func toggleArchive(bookmark: Bookmark) async {
        do {
            try await updateBookmarkUseCase.toggleArchive(
                bookmarkId: bookmark.id,
                isArchived: !bookmark.isArchived
            )

            await showPendingChanges()
            await loadBookmarks(state: currentState, type: currentType, tag: currentTag)
        } catch {
            logger.error("❌ Failed to change archive status: \(error.localizedDescription)")
            actionErrorMessage = NSLocalizedString(
                "Could not change the archive status. Check your connection and try again.",
                comment: "Archive error"
            )
        }
    }

    func toggleFavorite(bookmark: Bookmark) async {
        do {
            try await updateBookmarkUseCase.toggleFavorite(
                bookmarkId: bookmark.id,
                isMarked: !bookmark.isMarked
            )

            await showPendingChanges()
            await loadBookmarks(state: currentState, type: currentType, tag: currentTag)
        } catch {
            logger.error("❌ Failed to change favorite status: \(error.localizedDescription)")
            actionErrorMessage = NSLocalizedString(
                "Could not change the favorite status. Check your connection and try again.",
                comment: "Favorite error"
            )
        }
    }

    func handleSwipeAction(_ action: SwipeAction, bookmark: Bookmark) {
        switch action {
        case .archive:
            Task { await toggleArchive(bookmark: bookmark) }
        case .favorite:
            Task { await toggleFavorite(bookmark: bookmark) }
        case .delete:
            deleteBookmarkWithUndo(bookmark: bookmark)
        case .showTags:
            showTagsBookmark = bookmark
        case .openInBrowser:
            if let appSettings {
                URLUtil.open(url: bookmark.url, urlOpener: appSettings.urlOpener)
            }
        }
    }

    func resetReadProgress(bookmark: Bookmark) async {
        do {
            try await updateBookmarkUseCase.resetReadProgress(bookmarkId: bookmark.id)

            await showPendingChanges()
            await loadBookmarks(state: currentState, type: currentType, tag: currentTag)
        } catch {
            logger.error("❌ Failed to reset read progress: \(error.localizedDescription)")
            actionErrorMessage = NSLocalizedString(
                "Could not reset the reading progress. Check your connection and try again.",
                comment: "Reset progress error"
            )
        }
    }

    func deleteBookmarkWithUndo(bookmark: Bookmark) {
        // Don't remove from UI immediately - just mark as pending
        let pendingDelete = PendingDelete(bookmark: bookmark)
        pendingDeletes[bookmark.id] = pendingDelete

        // Start countdown timer for this specific delete
        startDeleteCountdown(for: bookmark.id)

        // Schedule actual delete after 3 seconds
        let deleteTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000) // 3 seconds

            // Check if not cancelled and still pending
            if !Task.isCancelled, pendingDeletes[bookmark.id] != nil {
                await executeDelete(bookmark: bookmark)
                await MainActor.run {
                    // Clean up
                    pendingDeletes[bookmark.id]?.timer?.invalidate()
                    pendingDeletes.removeValue(forKey: bookmark.id)
                }
            }
        }

        // Store the task in the pending delete
        pendingDeletes[bookmark.id]?.deleteTask = deleteTask
    }

    func undoDelete(bookmarkId: String) {
        guard let pendingDelete = pendingDeletes[bookmarkId] else { return }

        // Cancel the delete task and timer
        pendingDelete.deleteTask?.cancel()
        pendingDelete.timer?.invalidate()

        // Remove from pending deletes
        pendingDeletes.removeValue(forKey: bookmarkId)
    }

    private func startDeleteCountdown(for bookmarkId: String) {
        // Scheduled on the main run loop, so the timer fires on the main thread.
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            let isRunning = MainActor.assumeIsolated {
                self?.advanceDeleteCountdown(for: bookmarkId) ?? false
            }
            if !isRunning {
                timer.invalidate()
            }
        }

        pendingDeletes[bookmarkId]?.timer = timer
    }

    /// Returns whether the countdown should keep running.
    private func advanceDeleteCountdown(for bookmarkId: String) -> Bool {
        guard let pendingDelete = pendingDeletes[bookmarkId] else { return false }

        pendingDelete.progress += 1.0 / 30.0 // 3 seconds / 0.1 interval = 30 steps

        // Trigger UI update by modifying the dictionary
        pendingDeletes[bookmarkId] = pendingDelete

        return pendingDelete.progress < 1.0
    }

    private func executeDelete(bookmark: Bookmark) async {
        do {
            try await deleteBookmarkUseCase.execute(bookmarkId: bookmark.id)
            // If delete succeeds, remove bookmark from the list
            await MainActor.run {
                bookmarks?.bookmarks.removeAll { $0.id == bookmark.id }
            }
        } catch {
            // The row was never removed, a pending delete only overlays it, so it simply stays.
            logger.error("❌ Failed to delete bookmark: \(error.localizedDescription)")
            actionErrorMessage = NSLocalizedString(
                "Could not delete the bookmark. Check your connection and try again.",
                comment: "Bookmark delete error"
            )
        }
    }

    private func loadCardLayout() async {
        cardLayoutStyle = await loadCardLayoutUseCase.execute()
    }

    // MARK: - Error Handling Helpers

    private func formatServerErrorMessage(statusCode: Int) -> String {
        switch statusCode {
        case 401:
            return "Session expired. Please log in again."
        case 403:
            return "Access denied. Please check your permissions."
        case 404:
            return "Bookmarks endpoint not found."
        case 500...599:
            return "Server error (code: \(statusCode)). Please try again later."
        default:
            return "Server error (code: \(statusCode)). Please try again."
        }
    }

    private func handleError(_ error: Error, context: String) {
        logger.error("Failed to \(context): \(error.localizedDescription)")

        // Handle APIError cases
        if let apiError = error as? APIError {
            switch apiError {
            case .invalidURL:
                errorMessage = "Invalid server URL. Please check your settings."
                logger.error("Invalid URL error - endpoint may be missing or malformed")
            case .invalidResponse:
                errorMessage = "Server returned invalid data. Please try again."
                logger.error("Invalid response error - server data may be corrupted")
            case .endpointNotAvailable:
                errorMessage = apiError.localizedDescription
                logger.error("Endpoint not available on this server version")
            case .serverError(let statusCode):
                errorMessage = formatServerErrorMessage(statusCode: statusCode)
                logger.error("Server error with status code: \(statusCode)")
            case .serverErrorWithMessage(statusCode: let statusCode, message: let message):
                errorMessage = message.isEmpty ? formatServerErrorMessage(statusCode: statusCode) : message
                logger.error("Server error with status code: \(statusCode), and message: \(message)")
            }
            isNetworkError = false
        } else if let urlError = error as? URLError {
            // Handle network-level errors
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost:
                isNetworkError = true
                errorMessage = "No internet connection"
                logger.error("Network connection error: \(urlError.localizedDescription)")
            default:
                isNetworkError = false
                errorMessage = "Network error: \(urlError.localizedDescription)"
                logger.error("URLError: \(urlError.localizedDescription)")
            }
        } else {
            // Fallback for unknown errors
            isNetworkError = false
            errorMessage = "Error loading bookmarks: \(error.localizedDescription)"
            logger.error("Unknown error type: \(type(of: error)) - \(error.localizedDescription)")
        }
    }
}

final class PendingDelete: Identifiable {
    let id = UUID()
    let bookmark: Bookmark
    var progress = 0.0
    var timer: Timer?
    var deleteTask: Task<Void, Never>?

    init(bookmark: Bookmark) {
        self.bookmark = bookmark
    }
}
