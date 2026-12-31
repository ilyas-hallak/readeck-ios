import Foundation

/// Tracks scroll position to calculate reading progress and toolbar visibility.
/// Pure logic — no SwiftUI dependency, fully testable.
struct ScrollTracker {

    struct Result {
        let readingProgress: Double?
        let shouldUpdateProgress: Bool
        let isToolbarVisible: Bool?
    }

    // MARK: - Configuration

    var scrollUpThresholdRatio: CGFloat = 0.12
    var scrollDownThresholdRatio: CGFloat = 0.06
    var topZoneRatio = 0.1

    // MARK: - State

    private(set) var initialContentEndPosition: CGFloat = 0
    private(set) var previousEndPosition: CGFloat?
    private(set) var previousContainerHeight: CGFloat = 0
    private(set) var accumulatedScrollUp: CGFloat = 0
    private(set) var accumulatedScrollDown: CGFloat = 0
    private(set) var lastSentProgress: Double = 0
    private(set) var toolbarVisible: Bool = true

    // MARK: - Logic

    mutating func update(endPosition: CGFloat, containerHeight: CGFloat) -> Result {
        // Detect container height change (toolbar show/hide) — skip first call
        let containerChanged = previousContainerHeight > 0 && abs(containerHeight - previousContainerHeight) > 1
        if containerChanged {
            previousContainerHeight = containerHeight
            previousEndPosition = endPosition
            return Result(readingProgress: nil, shouldUpdateProgress: false, isToolbarVisible: nil)
        }
        previousContainerHeight = containerHeight

        // Update initial position if content grows (WebView still loading)
        if endPosition > initialContentEndPosition && endPosition > containerHeight * 1.2 {
            initialContentEndPosition = endPosition
        }

        guard initialContentEndPosition > 0 else {
            return Result(readingProgress: nil, shouldUpdateProgress: false, isToolbarVisible: nil)
        }

        let totalScrollableDistance = initialContentEndPosition - containerHeight

        // Content fits into the container: there is nothing left to scroll, so it is fully read
        guard totalScrollableDistance > 0 else {
            toolbarVisible = true
            previousEndPosition = endPosition
            let reachedEnd = lastSentProgress < 1.0
            lastSentProgress = 1.0
            return Result(readingProgress: 1.0, shouldUpdateProgress: reachedEnd, isToolbarVisible: true)
        }

        // Keep the toolbar pinned for short articles (less than 1.5x screen height of scrollable
        // content), but still track their reading progress
        let keepsToolbarPinned = totalScrollableDistance <= containerHeight * 1.5

        // Calculate progress
        let scrolled = initialContentEndPosition - endPosition
        let rawProgress = scrolled / totalScrollableDistance
        var progress = min(max(rawProgress, 0), 1)

        if lastSentProgress >= 0.995 {
            progress = max(progress, 1.0)
        }

        let progressThreshold = 0.03
        let reachedEnd = progress >= 1.0 && lastSentProgress < 1.0
        let shouldUpdate = abs(progress - lastSentProgress) >= progressThreshold || reachedEnd

        if shouldUpdate {
            lastSentProgress = progress
        }

        // Toolbar visibility
        let toolbarChange: Bool?
        if keepsToolbarPinned {
            previousEndPosition = endPosition
            accumulatedScrollUp = 0
            accumulatedScrollDown = 0
            toolbarVisible = true
            toolbarChange = true
        } else {
            toolbarChange = updateToolbar(endPosition: endPosition, scrolled: scrolled, containerHeight: containerHeight)
        }

        return Result(readingProgress: progress, shouldUpdateProgress: shouldUpdate, isToolbarVisible: toolbarChange)
    }

    /// Call before `update`. The end of the content moves with the header, which is no scrolling.
    mutating func headerHeightChanged(by shift: CGFloat) {
        guard initialContentEndPosition > 0 else { return }
        initialContentEndPosition += shift
        previousEndPosition = previousEndPosition.map { $0 + shift }
    }

    /// Keeps the toolbar as it is when the reader moved the content itself.
    mutating func ignoreLastMove() {
        previousEndPosition = nil
        accumulatedScrollUp = 0
        accumulatedScrollDown = 0
    }

    /// Where to scroll so that `update` reports this progress in percent.
    static func offset(forReadProgress percent: Int, contentEnd: Double, containerHeight: Double) -> Double {
        max(contentEnd - containerHeight, 0) * Double(percent) / 100
    }

    // MARK: - Private

    private mutating func updateToolbar(endPosition: CGFloat, scrolled: CGFloat, containerHeight: CGFloat) -> Bool? {
        guard let prev = previousEndPosition else {
            previousEndPosition = endPosition
            return nil
        }
        let delta = endPosition - prev
        previousEndPosition = endPosition

        // Always show toolbar near top, also prevents hide from scroll bounce.
        // Measured in points, a share of the article would be several screens on long ones.
        if scrolled <= containerHeight * topZoneRatio {
            accumulatedScrollUp = 0
            if !toolbarVisible {
                toolbarVisible = true
                return true
            }
            return nil
        }

        guard containerHeight > 0 else { return nil }

        if delta < -1 {
            // Scrolling down — require a minimum distance before hiding
            accumulatedScrollDown += abs(delta)
            accumulatedScrollUp = 0
            let hideThreshold = containerHeight * scrollDownThresholdRatio
            if accumulatedScrollDown >= hideThreshold && toolbarVisible {
                toolbarVisible = false
                accumulatedScrollDown = 0
                return false
            }
        } else if delta > 1 {
            // Scrolling up
            accumulatedScrollDown = 0
            accumulatedScrollUp += delta
            let threshold = containerHeight * scrollUpThresholdRatio
            if accumulatedScrollUp >= threshold && !toolbarVisible {
                toolbarVisible = true
                accumulatedScrollUp = 0
                return true
            }
        }

        return nil
    }
}

/// Positions inside the reader's scroll view, reported together so that a header changing
/// its height is never mistaken for scrolling.
struct ReaderScrollMetrics: Equatable {
    /// Where the content ends.
    var endPosition: Double = 0
    /// How far the content is scrolled, 0 at the top. This is also what `ScrollPosition` takes.
    var scrolled: Double = 0
    var headerHeight: Double = 0
    /// Where the header ends, negative once it is scrolled out of view.
    var headerEnd: Double = 0
}

/// Notices when the header with title, description, note and jump button gets taller or shorter.
struct ReaderHeaderTracker {
    private var height: Double?
    private var pendingOffset: Double?
    /// Where the header ends inside the content.
    private(set) var end: Double = 0
    /// True while the content moves because of the header, not because the user scrolls.
    private(set) var isAdjusting = false

    /// How much the header grew since the last call.
    mutating func shift(for metrics: ReaderScrollMetrics) -> Double {
        defer {
            height = metrics.headerHeight
            end = metrics.scrolled + metrics.headerEnd
        }
        return height.map { metrics.headerHeight - $0 } ?? 0
    }

    /// Where to scroll so the text on screen stays in place, or nil if nothing above it changed.
    mutating func offset(after shift: Double, metrics: ReaderScrollMetrics) -> Double? {
        let wasAdjusting = pendingOffset != nil
        defer { isAdjusting = wasAdjusting || pendingOffset != nil }
        guard shift != 0, metrics.headerEnd - shift <= 0 else {
            // SwiftUI scrolls once per frame, so a second change in it needs one more try.
            defer { pendingOffset = nil }
            guard shift == 0, let pendingOffset, abs(pendingOffset - metrics.scrolled) > 1 else { return nil }
            return pendingOffset
        }
        // A second change can come before the first one was scrolled.
        let offset = (pendingOffset ?? metrics.scrolled) + shift
        pendingOffset = offset
        return offset
    }

    /// Where to scroll to show a position inside the article, with some room above it
    /// so that it does not end up under the navigation bar.
    func offset(forArticlePosition position: Double) -> Double {
        max(end + position - 160, 0)
    }
}
