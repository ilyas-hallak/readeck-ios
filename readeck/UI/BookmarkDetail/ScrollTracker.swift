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
    private var isContentMeasured = false
    private var isContentSettled = false
    private var isReadBecauseItFits = false

    // MARK: - Logic

    /// Without a measured height the content is as tall as a placeholder, so there is no
    /// progress at all. While images are loading the end of the article is not known yet,
    /// so it can't be fully read either.
    mutating func contentHeightChanged(to state: ContentHeightState) {
        isContentMeasured = isContentMeasured || state != .estimated
        isContentSettled = state == .settled
    }

    /// Evaluates the last known position again, for when nothing on screen moves.
    mutating func updateAtCurrentPosition() -> Result {
        guard let previousEndPosition else {
            return Result(readingProgress: nil, shouldUpdateProgress: false, isToolbarVisible: nil)
        }
        return update(endPosition: previousEndPosition, containerHeight: previousContainerHeight)
    }

    mutating func update(endPosition: CGFloat, containerHeight: CGFloat) -> Result {
        // Detect container height change (toolbar show/hide) — skip first call
        let containerChanged = previousContainerHeight > 0 && abs(containerHeight - previousContainerHeight) > 1
        if containerChanged {
            previousContainerHeight = containerHeight
            previousEndPosition = endPosition
            return Result(readingProgress: nil, shouldUpdateProgress: false, isToolbarVisible: nil)
        }
        previousContainerHeight = containerHeight

        guard isContentMeasured, endPosition > 0 else {
            previousEndPosition = endPosition
            return Result(readingProgress: nil, shouldUpdateProgress: false, isToolbarVisible: nil)
        }

        // Update initial position if content grows (images still loading)
        if endPosition > initialContentEndPosition {
            initialContentEndPosition = endPosition
            if isReadBecauseItFits, endPosition > containerHeight {
                isReadBecauseItFits = false
                lastSentProgress = 0
            }
        }

        let totalScrollableDistance = initialContentEndPosition - containerHeight

        // Content fits into the container: there is nothing left to scroll, so it is fully read
        guard totalScrollableDistance > 0 else {
            toolbarVisible = true
            previousEndPosition = endPosition
            guard isContentSettled else {
                return Result(readingProgress: nil, shouldUpdateProgress: false, isToolbarVisible: true)
            }
            let reachedEnd = lastSentProgress < 1.0
            isReadBecauseItFits = isReadBecauseItFits || reachedEnd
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
        } else if !isContentSettled {
            progress = min(progress, 0.99)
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
