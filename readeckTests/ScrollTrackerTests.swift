import XCTest
@testable import readeck

final class ScrollTrackerTests: XCTestCase {

    // MARK: - Reading Progress

    func testProgressCalculation() {
        var tracker = ScrollTracker()

        // First call sets initialContentEndPosition and returns progress 0
        let r1 = tracker.update(endPosition: 8000, containerHeight: 700)
        XCTAssertEqual(r1.readingProgress ?? -1, 0, accuracy: 0.01)

        // Second call at same position — still progress 0
        let r2 = tracker.update(endPosition: 8000, containerHeight: 700)
        XCTAssertEqual(r2.readingProgress ?? -1, 0, accuracy: 0.01)
    }

    func testProgressAt50Percent() {
        var tracker = ScrollTracker()

        // Initialize: content end at 2000, container 700 → scrollable distance = 1300 (> 1.5x container)
        _ = tracker.update(endPosition: 2000, containerHeight: 700)
        // Scroll to 50%: endPosition drops by 650
        let result = tracker.update(endPosition: 1350, containerHeight: 700)
        XCTAssertEqual(result.readingProgress ?? -1, 0.5, accuracy: 0.01)
    }

    func testHeaderHeightIsNoProgress() {
        for shift in [-600, 300] as [CGFloat] {
            var tracker = ScrollTracker()
            _ = tracker.update(endPosition: 2200, containerHeight: 700)

            tracker.headerHeightChanged(by: shift)
            let result = tracker.update(endPosition: 2200 + shift, containerHeight: 700)

            XCTAssertEqual(result.readingProgress ?? -1, 0, accuracy: 0.001)
            XCTAssertFalse(result.shouldUpdateProgress)
        }
    }

    func testShorterHeaderStillReachesTheEnd() {
        var tracker = ScrollTracker()
        _ = tracker.update(endPosition: 2200, containerHeight: 700)
        tracker.headerHeightChanged(by: -600)

        let result = tracker.update(endPosition: 700, containerHeight: 700)
        XCTAssertEqual(result.readingProgress ?? -1, 1, accuracy: 0.001)
    }

    // MARK: - Header Changes

    func testHeaderTrackerReportsGrowthOnly() {
        var header = ReaderHeaderTracker()
        XCTAssertEqual(header.shift(for: ReaderScrollMetrics(headerHeight: 200)), 0, "The first height is no change")
        XCTAssertEqual(header.shift(for: ReaderScrollMetrics(headerHeight: 500)), 300)
        XCTAssertEqual(header.shift(for: ReaderScrollMetrics(headerHeight: 400)), -100)
    }

    func testTextStaysInPlaceBelowAChangedHeader() {
        var header = ReaderHeaderTracker()
        // Scrolled by 1000, the header ended 400 above the screen and grew by 100, then by another 20
        // before the first change was scrolled.
        let first = ReaderScrollMetrics(endPosition: 4100, headerHeight: 300, headerEnd: -300)
        XCTAssertEqual(header.offset(after: 100, metrics: first, contentEnd: 5100), 1100)
        let second = ReaderScrollMetrics(endPosition: 4120, headerHeight: 320, headerEnd: -280)
        XCTAssertEqual(header.offset(after: 20, metrics: second, contentEnd: 5120), 1120)

        // Only the first one was scrolled, so the rest follows once.
        let scrolled = ReaderScrollMetrics(endPosition: 4020, headerHeight: 320, headerEnd: -380)
        XCTAssertEqual(header.offset(after: 0, metrics: scrolled, contentEnd: 5120), 1120)
        XCTAssertNil(header.offset(after: 0, metrics: scrolled, contentEnd: 5120))
    }

    func testKeepingThePlaceLeavesTheToolbarAlone() {
        var header = ReaderHeaderTracker()
        var tracker = ScrollTracker()
        // Scrolled by 1000 and back up a little, then the header grows by 100 and the reader follows.
        let steps: [(end: CGFloat, height: Double, headerEnd: Double)] = [
            (8000, 300, 400), (7000, 300, -600), (7200, 300, -400), (7300, 400, -300), (7200, 400, -400)
        ]
        for step in steps {
            let metrics = ReaderScrollMetrics(endPosition: step.end, headerHeight: step.height, headerEnd: step.headerEnd)
            let shift = header.shift(for: metrics)
            tracker.headerHeightChanged(by: shift)
            _ = header.offset(after: shift, metrics: metrics, contentEnd: tracker.initialContentEndPosition)
            if header.isAdjusting { tracker.ignoreLastMove() }
            _ = tracker.update(endPosition: step.end, containerHeight: 700)
        }
        XCTAssertTrue(tracker.toolbarVisible)
    }

    func testVisibleHeaderDoesNotScroll() {
        var header = ReaderHeaderTracker()
        let metrics = ReaderScrollMetrics(endPosition: 5000, headerHeight: 300, headerEnd: 350)
        XCTAssertNil(header.offset(after: 100, metrics: metrics, contentEnd: 5000))
    }

    func testProgressAt100Percent() {
        var tracker = ScrollTracker()

        // Initialize: content end at 2000, scrollable distance = 1300
        _ = tracker.update(endPosition: 2000, containerHeight: 700)
        // Scroll to bottom
        let result = tracker.update(endPosition: 700, containerHeight: 700)
        XCTAssertEqual(result.readingProgress ?? -1, 1.0, accuracy: 0.01)
    }

    func testProgressLocksAt100() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 2000, containerHeight: 700)

        // Reach 100%
        let r1 = tracker.update(endPosition: 700, containerHeight: 700)
        XCTAssertEqual(r1.readingProgress ?? -1, 1.0, accuracy: 0.01)
        XCTAssertTrue(r1.shouldUpdateProgress)

        // Scroll back slightly — should stay locked at 1.0
        let r2 = tracker.update(endPosition: 705, containerHeight: 700)
        XCTAssertEqual(r2.readingProgress ?? -1, 1.0, accuracy: 0.01)
    }

    func testShouldUpdateProgress() {
        var tracker = ScrollTracker()

        // Initialize: scrollable distance = 1300
        _ = tracker.update(endPosition: 2000, containerHeight: 700)

        // Small scroll — not enough to trigger update (< 3% threshold)
        let r1 = tracker.update(endPosition: 1990, containerHeight: 700)
        XCTAssertFalse(r1.shouldUpdateProgress)

        // Larger scroll — triggers update (~7% change > 3% threshold)
        let r2 = tracker.update(endPosition: 1900, containerHeight: 700)
        XCTAssertTrue(r2.shouldUpdateProgress)
    }

    func testShortContentAlwaysShowsToolbar() {
        var tracker = ScrollTracker()
        tracker = ScrollTracker()

        // Content shorter than container
        let result = tracker.update(endPosition: 500, containerHeight: 700)
        // initialContentEndPosition won't be set (500 < 700 * 1.2)
        XCTAssertNil(result.readingProgress)
    }

    // MARK: - Short Content Progress

    func testShortScrollableContentReportsProgress() {
        var tracker = ScrollTracker()

        // Content end at 900, container 700 -> scrollable distance 200,
        // far below the 1050pt threshold that keeps the toolbar pinned
        _ = tracker.update(endPosition: 900, containerHeight: 700)

        let result = tracker.update(endPosition: 800, containerHeight: 700)
        XCTAssertEqual(result.readingProgress ?? -1, 0.5, accuracy: 0.01,
                       "Short articles must report real progress, not 0")
        XCTAssertTrue(result.shouldUpdateProgress)
    }

    func testShortScrollableContentReaches100Percent() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 900, containerHeight: 700)

        // Scroll to the very bottom
        let result = tracker.update(endPosition: 700, containerHeight: 700)
        XCTAssertEqual(result.readingProgress ?? -1, 1.0, accuracy: 0.01)
        XCTAssertTrue(result.shouldUpdateProgress, "Reaching the end must be persisted")
    }

    func testFullyVisibleContentReportsFullProgress() {
        var tracker = ScrollTracker()

        // Content was measured while it was taller than the container
        _ = tracker.update(endPosition: 1000, containerHeight: 700)
        // Container grows past the content - the first call after a container change is skipped
        _ = tracker.update(endPosition: 1000, containerHeight: 1100)

        let result = tracker.update(endPosition: 1000, containerHeight: 1100)
        XCTAssertEqual(result.readingProgress ?? -1, 1.0, accuracy: 0.01,
                       "Content that fits on screen is fully read")
        XCTAssertTrue(result.shouldUpdateProgress)
        XCTAssertEqual(result.isToolbarVisible, true)
    }

    func testFullyVisibleContentUpdatesProgressOnlyOnce() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 1000, containerHeight: 700)
        _ = tracker.update(endPosition: 1000, containerHeight: 1100)

        let first = tracker.update(endPosition: 1000, containerHeight: 1100)
        XCTAssertTrue(first.shouldUpdateProgress)

        let second = tracker.update(endPosition: 1000, containerHeight: 1100)
        XCTAssertEqual(second.readingProgress ?? -1, 1.0, accuracy: 0.01)
        XCTAssertFalse(second.shouldUpdateProgress, "100% should only be sent once")
    }

    func testShortContentKeepsToolbarPinned() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 900, containerHeight: 700)

        // Scroll down 150pt - far beyond the 42pt hide threshold, but the toolbar stays
        let result = tracker.update(endPosition: 750, containerHeight: 700)
        XCTAssertEqual(result.isToolbarVisible, true, "Short content keeps the toolbar pinned")
        XCTAssertTrue(tracker.toolbarVisible)

        // Still pinned at the very bottom
        let atEnd = tracker.update(endPosition: 700, containerHeight: 700)
        XCTAssertEqual(atEnd.isToolbarVisible, true)
        XCTAssertTrue(tracker.toolbarVisible)
    }

    // MARK: - Toolbar Visibility

    func testToolbarStartsVisible() {
        let tracker = ScrollTracker()
        XCTAssertTrue(tracker.toolbarVisible)
    }

    func testToolbarHidesOnScrollDown() {
        var tracker = ScrollTracker()

        // Initialize
        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        // Scroll down 500pt — far exceeds the 6% threshold (42pt)
        let result = tracker.update(endPosition: 7500, containerHeight: 700)

        XCTAssertEqual(result.isToolbarVisible, false)
        XCTAssertFalse(tracker.toolbarVisible)
    }

    func testToolbarHidesEarlyInLongArticle() {
        var tracker = ScrollTracker()

        // Long article: 5% of the scrollable distance would be almost 2000pt
        _ = tracker.update(endPosition: 40000, containerHeight: 700)
        for endPosition in stride(from: 39950, through: 39700, by: -50) {
            _ = tracker.update(endPosition: CGFloat(endPosition), containerHeight: 700)
        }

        XCTAssertFalse(tracker.toolbarVisible, "Should hide after a few hundred points, not after 5% of the article")
    }

    func testToolbarDoesNotHideOnSmallScrollDown() {
        var tracker = ScrollTracker()
        tracker.scrollDownThresholdRatio = 0.06

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        // Small scroll down (20pt < 42pt threshold)
        let result = tracker.update(endPosition: 7980, containerHeight: 700)
        XCTAssertNil(result.isToolbarVisible, "Should not hide for small scroll down")
        XCTAssertTrue(tracker.toolbarVisible)
    }

    func testToolbarHidesAfterAccumulatedScrollDown() {
        var tracker = ScrollTracker()
        tracker.scrollDownThresholdRatio = 0.06
        tracker.scrollUpThresholdRatio = 0.12

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        // Scroll down 500pt → hides toolbar
        _ = tracker.update(endPosition: 7500, containerHeight: 700)
        XCTAssertFalse(tracker.toolbarVisible)
        // Scroll up 84pt → shows toolbar (84pt == 12% of 700)
        _ = tracker.update(endPosition: 7584, containerHeight: 700)
        XCTAssertTrue(tracker.toolbarVisible)

        // Accumulate 20 + 25 = 45pt > 42pt threshold → hides again
        let r1 = tracker.update(endPosition: 7564, containerHeight: 700)
        XCTAssertNil(r1.isToolbarVisible, "Should not hide yet — below threshold")
        let r2 = tracker.update(endPosition: 7539, containerHeight: 700)
        XCTAssertEqual(r2.isToolbarVisible, false)
        XCTAssertFalse(tracker.toolbarVisible)
    }

    func testToolbarShowsAfterScrollUpThreshold() {
        var tracker = ScrollTracker()
        tracker.scrollUpThresholdRatio = 0.12

        // Initialize with container = 700 → threshold = 84
        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        // Scroll down to hide toolbar
        _ = tracker.update(endPosition: 7500, containerHeight: 700)
        _ = tracker.update(endPosition: 7000, containerHeight: 700)
        XCTAssertFalse(tracker.toolbarVisible)

        // Scroll up but below threshold
        let r1 = tracker.update(endPosition: 7050, containerHeight: 700)
        XCTAssertNil(r1.isToolbarVisible, "Should not change — below threshold")
        XCTAssertFalse(tracker.toolbarVisible)

        // Scroll up past threshold (cumulative 50 + 50 = 100 > 84)
        let r2 = tracker.update(endPosition: 7100, containerHeight: 700)
        XCTAssertEqual(r2.isToolbarVisible, true)
        XCTAssertTrue(tracker.toolbarVisible)
    }

    func testToolbarSmallScrollUpDoesNotShow() {
        var tracker = ScrollTracker()
        tracker.scrollUpThresholdRatio = 0.12

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        _ = tracker.update(endPosition: 7500, containerHeight: 700)
        _ = tracker.update(endPosition: 7000, containerHeight: 700)
        XCTAssertFalse(tracker.toolbarVisible)

        // Small scroll up (10pt < 84pt threshold)
        let result = tracker.update(endPosition: 7010, containerHeight: 700)
        XCTAssertNil(result.isToolbarVisible)
        XCTAssertFalse(tracker.toolbarVisible)
    }

    func testToolbarShowsAtTop() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        // Scroll down to hide
        _ = tracker.update(endPosition: 7500, containerHeight: 700)
        _ = tracker.update(endPosition: 7000, containerHeight: 700)
        XCTAssertFalse(tracker.toolbarVisible)

        // Scroll back to top (progress ≤ 0.01)
        let result = tracker.update(endPosition: 7990, containerHeight: 700)
        XCTAssertEqual(result.isToolbarVisible, true)
    }

    func testAccumulatedScrollUpResetsOnDirectionChange() {
        var tracker = ScrollTracker()
        tracker.scrollUpThresholdRatio = 0.12

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        _ = tracker.update(endPosition: 7500, containerHeight: 700)
        _ = tracker.update(endPosition: 7000, containerHeight: 700)
        XCTAssertFalse(tracker.toolbarVisible)

        // Scroll up partially
        _ = tracker.update(endPosition: 7050, containerHeight: 700)
        XCTAssertEqual(tracker.accumulatedScrollUp, 50, accuracy: 1)

        // Scroll down — should reset accumulator
        _ = tracker.update(endPosition: 7000, containerHeight: 700)
        XCTAssertEqual(tracker.accumulatedScrollUp, 0, accuracy: 1)
    }

    // MARK: - Container Height Changes

    func testContainerHeightChangeSkipsUpdate() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        _ = tracker.update(endPosition: 7500, containerHeight: 700)

        // Container height changes (toolbar toggle: 700 → 754)
        let result = tracker.update(endPosition: 7450, containerHeight: 754)
        XCTAssertNil(result.readingProgress, "Should skip when container changes")
        XCTAssertNil(result.isToolbarVisible, "Should skip when container changes")
    }

    func testContainerHeightChangeDoesNotInflateInitialPosition() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        let initialBefore = tracker.initialContentEndPosition

        // Container changes — endPosition jumps up
        _ = tracker.update(endPosition: 8100, containerHeight: 754)

        XCTAssertEqual(tracker.initialContentEndPosition, initialBefore,
                       "initialContentEndPosition should not grow from container changes")
    }

    func testResumeNormallyAfterContainerChange() {
        var tracker = ScrollTracker()

        _ = tracker.update(endPosition: 8000, containerHeight: 700)
        _ = tracker.update(endPosition: 7500, containerHeight: 700)

        // Container change — skipped
        _ = tracker.update(endPosition: 7450, containerHeight: 754)

        // Normal scroll continues
        let result = tracker.update(endPosition: 7400, containerHeight: 754)
        XCTAssertNotNil(result.readingProgress, "Should resume tracking after container settles")
    }
}
