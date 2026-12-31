import Combine
import Foundation
import SwiftUI

struct BookmarksView: View {
    // MARK: States

    @State private var viewModel = BookmarksViewModel()
    @State private var showingAddBookmark = false
    @State private var bookmarkIdToEdit: String?
    @State private var selectedBookmarkId: String?
    @State private var showingAddBookmarkFromShare = false
    @State private var shareURL = ""
    @State private var shareTitle = ""
    @State private var slowLoading = SlowLoadingMonitor()

    let state: BookmarkState
    let type: [BookmarkType]
    @Binding var selectedBookmark: Bookmark?
    @Environment(AppSettings.self) private var appSettings
    let tag: String?

    // MARK: Environments

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    // MARK: Initializer

    init(state: BookmarkState, type: [BookmarkType], selectedBookmark: Binding<Bookmark?>, tag: String? = nil) {
        self.state = state
        self.type = type
        self._selectedBookmark = selectedBookmark
        self.tag = tag
    }

    // MARK: After-archive / after-delete behaviour

    /// Reacts to the currently-open article being archived or deleted, following
    /// the user's "After Archiving" preference:
    /// `.stay` keeps the article open, `.nextArticle` advances the reader to the
    /// next item in the list, `.returnToList` dismisses the reader.
    ///
    /// When the article was *deleted* it no longer exists, so `.stay` and the
    /// "unknown position" case fall back to closing the reader instead of sitting
    /// on a gone article. For `.nextArticle` deletions the reader defers its own
    /// dismissal to us, so this is the sole driver of the post-delete navigation.
    private func handleReaderMutation(of mutatedId: String, wasDeleted: Bool) {
        switch appSettings.archiveAdvanceMode {
        case .stay:
            if wasDeleted { clearReaderSelection() }
        case .returnToList:
            clearReaderSelection()
        case .nextArticle:
            let openId = UIDevice.isPhone ? selectedBookmarkId : selectedBookmark?.id
            let ids = viewModel.bookmarkIds(keeping: openId == mutatedId ? openId : nil)
            switch nextSelection(after: mutatedId, in: ids) {
            case .next(let nextId):
                if UIDevice.isPhone {
                    selectedBookmarkId = nextId
                } else {
                    selectedBookmark = viewModel.bookmarks?.bookmarks.first { $0.id == nextId }
                }
            case .clear:
                // Last article — dismiss the reader / clear the detail column.
                clearReaderSelection()
            case .noop:
                // Position unknown (e.g. not in the current list): only close on delete.
                if wasDeleted { clearReaderSelection() }
            }
        }
    }

    private func clearReaderSelection() {
        if UIDevice.isPhone {
            selectedBookmarkId = nil
        } else {
            selectedBookmark = nil
        }
    }

    /// List surface color; pure black while the OLED theme is active.
    private var listBackground: Color {
        Color(R.color.bookmark_list_bg).oledBlack(appSettings.theme.isOLED)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                connectionBanner

                // Main content
                if viewModel.isInitialLoading && (viewModel.bookmarks?.bookmarks.isEmpty != false) {
                    skeletonLoadingView
                } else if shouldShowCenteredState {
                    centeredStateView
                } else {
                    bookmarksList
                }
            }

            // FAB Button - only show for "Unread" and when not in error/loading state
            if (state == .unread || state == .all) && !shouldShowCenteredState && !viewModel.isInitialLoading {
                fabButton
            }
        }
        .navigationDestination(
            item: Binding<String?>(
                get: { selectedBookmarkId },
                set: { selectedBookmarkId = $0 }
            )
        ) { bookmarkId in
            ArticleReaderRouter(bookmarkId: bookmarkId)
                .toolbar(.hidden, for: .tabBar)
        }
        .actionErrorAlert($viewModel.actionErrorMessage)
        .sheet(item: $viewModel.showTagsBookmark) { bookmark in
            BookmarkLabelsView(bookmarkId: bookmark.id, initialLabels: bookmark.labels)
        }
        .sheet(item: $bookmarkIdToEdit) { bookmarkId in
            EditBookmarkView(bookmarkId: bookmarkId)
        }
        .sheet(isPresented: $showingAddBookmark) {
            AddBookmarkView(prefilledURL: shareURL, prefilledTitle: shareTitle)
        }
        .sheet(
            isPresented: $viewModel.showingAddBookmarkFromShare
        ) {
            AddBookmarkView(prefilledURL: shareURL, prefilledTitle: shareTitle)
        }
        .task {
            // Set appSettings reference
            viewModel.appSettings = appSettings

            // Wait briefly for initial network status to be set.
            // readeckApp binds the network publisher to appSettings in its own onAppear,
            // and that subscription's first value is delivered via receive(on: .main), i.e.
            // asynchronously. This task can start before that delivery lands, so give it a
            // moment, otherwise a device that's actually offline briefly reads as connected.
            try? await Task.sleep(nanoseconds: 50_000_000) // 50ms

            Logger.ui.info("📲 BookmarksView.task - Loading bookmarks, isNetworkConnected: \(appSettings.isNetworkConnected)")
            await viewModel.loadBookmarks(state: state, type: type, tag: tag)
        }
        .onReceive(NotificationCenter.default.publisher(for: .bookmarkArchived)) { notification in
            if let id = notification.userInfo?["id"] as? String {
                handleReaderMutation(of: id, wasDeleted: false)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .bookmarkDeleted)) { notification in
            if let id = notification.userInfo?["id"] as? String {
                handleReaderMutation(of: id, wasDeleted: true)
            }
        }
        .onChange(of: viewModel.showTagsBookmark) { oldValue, newValue in
            // Refresh bookmarks when tags sheet is dismissed (labels may have changed)
            if oldValue != nil && newValue == nil {
                Task {
                    await viewModel.refreshBookmarks()
                }
            }
        }
        .onChange(of: showingAddBookmark) { oldValue, newValue in
            // Refresh bookmarks when sheet is dismissed
            if oldValue && !newValue {
                Task {
                    // Wait a bit for the server to process the new bookmark
                    try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second

                    await viewModel.refreshBookmarks()
                }
            }
        }
        .onChange(of: viewModel.isLoading, initial: true) { _, isLoading in
            slowLoading.update(isLoading: isLoading)
        }
        .onChange(of: appSettings.isNetworkConnected) { oldValue, newValue in
            // Network status changed
            if !newValue && oldValue {
                // Lost network connection - load cached bookmarks
                Task {
                    await viewModel.loadCachedBookmarksFromUI()
                }
            } else if newValue && !oldValue {
                // Regained network connection - refresh from server
                Task {
                    await viewModel.refreshBookmarks()
                }
            }
        }
    }

    // MARK: - Computed Properties

    private var shouldShowCenteredState: Bool {
        let isEmpty = viewModel.bookmarks?.bookmarks.isEmpty == true
        let hasError = viewModel.errorMessage != nil
        let isOfflineNonUnread = !appSettings.isNetworkConnected && state != .unread

        // Show centered state when:
        // 1. Empty AND has error, OR
        // 2. Offline mode in non-Unread tabs (Archive/Starred/All)
        return (isEmpty && hasError) || isOfflineNonUnread
    }

    // MARK: - View Components

    @ViewBuilder
    private var centeredStateView: some View {
        VStack(spacing: 20) {
            Spacer()

            if !appSettings.isNetworkConnected && state != .unread {
                offlineUnavailableView
            } else if viewModel.isLoading {
                loadingView
            } else if let errorMessage = viewModel.errorMessage {
                errorView(message: errorMessage)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(listBackground)
    }

    @ViewBuilder
    private var loadingView: some View {
        VStack(spacing: 16) {
            ProgressView()
                .scaleEffect(1.3)
                .tint(.accentColor)

            VStack(spacing: 8) {
                Text("Loading \(state.displayName)")
                    .font(.headline)
                    .foregroundColor(.primary)

                Text("Please wait while we fetch your bookmarks...")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 40)
    }

    @ViewBuilder
    private var offlineUnavailableView: some View {
        VStack(spacing: 20) {
            // Icon stack
            ZStack {
                Image(systemName: "cloud.slash")
                    .font(.system(size: 48))
                    .foregroundColor(.secondary.opacity(0.3))
                    .offset(x: -8, y: 8)

                Image(systemName: "wifi.slash")
                    .font(.system(size: 48))
                    .foregroundColor(.orange)
            }

            VStack(spacing: 8) {
                Text("Offline Mode")
                    .font(.title2)
                    .fontWeight(.semibold)
                    .foregroundColor(.primary)

                Text("\(state.displayName) Not Available")
                    .font(.headline)
                    .foregroundColor(.secondary)

                Text("Only unread articles are cached for offline reading")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }

            // Hint to switch to Unread tab
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.left")
                        .font(.caption)
                    Text("Switch to Unread to view cached articles")
                        .font(.caption)
                }
                .foregroundColor(.accentColor)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.1))
                .clipShape(Capsule())
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, 40)
    }

    @ViewBuilder
    private func errorView(message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: viewModel.isNetworkError ? "wifi.slash" : "exclamationmark.triangle.fill")
                .font(.system(size: 48))
                .foregroundColor(.orange)

            VStack(spacing: 8) {
                Text(viewModel.isNetworkError ? "No internet connection" : "Unable to load bookmarks")
                    .font(.headline)
                    .foregroundColor(.primary)

                Text(viewModel.isNetworkError ? "Please check your internet connection and try again" : message)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button("Try Again") {
                Task {
                    await viewModel.retryLoading()
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.horizontal, 40)
    }

    @ViewBuilder
    private var bookmarksList: some View {
        List {
            ForEach(viewModel.bookmarks?.bookmarks ?? [], id: \.id) { bookmark in
                Button(action: {
                    // Don't navigate to detail if bookmark is pending deletion
                    if viewModel.pendingDeletes[bookmark.id] != nil {
                        return
                    }

                    if UIDevice.isPhone {
                        selectedBookmarkId = bookmark.id
                    } else {
                        if selectedBookmark?.id == bookmark.id {
                            selectedBookmark = nil
                            DispatchQueue.main.async {
                                selectedBookmark = bookmark
                            }
                        } else {
                            selectedBookmark = bookmark
                        }
                    }
                }) {
                    BookmarkCardView(
                        bookmark: bookmark,
                        currentState: state,
                        layout: viewModel.cardLayoutStyle,
                        pendingDelete: viewModel.pendingDeletes[bookmark.id],
                        swipeActionConfig: appSettings.swipeActionConfig,
                        onSwipeAction: { action, bookmark in
                            viewModel.handleSwipeAction(action, bookmark: bookmark)
                        },
                        onUndoDelete: { bookmarkId in
                            viewModel.undoDelete(bookmarkId: bookmarkId)
                        },
                        onPlayNext: appSettings.enableTTS ? { bookmark in
                            SpeechQueue.shared.insertAfterCurrent(bookmark.toSpeechQueueItem())
                        } : nil
                    )
                    .onAppear {
                        if bookmark.id == viewModel.bookmarks?.bookmarks.last?.id {
                            Task {
                                await viewModel.loadMoreBookmarks()
                            }
                        }
                    }
                }
                .buttonStyle(PlainButtonStyle())
                .accessibilityIdentifier(AccessibilityID.Bookmarks.row(bookmark.id))
                .contextMenu {
                    EditBookmarkButton(isOnline: appSettings.isNetworkConnected) {
                        bookmarkIdToEdit = bookmark.id
                    }
                    if bookmark.readProgress > 0 {
                        Button(role: .destructive) {
                            Task {
                                await viewModel.resetReadProgress(bookmark: bookmark)
                            }
                        } label: {
                            Label("Reset progress", systemImage: "arrow.counterclockwise")
                        }
                    }
                }
                .listRowInsets(EdgeInsets(
                    top: viewModel.cardLayoutStyle == .compact ? 8 : 12,
                    leading: 16,
                    bottom: viewModel.cardLayoutStyle == .compact ? 8 : 12,
                    trailing: 16
                ))
                .listRowSeparator(.hidden)
                .listRowBackground(listBackground)
            }

            // Show loading indicator for pagination
            if viewModel.isLoading && !(viewModel.bookmarks?.bookmarks.isEmpty == true) {
                HStack {
                    Spacer()
                    ProgressView()
                        .scaleEffect(0.8)
                    Spacer()
                }
                .listRowBackground(listBackground)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.Bookmarks.list)
        .background(listBackground)
        .scrollContentBackground(.hidden)
        .refreshable {
            await viewModel.refreshBookmarks()
        }
        .overlay {
            if viewModel.bookmarks?.bookmarks.isEmpty == true && !viewModel.isLoading && viewModel.errorMessage == nil {
                ContentUnavailableView(
                    "No bookmarks",
                    systemImage: "bookmark",
                    description: Text(
                        "No bookmarks found in \(state.displayName.lowercased())."
                    )
                )
            }
        }
    }

    @ViewBuilder
    private var skeletonLoadingView: some View {
        ScrollView {
            SkeletonLoadingView(layout: viewModel.cardLayoutStyle)
                .padding(
                    EdgeInsets(
                        top: viewModel.cardLayoutStyle == .compact ? 8 : 12,
                        leading: 16,
                        bottom: viewModel.cardLayoutStyle == .compact ? 8 : 12,
                        trailing: 16
                    )
                )
        }
        .background(listBackground)
        .refreshable {
            await viewModel.refreshBookmarks()
        }
    }

    @ViewBuilder
    private var connectionBanner: some View {
        VStack(spacing: 0) {
            if appSettings.isServerBackOnline {
                ConnectionBanner(systemImage: "wifi", message: "You're back online.", actionTitle: "Go Online") {
                    viewModel.goOnline()
                }
            } else if !appSettings.isNetworkConnected, viewModel.bookmarks?.bookmarks.isEmpty == false {
                ConnectionBanner(systemImage: "wifi.slash", message: "Offline mode, showing cached articles.")
            } else if slowLoading.isSlow {
                ConnectionBanner(
                    systemImage: "wifi.exclamationmark",
                    message: "Your connection seems very slow or offline.",
                    actionTitle: "Go Offline"
                ) {
                    viewModel.goOffline()
                }
            }

            // Subtle, global: no per-article marker, just a count of what's still queued.
            if viewModel.pendingChangesCount > 0 {
                ConnectionBanner(
                    systemImage: "arrow.triangle.2.circlepath",
                    message: viewModel.pendingChangesCount == 1
                        ? "1 change waiting to sync"
                        : "\(viewModel.pendingChangesCount) changes waiting to sync"
                )
            }
        }
    }

    @ViewBuilder
    private var fabButton: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()

                Button(action: {
                    showingAddBookmark = true
                }) {
                    Image(systemName: "plus")
                        .font(.title2)
                        .fontWeight(.semibold)
                        .foregroundColor(.white)
                        .frame(width: 56, height: 56)
                        .background(Color.accentColor)
                        .clipShape(Circle())
                        .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 3)
                }
                .accessibilityIdentifier(AccessibilityID.Bookmarks.addButton)
                .padding(.trailing, 20)
                .padding(.bottom, 20)
            }
        }
    }
}
