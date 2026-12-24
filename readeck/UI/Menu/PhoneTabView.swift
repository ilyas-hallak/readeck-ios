//
//  PhoneTabView.swift
//  readeck
//
//  Created by Ilyas Hallak on 01.07.25.
//

import SwiftUI

struct PhoneTabView: View {
    private let mainTabs: [SidebarTab] = [.all, .unread, .favorite, .archived]
    private let moreTabs: [SidebarTab] = [.article, .videos, .pictures, .tags, .settings]

    @State private var selectedTab: SidebarTab = .unread
    @State private var offlineBookmarksViewModel = OfflineBookmarksViewModel()
    @State private var isPlayerDismissed = false
    @State private var speechPlayerViewModel = SpeechPlayerViewModel()
    @State private var isPlayerSheetPresented = false

    // Navigation paths for each tab
    @State private var allPath = NavigationPath()
    @State private var unreadPath = NavigationPath()
    @State private var favoritePath = NavigationPath()
    @State private var archivedPath = NavigationPath()
    @State private var morePath = NavigationPath()

    // Search functionality
    @State private var searchViewModel = SearchBookmarksViewModel()
    @FocusState private var searchFieldIsFocused: Bool
    @State private var isSearchPresented = false
    @State private var didCancelSearch = false

    @Environment(AppSettings.self) private var appSettings

    private var cardLayoutStyle: CardLayoutStyle {
        appSettings.settings?.cardLayoutStyle ?? .compact
    }

    private var offlineBookmarksBadgeCount: Int {
        offlineBookmarksViewModel.state.localBookmarkCount > 0 ? offlineBookmarksViewModel.state.localBookmarkCount : 0
    }

    /// List surface color; pure black while the OLED theme is active.
    private var listBackground: Color {
        Color(R.color.bookmark_list_bg).oledBlack(appSettings.theme.isOLED)
    }

    var body: some View {
        Group {
            if #available(iOS 26.1, *) {
                tabViewContent
                    .tabViewBottomAccessory(isEnabled: appSettings.enableTTS && speechPlayerViewModel.hasItems && !isPlayerDismissed) {
                        MiniPlayerView(
                            viewModel: speechPlayerViewModel,
                            onTap: {
                                isPlayerSheetPresented = true
                            },
                            onClose: {
                                // Closing the player ends playback; hiding it while the
                                // voice keeps reading leaves no way to stop it.
                                speechPlayerViewModel.stop()
                                isPlayerDismissed = true
                            }
                        )
                    }
            } else {
                GlobalPlayerContainerView(viewModel: speechPlayerViewModel, isPlayerDismissed: $isPlayerDismissed) {
                    tabViewContent
                }
            }
        }
        .sheet(isPresented: $isPlayerSheetPresented) {
            PlayerSheetView(viewModel: speechPlayerViewModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .task {
            await speechPlayerViewModel.setup()
        }
        .onChange(of: speechPlayerViewModel.queueCount) { oldCount, newCount in
            if newCount > oldCount {
                isPlayerDismissed = false
            }
        }
    }

    @ViewBuilder
    private var tabViewContent: some View {
        TabView(selection: $selectedTab) {
            Tab(value: SidebarTab.all) {
                NavigationStack(path: $allPath) {
                    tabView(for: .all)
                }
            } label: {
                Label(SidebarTab.all.label, systemImage: SidebarTab.all.systemImage)
            }
            .accessibilityIdentifier(AccessibilityID.Bookmarks.tab(.all))

            Tab(value: SidebarTab.unread) {
                NavigationStack(path: $unreadPath) {
                    tabView(for: .unread)
                }
            } label: {
                Label(SidebarTab.unread.label, systemImage: SidebarTab.unread.systemImage)
            }
            .accessibilityIdentifier(AccessibilityID.Bookmarks.tab(.unread))

            Tab(value: SidebarTab.favorite) {
                NavigationStack(path: $favoritePath) {
                    tabView(for: .favorite)
                }
            } label: {
                Label(SidebarTab.favorite.label, systemImage: SidebarTab.favorite.systemImage)
            }
            .accessibilityIdentifier(AccessibilityID.Bookmarks.tab(.favorite))

            Tab(value: SidebarTab.archived) {
                NavigationStack(path: $archivedPath) {
                    tabView(for: .archived)
                }
            } label: {
                Label(SidebarTab.archived.label, systemImage: SidebarTab.archived.systemImage)
            }
            .accessibilityIdentifier(AccessibilityID.Bookmarks.tab(.archived))

            // iOS 26+: Dedicated search tab with role
            if #available(iOS 26, *) {
                Tab("Search", systemImage: SidebarTab.search.systemImage, value: SidebarTab.search, role: .search) {
                    NavigationStack {
                        VStack(spacing: 0) {
                            moreTabContent
                                .searchActionPresentations(searchViewModel)
                            moreTabsFooter
                        }
                        .searchable(text: $searchViewModel.searchQuery, isPresented: searchPresentedBinding, prompt: "Search bookmarks...")
                    }
                }
                .badge(offlineBookmarksBadgeCount)
                .accessibilityIdentifier(AccessibilityID.Bookmarks.tab(.search))
            } else {
                Tab(value: SidebarTab.settings) {
                    NavigationStack(path: $morePath) {
                        VStack(spacing: 0) {
                            // Classic search bar for iOS 18
                            HStack {
                                Image(systemName: "magnifyingglass")
                                    .foregroundColor(.gray)
                                TextField("Search...", text: $searchViewModel.searchQuery)
                                    .focused($searchFieldIsFocused)
                                    .textFieldStyle(PlainTextFieldStyle())
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                                if !searchViewModel.searchQuery.isEmpty {
                                    Button(action: {
                                        searchViewModel.searchQuery = ""
                                        searchFieldIsFocused = true
                                    }) {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundColor(.gray)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(10)
                            .background(Color(.systemGray6))
                            .cornerRadius(12)
                            .padding([.horizontal, .top])

                            moreTabContent
                                .searchActionPresentations(searchViewModel)
                            moreTabsFooter
                        }
                        .navigationTitle("More")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .badge(offlineBookmarksBadgeCount)
            }
        }
        .tabBarMinimizeBehaviorIfAvailable()
        .accentColor(.accentColor)
        .searchBehaviorIfAvailable()
        .onChange(of: selectedTab) { oldTab, newTab in
            stayInSearchTabAfterCancel(from: oldTab, to: newTab)
        }
        // Relies on SwiftUI running the selectedTab handler before this one, which
        // the docs don't promise. If that ever flips, cancel just falls back to
        // switching tabs again, it can never trap the user in the search tab.
        .onChange(of: isSearchPresented) {
            didCancelSearch = false
        }
    }

    /// Notes when the system closes search, so a tab change in the same update
    /// can be told apart from the user picking another tab.
    private var searchPresentedBinding: Binding<Bool> {
        Binding(
            get: { isSearchPresented },
            set: { isPresented in
                if isSearchPresented && !isPresented {
                    didCancelSearch = true
                }
                isSearchPresented = isPresented
            }
        )
    }

    /// With .searchTabSelection on iOS 27, the cancel button also switches back to
    /// the previous tab. Cancel should only close search.
    private func stayInSearchTabAfterCancel(from oldTab: SidebarTab, to newTab: SidebarTab) {
        guard oldTab == .search, newTab != .search, didCancelSearch else { return }
        didCancelSearch = false
        selectedTab = .search
    }

    // MARK: - Tab Content

    @ViewBuilder
    private var moreTabContent: some View {
        if searchViewModel.searchQuery.isEmpty {
            moreTabsList
        } else {
            searchResultsView
        }
    }

    @ViewBuilder
    private var searchResultsView: some View {
        if searchViewModel.isLoading {
            ProgressView("Searching...")
                .padding()
        } else if let error = searchViewModel.errorMessage {
            Text(error)
                .foregroundColor(.red)
                .padding()
        } else if let bookmarks = searchViewModel.bookmarks?.bookmarks, !bookmarks.isEmpty {
            List(bookmarks) { bookmark in
                ZStack {
                    // Hidden NavigationLink to remove disclosure indicator
                    NavigationLink {
                        ArticleReaderRouter(bookmarkId: bookmark.id)
                    } label: {
                        EmptyView()
                    }
                    .opacity(0)
                    .disabled(searchViewModel.pendingDeletes[bookmark.id] != nil)

                    BookmarkCardView(
                        bookmark: bookmark,
                        currentState: .all,
                        layout: cardLayoutStyle,
                        pendingDelete: searchViewModel.pendingDeletes[bookmark.id],
                        swipeActionConfig: appSettings.swipeActionConfig,
                        onSwipeAction: { action, bookmark in
                            searchViewModel.handleSwipeAction(action, bookmark: bookmark, urlOpener: appSettings.urlOpener)
                        },
                        onUndoDelete: { searchViewModel.undoDelete(bookmarkId: $0) },
                        onPlayNext: appSettings.enableTTS ? { bookmark in
                            SpeechQueue.shared.insertAfterCurrent(bookmark.toSpeechQueueItem())
                        } : nil
                    )
                    .contentShape(Rectangle())
                }
                .listRowInsets(EdgeInsets(
                    top: cardLayoutStyle == .compact ? 8 : 12,
                    leading: 16,
                    bottom: cardLayoutStyle == .compact ? 8 : 12,
                    trailing: 16
                ))
                .listRowSeparator(.hidden)
                .listRowBackground(listBackground)
            }
            .scrollContentBackground(.hidden)
            .background(listBackground)
            .listStyle(.plain)
        } else if searchViewModel.searchQuery.isEmpty == false {
            ContentUnavailableView("No results", systemImage: "magnifyingglass", description: Text("No bookmarks found."))
                .padding()
        }
    }

    @ViewBuilder
    private var moreTabsList: some View {
        List {
            ForEach(moreTabs, id: \.self) { tab in
                NavigationLink {
                    tabView(for: tab)
                        .navigationTitle(tab.label)
                        .navigationBarTitleDisplayMode(.large)
                } label: {
                    Label(tab.label, systemImage: tab.systemImage)
                }
                .accessibilityIdentifier(AccessibilityID.More.row(tab))
                .listRowBackground(listBackground)
            }

            if case .idle = offlineBookmarksViewModel.state {
                // Don't show anything for idle state
            } else {
                Section {
                    VStack {
                        LocalBookmarksSyncView(state: offlineBookmarksViewModel.state) {
                            await offlineBookmarksViewModel.syncOfflineBookmarks()
                        }
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
        }
        .navigationTitle("More")
        .scrollContentBackground(.hidden)
        .background(listBackground)
    }

    @ViewBuilder
    private var moreTabsFooter: some View {
        if appSettings.enableTTS && isPlayerDismissed {
            PlayerQueueResumeButton(
                hasItems: speechPlayerViewModel.hasItems,
                currentTitle: speechPlayerViewModel.currentItem?.title,
                queueCount: speechPlayerViewModel.queueCount
            ) {
                isPlayerDismissed = false
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder
    private func tabView(for tab: SidebarTab) -> some View {
        switch tab {
        case .all:
            BookmarksView(state: .all, type: [.article, .video, .photo], selectedBookmark: .constant(nil))
        case .unread:
            BookmarksView(state: .unread, type: [.article, .video, .photo], selectedBookmark: .constant(nil))
        case .favorite:
            BookmarksView(state: .favorite, type: [.article, .video, .photo], selectedBookmark: .constant(nil))
        case .archived:
            BookmarksView(state: .archived, type: [.article, .video, .photo], selectedBookmark: .constant(nil))
        case .search:
            EmptyView() // search is directly implemented
        case .settings:
            SettingsView()
        case .article:
            BookmarksView(state: .all, type: [.article], selectedBookmark: .constant(nil))
        case .videos:
            BookmarksView(state: .all, type: [.video], selectedBookmark: .constant(nil))
        case .pictures:
            BookmarksView(state: .all, type: [.photo], selectedBookmark: .constant(nil))
        case .tags:
            LabelsView(selectedTag: .constant(nil))
        }
    }
}

// MARK: - View Extension for OS Specific Tab and Search Behavior
extension View {
    @ViewBuilder
    func searchBehaviorIfAvailable() -> some View {
        if #available(iOS 27, *) {
            // Since the iOS 27 SDK, the search tab only stays a separate button with
            // the search field at the bottom when selecting it activates search.
            self
                .searchToolbarBehavior(.minimize)
                .tabViewSearchActivation(.searchTabSelection)
        } else if #available(iOS 26, *) {
            self
                .searchToolbarBehavior(.minimize)
        } else {
            self
        }
    }

    @ViewBuilder
    func tabBarMinimizeBehaviorIfAvailable() -> some View {
        if #available(iOS 26.0, *) {
            self
                .tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
    }
}
