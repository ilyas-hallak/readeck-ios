import SwiftUI
import Foundation
import SafariServices

extension View {
    @ViewBuilder func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}

extension View {
    /// Fills the available width at a fixed height and crops the rest. A plain
    /// `scaledToFill()` reports its overflow as width, so a panorama made the card
    /// wider than the screen.
    func croppedToAvailableWidth(height: Double) -> some View {
        Color.clear
            .frame(height: height)
            .overlay { scaledToFill() }
            .clipped()
    }
}

struct BookmarkCardView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(AppSettings.self) private var appSettings

    let bookmark: Bookmark
    let currentState: BookmarkState
    let layout: CardLayoutStyle
    let pendingDelete: PendingDelete?
    let swipeActionConfig: SwipeActionConfig
    let onSwipeAction: (SwipeAction, Bookmark) -> Void
    let onUndoDelete: ((String) -> Void)?
    var onPlayNext: ((Bookmark) -> Void)?

    init(
        bookmark: Bookmark,
        currentState: BookmarkState,
        layout: CardLayoutStyle = .magazine,
        pendingDelete: PendingDelete? = nil,
        swipeActionConfig: SwipeActionConfig = .default,
        onSwipeAction: @escaping (SwipeAction, Bookmark) -> Void,
        onUndoDelete: ((String) -> Void)? = nil,
        onPlayNext: ((Bookmark) -> Void)? = nil
    ) {
        self.bookmark = bookmark
        self.currentState = currentState
        self.layout = layout
        self.pendingDelete = pendingDelete
        self.swipeActionConfig = swipeActionConfig
        self.onSwipeAction = onSwipeAction
        self.onUndoDelete = onUndoDelete
        self.onPlayNext = onPlayNext
    }

    /// List surface color; pure black while the OLED theme is active.
    private var listBackground: Color {
        Color(R.color.bookmark_list_bg).oledBlack(appSettings.theme.isOLED)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch layout {
                case .compact:
                    compactLayoutView
                case .magazine:
                    magazineLayoutView
                case .natural:
                    naturalLayoutView
                }
            }
            .opacity(pendingDelete != nil ? 0.4 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: pendingDelete != nil)

            // Undo toast overlay with progress background
            if let pendingDelete {
                VStack(spacing: 0) {
                    Spacer()

                    // Undo button area with circular progress
                    HStack {
                        HStack(spacing: 8) {
                            // Circular progress indicator
                            ZStack {
                                Circle()
                                    .stroke(Color.gray.opacity(0.3), lineWidth: 2)
                                    .frame(width: 16, height: 16)
                                Circle()
                                    .trim(from: 0, to: Double(pendingDelete.progress))
                                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .frame(width: 16, height: 16)
                                    .animation(.linear(duration: 0.1), value: pendingDelete.progress)
                            }

                            Text("Deleting...")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        Button("Undo") {
                            onUndoDelete?(bookmark.id)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.1))
                        .clipShape(Capsule())
                        .onTapGesture {
                            onUndoDelete?(bookmark.id)
                        }
                        .accessibilityAddTraits(.isButton)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color(.systemBackground).opacity(0.95))
                }
                .clipShape(RoundedRectangle(cornerRadius: layout == .compact ? 8 : 12))
                .shadow(color: .black.opacity(0.1), radius: 2, x: 0, y: 1)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: !swipeActionConfig.trailingActions.isEmpty) {
            if pendingDelete == nil {
                ForEach(Array(swipeActionConfig.trailingActions.enumerated()), id: \.element) { _, action in
                    swipeButton(for: action)
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: !swipeActionConfig.leadingActions.isEmpty) {
            if pendingDelete == nil {
                ForEach(Array(swipeActionConfig.leadingActions.enumerated()), id: \.element) { _, action in
                    swipeButton(for: action)
                }

                if onPlayNext != nil {
                    Button {
                        onPlayNext?(bookmark)
                    } label: {
                        Label("Listen Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    .tint(.purple)
                }
            }
        }
    }

    @ViewBuilder
    private func swipeButton(for action: SwipeAction) -> some View {
        switch action {
        case .archive:
            Button {
                onSwipeAction(.archive, bookmark)
            } label: {
                if currentState == .archived {
                    Label("Restore", systemImage: "tray.and.arrow.up")
                } else {
                    Label("Archive", systemImage: "archivebox")
                }
            }
            .tint(currentState == .archived ? .blue : .orange)
            .accessibilityIdentifier(AccessibilityID.SwipeActionButton.id(.archive))

        case .favorite:
            Button {
                onSwipeAction(.favorite, bookmark)
            } label: {
                Label("Favorite", systemImage: bookmark.isMarked ? "heart.fill" : "heart")
                    .environment(\.symbolVariants, .none)
            }
            .tint(.pink)
            .accessibilityIdentifier(AccessibilityID.SwipeActionButton.id(.favorite))

        case .delete:
            Button(role: .destructive) {
                onSwipeAction(.delete, bookmark)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
            .accessibilityIdentifier(AccessibilityID.SwipeActionButton.id(.delete))

        case .showTags:
            Button {
                onSwipeAction(.showTags, bookmark)
            } label: {
                Label("Tags", systemImage: "tag")
            }
            .tint(.teal)
            .accessibilityIdentifier(AccessibilityID.SwipeActionButton.id(.showTags))

        case .openInBrowser:
            Button {
                onSwipeAction(.openInBrowser, bookmark)
            } label: {
                Label("Open", systemImage: "safari")
            }
            .tint(.blue)
            .accessibilityIdentifier(AccessibilityID.SwipeActionButton.id(.openInBrowser))
        }
    }

    private var compactLayoutView: some View {
        HStack(alignment: .top, spacing: 12) {
            CachedAsyncImage(
                url: imageURL,
                cacheKey: "bookmark-\(bookmark.id)-hero",
                sizing: .fill(CGSize(width: 80, height: 80))
            )
                .scaledToFill()
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) { favoriteBadge(diameter: 22, padding: 4) }

            VStack(alignment: .leading, spacing: 4) {
                Text(bookmark.displayTitle)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !bookmark.description.isEmpty {
                    Text(bookmark.description)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                HStack(spacing: 4) {
                    if !bookmark.siteName.isEmpty {
                        HStack(spacing: 2) {
                            Image(systemName: "globe")
                            Text(bookmark.siteName)
                        }
                        .font(.caption)
                        .foregroundColor(.secondary)
                    }

                    Spacer()

                    if let readingTime = bookmark.readingTime, readingTime > 0 {
                        HStack(spacing: 2) {
                            Image(systemName: "clock")
                            Text("\(readingTime) min")
                        }
                        .font(.caption)
                        .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(12)
        .background(listBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var magazineLayoutView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                CachedAsyncImage(
                    url: imageURL,
                    cacheKey: "bookmark-\(bookmark.id)-hero",
                    sizing: .fill(CGSize(width: UIScreen.main.bounds.width, height: 140))
                )
                    .croppedToAvailableWidth(height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .topTrailing) { favoriteBadge() }

                if bookmark.readProgress > 0 && bookmark.isArchived == false {
                    ZStack {
                        Circle()
                            .fill(Color(.systemBackground))
                            .frame(width: 36, height: 36)
                        Circle()
                            .stroke(Color.gray.opacity(0.2), lineWidth: 4)
                            .frame(width: 32, height: 32)
                        Circle()
                            .trim(from: 0, to: Double(bookmark.readProgress) / 100)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 32, height: 32)
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(bookmark.readProgress)")
                                .font(.caption2)
                                .bold()
                            Text("%")
                                .font(.system(size: 8))
                                .baselineOffset(2)
                        }
                    }
                    .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(bookmark.displayTitle)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        if let publishedDate = formattedPublishedDate {
                            HStack {
                                Label(publishedDate, systemImage: "calendar")
                                Spacer()
                            }
                            Spacer()
                        }

                        if let readingTime = bookmark.readingTime, readingTime > 0 {
                            Label("\(readingTime) min", systemImage: "clock")
                        }
                    }

                    HStack {
                        if !bookmark.siteName.isEmpty {
                            Label(bookmark.siteName, systemImage: "globe")
                        }
                    }
                    HStack {
                        Label(URLUtil.openUrlLabel(for: bookmark.url), systemImage: "safari")
                            .onTapGesture {
                                URLUtil.open(url: bookmark.url, urlOpener: appSettings.urlOpener)
                            }
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .background(listBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color.black.opacity(0.1), radius: 8, x: 0, y: 4)
        .shadow(color: Color.black.opacity(0.05), radius: 2, x: 0, y: 1)
    }

    private var naturalLayoutView: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                CachedAsyncImage(
                    url: imageURL,
                    cacheKey: "bookmark-\(bookmark.id)-hero",
                    sizing: .width(UIScreen.main.bounds.width - 32)
                )
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .topTrailing) { favoriteBadge() }

                if bookmark.readProgress > 0 && bookmark.isArchived == false {
                    ZStack {
                        Circle()
                            .fill(Color(.systemBackground))
                            .frame(width: 36, height: 36)
                        Circle()
                            .stroke(Color.gray.opacity(0.2), lineWidth: 4)
                            .frame(width: 32, height: 32)
                        Circle()
                            .trim(from: 0, to: Double(bookmark.readProgress) / 100)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 32, height: 32)
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(bookmark.readProgress)")
                                .font(.caption2)
                                .bold()
                            Text("%")
                                .font(.system(size: 8))
                                .baselineOffset(2)
                        }
                    }
                    .padding(8)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(bookmark.displayTitle)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        if let publishedDate = formattedPublishedDate {
                            HStack {
                                Label(publishedDate, systemImage: "calendar")
                                Spacer()
                            }
                            Spacer()
                        }

                        if let readingTime = bookmark.readingTime, readingTime > 0 {
                            Label("\(readingTime) min", systemImage: "clock")
                        }
                    }

                    HStack {
                        if !bookmark.siteName.isEmpty {
                            Label(bookmark.siteName, systemImage: "globe")
                        }
                    }
                    HStack {
                        Label(URLUtil.openUrlLabel(for: bookmark.url), systemImage: "safari")
                            .onTapGesture {
                                URLUtil.open(url: bookmark.url, urlOpener: appSettings.urlOpener)
                            }
                            .accessibilityAddTraits(.isButton)
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .background(listBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .shadow(color: Color.black.opacity(0.08), radius: 6, x: 0, y: 3)
    }

    // MARK: - Computed Properties

    @ViewBuilder
    private func favoriteBadge(diameter: Double = 28, padding: Double = 8) -> some View {
        if bookmark.isMarked {
            ZStack {
                Circle()
                    .fill(Color(.systemBackground))
                    .frame(width: diameter, height: diameter)
                Image(systemName: "heart.fill")
                    .font(.system(size: diameter / 2))
                    .foregroundStyle(.pink)
            }
            .padding(padding)
            .accessibilityLabel("Favorite")
        }
    }

    private var formattedPublishedDate: String? {
        guard let published = bookmark.published, !published.isEmpty else {
            return nil
        }

        if published.contains("1970-01-01") {
            return nil
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSS'Z'"

        guard let date = formatter.date(from: published) else {
            formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
            guard let fallbackDate = formatter.date(from: published) else {
                return nil
            }
            return formatDate(fallbackDate)
        }

        return formatDate(date)
    }

    private func formatDate(_ date: Date) -> String {
        let calendar = Calendar.current
        let now = Date()

        // Today
        if calendar.isDate(date, inSameDayAs: now) {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            return "Today, \(formatter.string(from: date))"
        }

        // Yesterday
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            let formatter = DateFormatter()
            formatter.timeStyle = .short
            return "Yesterday, \(formatter.string(from: date))"
        }

        // This week
        if calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear) {
            let formatter = DateFormatter()
            formatter.dateFormat = "EEEE, HH:mm"
            return formatter.string(from: date)
        }

        // This year
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            let formatter = DateFormatter()
            formatter.dateFormat = "d. MMM, HH:mm"
            return formatter.string(from: date)
        }

        // Other years
        let formatter = DateFormatter()
        formatter.dateFormat = "d. MMM yyyy"
        return formatter.string(from: date)
    }

    private var imageURL: URL? {
        if let imageUrl = bookmark.resources.image?.src {
            return URL(string: imageUrl)
        }
        return nil
    }
}
