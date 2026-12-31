import SwiftUI
import SafariServices
import TipKit

@available(iOS 26.0, *)
struct ArticleReaderView: View {
    let bookmarkId: String
    @Binding var showingFontSettings: Bool

    // MARK: - States

    @State private var viewModel: BookmarkDetailViewModel
    @State private var webViewHeight: Double = 300
    @State private var showingLabelsSheet = false
    @State private var showingEditSheet = false
    @State private var showingAnnotationsSheet = false
    @State private var highlightToRemove: String?
    @State private var progressModel = ReadingProgressModel()
    @State private var showFloatingActions = false
    @State private var showJumpToProgressButton = false
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @State private var showingImageViewer = false
    @State private var showingDeleteConfirmation = false
    @State private var showingArchiveConfirmation = false
    @State private var showingShareSheet = false
    @State private var isToolbarVisible = true
    @State private var topBarInset: Double = 0
    @State private var scrollPause = ScrollPauseModel()
    @State private var scrollTrackerBox = ScrollTrackerBox()

    // MARK: - Envs

    @Environment(AppSettings.self) private var appSettings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.undoManager) private var undoManager

    private let headerHeight: Double = 360
    private let readerSwitchTip = ReaderSwitchTip()

    init(
        bookmarkId: String,
        showingFontSettings: Binding<Bool>,
        viewModel: BookmarkDetailViewModel = BookmarkDetailViewModel()
    ) {
        self.bookmarkId = bookmarkId
        self._showingFontSettings = showingFontSettings
        self.viewModel = viewModel
    }

    var body: some View {
        mainView
            .background(readerTheme.backgroundColor.ignoresSafeArea())
            .overlay {
                if viewModel.isExportingPDF {
                    PDFExportProgressOverlay()
                }
            }
    }

    private var mainView: some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                toolbarContent
            }
            // Local to this screen on purpose: OLEDTheme.swift owns the global
            // UINavigationBar appearance proxy, and a second writer would leave the
            // bookmark list tinted after leaving the reader.
            .toolbarBackground(readerTheme.backgroundColor, for: .navigationBar)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbarColorScheme(readerTheme.colorScheme, for: .navigationBar)
            .navigationBarFaded(!isToolbarVisible)
            .sheet(isPresented: $showingEditSheet) {
                EditBookmarkView(bookmarkId: bookmarkId)
            }
            .sheet(isPresented: $showingLabelsSheet) {
                BookmarkLabelsView(bookmarkId: bookmarkId, initialLabels: viewModel.bookmarkDetail.labels)
            }
            .sheet(isPresented: $showingAnnotationsSheet) {
                AnnotationsListView(
                    bookmarkId: bookmarkId,
                    onAnnotationTap: { annotationId in
                        viewModel.selectedAnnotationId = annotationId
                    },
                    onAnnotationDeleted: { annotationId in
                        viewModel.annotationWasDeleted(id: annotationId, bookmarkId: bookmarkId)
                    }
                )
            }
            .highlightRemovalDialog(annotationId: $highlightToRemove, bookmarkId: bookmarkId, viewModel: viewModel)
            .actionErrorAlert($viewModel.actionErrorMessage)
            .sheet(isPresented: $showingImageViewer) {
                ImageViewerView(imageUrl: viewModel.bookmarkDetail.imageUrl)
            }
            .articleSharing(
                isPresented: $showingShareSheet,
                viewModel: viewModel,
                isOnline: appSettings.isNetworkConnected
            )
            .alert(
                "Delete this bookmark?".localized,
                isPresented: $showingDeleteConfirmation
            ) {
                Button("Cancel".localized, role: .cancel) {}
                Button("Delete".localized, role: .destructive) {
                    Task {
                        let success = await viewModel.deleteBookmark(id: bookmarkId)
                        if success {
                            // In "next article" mode the bookmarks list drives navigation
                            // to the following item; dismissing here would pop to the list.
                            if appSettings.archiveAdvanceMode != .nextArticle {
                                dismiss()
                            }
                        }
                    }
                }
            } message: {
                Text("This action cannot be undone.".localized)
            }
            .alert(
                viewModel.bookmarkDetail.isArchived ? "Unarchive this bookmark?".localized : "Archive this bookmark?".localized,
                isPresented: $showingArchiveConfirmation
            ) {
                Button("Cancel".localized, role: .cancel) {}
                // Capture the target state up front so it cannot flip while the request runs.
                let shouldArchive = !viewModel.bookmarkDetail.isArchived
                Button(shouldArchive ? "Archive".localized : "Unarchive".localized) {
                    Task {
                        await viewModel.archiveBookmark(id: bookmarkId, isArchive: shouldArchive)
                    }
                }
            }
            .onChange(of: showingFontSettings) { _, isShowing in
                if !isShowing {
                    Task {
                        await viewModel.loadBookmarkDetail(id: bookmarkId)
                    }
                }
            }
            .onChange(of: showingLabelsSheet) { _, isShowing in
                if !isShowing {
                    Task {
                        await viewModel.refreshBookmarkDetail(id: bookmarkId)
                    }
                }
            }
            .onChange(of: showingAnnotationsSheet) { _, isShowing in
                if !isShowing {
                    Task {
                        await viewModel.refreshBookmarkDetail(id: bookmarkId)
                    }
                }
            }
            .onChange(of: viewModel.readProgress) { _, progress in
                showJumpToProgressButton = progress > 0 && progress < 100
            }
            .onChange(of: viewModel.selectedAnnotationId) { _, _ in
                // Trigger WebView reload when annotation is selected
            }
            .task {
                await viewModel.loadReader(id: bookmarkId)
            }
    }

    private var content: some View {
        scrollViewContent
            .overlay(alignment: .top) {
                topChrome
            }
            .overlay(alignment: .bottomTrailing) {
                if viewModel.isLoadingArticle == false && viewModel.isLoading == false {
                    if showFloatingActions {
                        floatingActionButtons
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .animation(.spring(response: 0.6, dampingFraction: 0.8), value: showFloatingActions)
        // Everything inside the reader adopts the theme's brightness so system-tinted
        // elements (progress bar, dividers, glass buttons, loading labels) stay legible
        // on a light theme while the app runs in dark mode, and vice versa. Applied
        // here and not on `mainView` so the presented sheets keep the app appearance.
        .environment(\.colorScheme, readerTheme.colorScheme)
    }

    private var floatingActionButtons: some View {
        GlassEffectContainer(spacing: 52.0) {
            HStack(spacing: 52.0) {
                Button(action: {
                    Task {
                        await viewModel.toggleFavorite(id: bookmarkId)
                    }
                }) {
                    Image(systemName: viewModel.bookmarkDetail.isMarked ? "heart.fill" : "heart")
                        .foregroundStyle(viewModel.bookmarkDetail.isMarked ? .pink : .primary)
                        .frame(width: 52.0, height: 52.0)
                        .font(.system(size: 31))
                }
                .disabled(viewModel.isLoading)
                .glassEffect()

                Button(action: {
                    Task {
                        await viewModel.archiveBookmark(id: bookmarkId, isArchive: !viewModel.bookmarkDetail.isArchived)
                    }
                }) {
                    Image(systemName: viewModel.bookmarkDetail.isArchived ? "checkmark.circle" : "archivebox")
                        .frame(width: 52.0, height: 52.0)
                        .font(.system(size: 31))
                }
                .disabled(viewModel.isLoading)
                .glassEffect()
                .offset(x: -52.0, y: 0.0)
            }
        }
        .padding(.trailing, 1)
        .padding(.bottom, 10)
    }

    private var scrollViewContent: some View {
        GeometryReader { geometry in
            // The scroll view runs under the home indicator, so it is taller than the safe area
            let visibleHeight = geometry.size.height + geometry.safeAreaInsets.bottom
            ScrollView {
                VStack(spacing: 0) {
                    ZStack(alignment: .top) {
                        if !(viewModel.settings?.hideHeroImage ?? false) {
                            headerView(width: geometry.size.width)
                        }

                        VStack(alignment: .leading, spacing: 16) {
                            Color.clear.frame(width: geometry.size.width, height: (viewModel.bookmarkDetail.imageUrl.isEmpty || (viewModel.settings?.hideHeroImage ?? false)) ? 84 : headerHeight)

                            titleSection

                            Divider().padding(.horizontal)

                            if showJumpToProgressButton {
                                jumpButton(containerHeight: visibleHeight)
                            }

                            // Article content (WebView)
                            articleContent
                        }
                        .frame(maxWidth: .infinity)
                    }

                    // Invisible marker to measure total content height - placed AFTER all content
                    Color.clear
                        .frame(height: 1)
                        .background(
                            GeometryReader { endGeo in
                                Color.clear.preference(
                                    key: ContentHeightPreferenceKey.self,
                                    value: ReaderScrollMetrics(endPosition: endGeo.frame(in: .named("scrollView")).maxY)
                                )
                            }
                        )
                }
                // Inside the content, so the helper finds the scroll view among its superviews
                .disableScrollBounce()
            }
            .coordinateSpace(name: "scrollView")
            // The scroll view runs under the bar, so the article has to start below it
            .contentMargins(.top, topBarInset, for: .scrollContent)
            .clipped()
            .ignoresSafeArea(edges: .bottom)
            .scrollPosition($scrollPosition)
            .onScrollPhaseChange { _, phase in
                scrollPause.scrollPhaseChanged(isIdle: phase == .idle)
            }
            .onPreferenceChange(ContentHeightPreferenceKey.self) { metrics in
                // Runs on every rendered frame while scrolling, so nothing in here may
                // write `@State` unconditionally — see ReadingProgressModel.
                let headerShift = scrollTrackerBox.header.shift(for: metrics)
                scrollTrackerBox.tracker.headerHeightChanged(by: headerShift)
                if let offset = scrollTrackerBox.header.offset(
                    after: headerShift,
                    metrics: metrics,
                    contentEnd: scrollTrackerBox.tracker.initialContentEndPosition
                ) {
                    scrollPosition.scrollTo(y: offset)
                }
                if scrollTrackerBox.header.isAdjusting {
                    scrollTrackerBox.tracker.ignoreLastMove()
                }
                let result = scrollTrackerBox.tracker.update(endPosition: metrics.endPosition, containerHeight: visibleHeight)

                if let progress = result.readingProgress {
                    progressModel.value = progress

                    let shouldShowActions = progress >= 0.9
                    if showFloatingActions != shouldShowActions {
                        showFloatingActions = shouldShowActions
                    }

                    if result.shouldUpdateProgress {
                        viewModel.debouncedUpdateReadProgress(id: bookmarkId, progress: progress, anchor: nil)
                    }
                }

                if let visible = result.isToolbarVisible {
                    isToolbarVisible = visible
                }
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    // The scroll view ignores the top safe area, so the system scroll edge effect never
    // kicks in. A frosted strip behind the bar takes its place and shrinks to the status
    // bar while the bar is faded, with the progress line following its edge.
    private var topChrome: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                FrostedTopStrip(height: isToolbarVisible ? topBarInset : statusBarHeight)

                if !(viewModel.settings?.hideProgressBar ?? false) {
                    ReadingProgressOverlay(
                        style: viewModel.settings?.readingProgressStyle ?? .line,
                        model: progressModel,
                        isToolbarVisible: isToolbarVisible,
                        pause: scrollPause,
                        topBarInset: topBarInset,
                        statusBarHeight: statusBarHeight
                    )
                }
            }
            .ignoresSafeArea(edges: .top)
            .onChange(of: proxy.safeAreaInsets.top, initial: true) { _, inset in
                // The slid away bar shrinks the safe area. Following it would shift the
                // article, which flips the bar back and loops until the watchdog kills the app.
                guard isToolbarVisible else { return }
                topBarInset = inset
            }
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.35), value: isToolbarVisible)
    }

    private var statusBarHeight: Double {
        Double(UIWindow.current?.safeAreaInsets.top ?? 0)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                EditBookmarkButton(isOnline: appSettings.isNetworkConnected) {
                    showingEditSheet = true
                }

                Button {
                    showingLabelsSheet = true
                } label: {
                    Label("Manage Labels".localized, systemImage: "tag")
                }

                if viewModel.hasAnnotations {
                    Button {
                        showingAnnotationsSheet = true
                    } label: {
                        Label("Annotations".localized, systemImage: "pencil.line")
                    }
                }

                Button {
                    showingShareSheet = true
                } label: {
                    Label("Share".localized, systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier(AccessibilityID.Reader.shareMenuItem)

                Button {
                    readerSwitchTip.invalidate(reason: .actionPerformed)
                    showingFontSettings = true
                } label: {
                    Label("Reader Settings".localized, systemImage: "textformat.size")
                }
                .accessibilityIdentifier(AccessibilityID.Reader.readerSettingsMenuItem)

                Button {
                    showingArchiveConfirmation = true
                } label: {
                    if viewModel.bookmarkDetail.isArchived {
                        Label("Unarchive".localized, systemImage: "tray.and.arrow.up")
                    } else {
                        Label("Archive".localized, systemImage: "archivebox")
                    }
                }
                .accessibilityIdentifier(AccessibilityID.Reader.archiveMenuItem)
                .disabled(viewModel.isLoading)

                Divider()

                Button(role: .destructive) {
                    showingDeleteConfirmation = true
                } label: {
                    Label("Delete".localized, systemImage: "trash")
                }
                .disabled(!appSettings.isNetworkConnected)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityIdentifier(AccessibilityID.Reader.menuButton)
            .popoverTip(readerSwitchTip)
        }
    }

    // MARK: - ViewBuilder

    @ViewBuilder
    private func headerView(width: Double) -> some View {
        if !viewModel.bookmarkDetail.imageUrl.isEmpty {
            HeroHeaderView(
                imageUrl: viewModel.bookmarkDetail.imageUrl,
                cacheKey: "bookmark-\(viewModel.bookmarkDetail.id)-hero",
                width: width,
                height: headerHeight
            ) {
                showingImageViewer = true
            }
            .equatable()
        }
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Text(viewModel.bookmarkDetail.displayTitle)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .foregroundColor(nativeTextColor)
                    .shadow(color: Color.black.opacity(0.15), radius: 2, x: 0, y: 1)
                Spacer()
                Button(action: {
                    URLUtil.open(url: viewModel.bookmarkDetail.url, urlOpener: appSettings.urlOpener)
                }) {
                    Image(systemName: "safari")
                        .font(.title3)
                        .foregroundColor(nativeSecondaryTextColor)
                }
            }
            metaInfoSection
            ReaderTextsSection(
                description: viewModel.readerDescription,
                note: viewModel.bookmarkDetail.note,
                theme: readerTheme
            )
            if viewModel.canSummarize {
                ArticleSummaryCardView(viewModel: viewModel.summaryViewModel, backgroundColor: summaryCardBackgroundColor, textColor: nativeTextColor)
            }
        }
        .padding(.horizontal)
        .reportsReaderHeader()
    }

    // The page background now carries the theme, so the card needs its own tint to
    // stay visible instead of a translucent copy of the same color.
    private var summaryCardBackgroundColor: Color {
        readerTheme.surfaceColor
    }

    private var metaInfoSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !viewModel.bookmarkDetail.authors.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "person")
                        .foregroundColor(nativeSecondaryTextColor)
                    Text(viewModel.bookmarkDetail.authors.joined(separator: ", "))
                        .font(.subheadline)
                        .foregroundColor(nativeSecondaryTextColor)
                    Text("·")
                        .font(.subheadline)
                        .foregroundColor(nativeSecondaryTextColor)
                    Text(formatDate(viewModel.bookmarkDetail.created))
                        .font(.subheadline)
                        .foregroundColor(nativeSecondaryTextColor)
                }
            } else {
                metaRow(icon: "calendar", text: formatDate(viewModel.bookmarkDetail.created))
            }
            if !(viewModel.settings?.hideWordCount ?? false) {
                metaRow(icon: "textformat", text: String(format: "%lld words • %lld min read".localized, viewModel.bookmarkDetail.wordCount ?? 0, viewModel.bookmarkDetail.readingTime ?? 0))
            }

            // Labels section
            if !viewModel.bookmarkDetail.labels.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "tag")
                        .foregroundColor(nativeSecondaryTextColor)
                        .padding(.top, 2)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(viewModel.bookmarkDetail.labels, id: \.self) { label in
                                Text(label)
                                    .font(.caption)
                                    .fontWeight(.medium)
                                    .foregroundColor(nativeTextColor)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12)
                                            .fill(Color.accentColor.opacity(0.1))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12)
                                                    .stroke(Color.accentColor.opacity(0.3), lineWidth: 1)
                                            )
                                    )
                            }
                        }
                        .padding(.trailing, 8)
                    }
                }
            }

            if appSettings.enableTTS {
                metaRow(icon: "speaker.wave.2") {
                    Button(action: {
                        viewModel.addBookmarkToSpeechQueue()
                    }) {
                        Text("Read article aloud")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
                metaRow(icon: "text.line.first.and.arrowtriangle.forward") {
                    Button(action: {
                        viewModel.addBookmarkToSpeechQueueNext()
                    }) {
                        Text("Listen Next")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Color Theme Helpers

    /// Single source of truth for the reader's colors, shared with the web view.
    private var readerTheme: ReaderTheme {
        ReaderTheme.resolve(settings: viewModel.settings, isDarkMode: colorScheme == .dark)
    }

    private var nativeTextColor: Color {
        readerTheme.textColor
    }

    private var nativeSecondaryTextColor: Color {
        readerTheme.secondaryTextColor
    }

    @ViewBuilder
    private func metaRow(icon: String, text: String) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(nativeSecondaryTextColor)
            Text(text)
                .font(.subheadline)
                .foregroundColor(nativeSecondaryTextColor)
        }
    }

    @ViewBuilder
    private func metaRow(icon: String, @ViewBuilder content: () -> some View) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(nativeSecondaryTextColor)
            content()
        }
    }

    @ViewBuilder
    private var articleContent: some View {
        if let settings = viewModel.settings, !viewModel.articleContent.isEmpty {
            if #available(iOS 26.0, *) {
                NativeWebView(
                    htmlContent: viewModel.articleContent,
                    settings: settings,
                    onHeightChange: { height in
                        if webViewHeight != height {
                            webViewHeight = height
                        }
                    },
                    selectedAnnotationId: viewModel.selectedAnnotationId,
                    onAnnotationCreated: { color, text, startOffset, endOffset, startSelector, endSelector in
                        Task {
                            await viewModel.createAnnotation(
                                bookmarkId: bookmarkId,
                                color: color,
                                text: text,
                                startOffset: startOffset,
                                endOffset: endOffset,
                                startSelector: startSelector,
                                endSelector: endSelector,
                                undoManager: undoManager
                            )
                        }
                    },
                    onAnnotationTapped: { annotationId in
                        highlightToRemove = annotationId
                    },
                    onScrollToPosition: { position in
                        // Calculate scroll position: add header height and webview offset
                        let imageHeight: Double = viewModel.bookmarkDetail.imageUrl.isEmpty ? 84 : headerHeight
                        let targetPosition = imageHeight + position

                        // Scroll to the annotation
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            scrollPosition = ScrollPosition(y: targetPosition)
                        }
                    }
                )
                .frame(height: webViewHeight)
                .cornerRadius(14)
                .padding(.horizontal, 4)
                .id(settings.webViewIdentifier)
            }
        } else if viewModel.isLoadingArticle {
            ArticleLoadingView { viewModel.goOffline() }
        } else {
            if !appSettings.isNetworkConnected {
                OfflineArticleNote()
            }
            if !viewModel.bookmarkDetail.url.isEmpty {
                Button(action: {
                    URLUtil.open(url: viewModel.bookmarkDetail.url, urlOpener: appSettings.urlOpener)
                }) {
                    HStack {
                        Image(systemName: "safari")
                        Text(URLUtil.openUrlLabel(for: viewModel.bookmarkDetail.url))
                    }
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal)
                .padding(.top, 0)
            }
        }
    }

    private func jumpButton(containerHeight: Double) -> some View {
        Button(action: {
            let maxOffset = webViewHeight - containerHeight
            let offset = maxOffset * (Double(viewModel.readProgress) / 100.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                scrollPosition = ScrollPosition(y: offset)
                showJumpToProgressButton = false
            }
        }) {
            Text("Jump to last read position (\(viewModel.readProgress)%)")
                .font(.subheadline)
                .padding(8)
                .frame(maxWidth: .infinity)
        }
        .background(Color.accentColor.opacity(0.15))
        .cornerRadius(8)
        .padding([.top, .horizontal])
    }

    private func formatDate(_ dateString: String) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFormatterNoMillis = ISO8601DateFormatter()
        isoFormatterNoMillis.formatOptions = [.withInternetDateTime]
        var date: Date?
        if let parsedDate = isoFormatter.date(from: dateString) {
            date = parsedDate
        } else if let parsedDate = isoFormatterNoMillis.date(from: dateString) {
            date = parsedDate
        }
        if let date {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .short
            displayFormatter.locale = .autoupdatingCurrent
            return displayFormatter.string(from: date)
        }
        return dateString
    }
}

/// Hero image header with the blurred backdrop that fills the bars left by images
/// which do not cover the header box.
///
/// Two things matter for scrolling here. First, the backdrop is fed from a thumbnail
/// sized decode instead of a second full-resolution copy of the same picture: at a
/// blur radius of 30pt the upscale is not visible, and the header no longer holds two
/// multi-megabyte bitmaps. Second, the view is `Equatable`, so the header subtree —
/// including the blur — is skipped whenever the reader rebuilds for an unrelated
/// reason, instead of being re-created and re-rasterised.
struct HeroHeaderView: View, Equatable {
    let imageUrl: String
    let cacheKey: String
    let width: Double
    let height: Double
    let onTap: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.imageUrl == rhs.imageUrl
            && lhs.cacheKey == rhs.cacheKey
            && lhs.width == rhs.width
            && lhs.height == rhs.height
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // Background blur for images that don't fill
            CachedAsyncImage(
                url: URL(string: imageUrl),
                cacheKey: cacheKey,
                sizing: .fill(CGSize(width: 24, height: 24))
            )
                .scaledToFill()
                .frame(width: width, height: height)
                .blur(radius: 30)
                .clipped()
                .accessibilityHidden(true)

            // Main image with fit
            CachedAsyncImage(
                url: URL(string: imageUrl),
                cacheKey: cacheKey,
                sizing: .fit(CGSize(width: width, height: height))
            )
                .scaledToFit()
                .frame(width: width, height: height)

            // Zoom icon
            Button(action: onTap) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white)
                    .padding(8)
                    .background(
                        Circle()
                            .fill(Color.black.opacity(0.6))
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(0.3), lineWidth: 1)
                            )
                    )
            }
            .padding(.trailing, 16)
            .padding(.bottom, 16)
        }
        .frame(width: width, height: height)
        .ignoresSafeArea(edges: .top)
        .onTapGesture(perform: onTap)
        .accessibilityAddTraits(.isButton)
    }
}

#Preview {
    if #available(iOS 26.0, *) {
        NavigationView {
            ArticleReaderView(
                bookmarkId: "123",
                showingFontSettings: .constant(false),
                viewModel: .init(MockUseCaseFactory())
            )
        }
    }
}
