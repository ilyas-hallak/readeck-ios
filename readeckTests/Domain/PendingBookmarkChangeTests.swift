import Testing
import Foundation
@testable import readeck

@Suite("PendingBookmarkChange merge rules")
struct PendingBookmarkChangeTests {

    private func bookmark(isArchived: Bool = false, isMarked: Bool = false, readProgress: Int = 0, labels: [String] = []) -> Bookmark {
        Bookmark(
            id: "bm1",
            title: "Title",
            url: "https://example.com",
            href: "https://api.example.com/bookmarks/bm1",
            description: "",
            authors: [],
            created: "",
            published: nil,
            updated: "",
            siteName: "example.com",
            site: "https://example.com",
            readingTime: 5,
            wordCount: 100,
            hasArticle: true,
            isArchived: isArchived,
            isDeleted: false,
            isMarked: isMarked,
            labels: labels,
            lang: "en",
            loaded: true,
            readProgress: readProgress,
            documentType: "article",
            state: 0,
            textDirection: "ltr",
            type: "article",
            resources: BookmarkResources(article: nil, icon: nil, image: nil, log: nil, props: nil, thumbnail: nil)
        )
    }

    // MARK: - Progress

    @Test("Progress without a reset keeps the higher value")
    func progressKeepsMax() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.progress(40, anchor: "a"))
        change = change.merging(.progress(20, anchor: "b"))

        #expect(change.readProgress == 40)
        #expect(change.readAnchor == "a")
    }

    @Test("A higher progress replaces the anchor too")
    func progressGrowthUpdatesAnchor() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.progress(20, anchor: "a"))
        change = change.merging(.progress(60, anchor: "b"))

        #expect(change.readProgress == 60)
        #expect(change.readAnchor == "b")
    }

    @Test("Reset beats the max rule: progress after a reset is taken as-is")
    func resetThenLowerProgressIsTakenDirectly() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.progress(80, anchor: "a"))
        change = change.merging(.resetProgress)
        change = change.merging(.progress(10, anchor: "b"))

        #expect(change.readProgress == 10)
        #expect(change.readAnchor == "b")
        #expect(change.overridesServerProgress)
    }

    @Test("Reset sets progress to zero and drops the anchor")
    func resetZeroesProgress() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.progress(50, anchor: "a"))
        change = change.merging(.resetProgress)

        #expect(change.readProgress == 0)
        #expect(change.readAnchor == nil)
    }

    // MARK: - Archive / favorite

    @Test("Archive and favorite always take the latest value")
    func archiveAndFavoriteTakeLastValue() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.archive(true))
        change = change.merging(.archive(false))
        change = change.merging(.favorite(true))

        #expect(change.isArchived == false)
        #expect(change.isMarked == true)
    }

    // MARK: - Labels

    @Test("Adding then removing the same label cancels out")
    func addThenRemoveCancelsOut() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.addLabels(["tech"]))
        change = change.merging(.removeLabels(["tech"]))

        #expect(change.addedLabels.isEmpty)
        #expect(change.removedLabels.isEmpty)
        #expect(change.isNoop)
    }

    @Test("Removing then adding the same label cancels out")
    func removeThenAddCancelsOut() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.removeLabels(["tech"]))
        change = change.merging(.addLabels(["tech"]))

        #expect(change.addedLabels.isEmpty)
        #expect(change.removedLabels.isEmpty)
    }

    @Test("An archive alone is not a no-op")
    func archiveIsNotNoop() {
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true))
        #expect(!change.isNoop)
    }

    // MARK: - Overlay

    @Test("Overlay applies archive, favorite and label changes to a bookmark")
    func overlayAppliesToBookmark() {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.archive(true))
        change = change.merging(.favorite(true))
        change = change.merging(.addLabels(["tech"]))
        change = change.merging(.removeLabels(["news"]))

        let result = change.applied(to: bookmark(isArchived: false, isMarked: false, labels: ["news", "misc"]))

        #expect(result.isArchived)
        #expect(result.isMarked)
        #expect(result.labels == ["misc", "tech"])
    }

    @Test("Overlay without a reset uses the max of local and server progress")
    func overlayProgressUsesMaxWithoutReset() {
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.progress(30, anchor: "a"))

        let result = change.applied(to: bookmark(readProgress: 70))

        #expect(result.readProgress == 70)
    }

    @Test("Overlay after a reset uses the local value even if it is lower")
    func overlayProgressUsesLocalAfterReset() {
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.resetProgress)

        let result = change.applied(to: bookmark(readProgress: 70))

        #expect(result.readProgress == 0)
    }

    @Test("Overlay applies to a BookmarkDetail the same way")
    func overlayAppliesToDetail() {
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true))
        let detail = BookmarkDetail(
            id: "bm1", title: "Title", url: "https://example.com", description: "", siteName: "example.com",
            authors: [], created: "", updated: "", wordCount: 0, readingTime: 0, hasArticle: true, loaded: true,
            isMarked: false, isArchived: false, labels: [], thumbnailUrl: "", imageUrl: "", lang: "en", readProgress: 0
        )

        let result = change.applied(to: detail)

        #expect(result.isArchived)
    }

    // MARK: - Update request

    @Test("No fields queued produces no request")
    func noFieldsProducesNoRequest() {
        let change = PendingBookmarkChange(bookmarkId: "bm1")
        #expect(change.updateRequest(serverProgress: 10) == nil)
    }

    @Test("Progress below the server value is dropped by the max rule")
    func progressBelowServerValueIsDropped() {
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.progress(20, anchor: "a"))
        #expect(change.updateRequest(serverProgress: 50) == nil)
    }

    @Test("Progress above the server value is sent")
    func progressAboveServerValueIsSent() {
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.progress(80, anchor: "a"))
        let request = change.updateRequest(serverProgress: 50)
        #expect(request?.readProgress == 80)
        #expect(request?.readAnchor == "a")
    }

    @Test("A reset is sent even though zero is not above the server value")
    func resetIsSentDespiteBeingLower() {
        let change = PendingBookmarkChange(bookmarkId: "bm1").merging(.resetProgress)
        let request = change.updateRequest(serverProgress: 50)
        #expect(request?.readProgress == 0)
    }

    @Test("Archive, favorite and labels are forwarded as queued")
    func archiveFavoriteAndLabelsAreForwarded() throws {
        var change = PendingBookmarkChange(bookmarkId: "bm1")
        change = change.merging(.archive(true))
        change = change.merging(.favorite(false))
        change = change.merging(.addLabels(["tech"]))
        change = change.merging(.removeLabels(["news"]))

        let request = try #require(change.updateRequest(serverProgress: nil))

        #expect(request.isArchived == true)
        #expect(request.isMarked == false)
        #expect(request.addLabels == ["tech"])
        #expect(request.removeLabels == ["news"])
    }
}
