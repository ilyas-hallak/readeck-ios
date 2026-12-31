import CoreData
import Foundation
import Testing
@testable import readeck

@Suite("Highlights in the offline copy")
struct CachedHighlightsTests {
    private let coreDataManager = CoreDataManager.inMemory()
    private let html = #"""
    <img src="data:image/jpeg;base64,AAAA"><rd-annotation data-annotation-id-value="a" data-annotation-color="red">x</rd-annotation>
    """#

    private func seed(html: String?) async throws {
        let context = coreDataManager.newBackgroundContext()
        try await context.perform {
            let bookmark = BookmarkEntity(context: context)
            bookmark.id = "1"
            bookmark.title = "Title"
            bookmark.htmlContent = html
            bookmark.cacheSize = 1
            try context.save()
        }
    }

    /// Size and content of the offline copy, read past the view context's cache.
    private func storedCopy() async throws -> (html: String?, size: Int64) {
        let context = coreDataManager.newBackgroundContext()
        return try await context.perform {
            let rows = try context.fetch(BookmarkEntity.fetchRequest())
            #expect(rows.count == 1)
            return (rows.first?.htmlContent, rows.first?.cacheSize ?? 0)
        }
    }

    @Test("A changed highlight ends up in the offline copy, which keeps its images")
    func updatesHighlight() async throws {
        try await seed(html: html)
        let sut = OfflineCacheRepository(coreDataManager: coreDataManager)
        // Read first, like the reader does, so a stale object would show.
        #expect(sut.getCachedArticle(id: "1") == html)

        try await sut.updateHighlights([HighlightStyle(.stub(color: "blue", note: "Check"))], inCachedArticle: "1")

        let stored = try await storedCopy()
        let updated = try #require(stored.html)
        #expect(updated.contains(#"data-annotation-color="blue">x"#))
        #expect(updated.contains(#"title="Check""#))
        #expect(updated.contains("data:image/jpeg;base64,AAAA"))
        #expect(stored.size == Int64(updated.utf8.count))
    }

    @Test("Nothing is written when the highlight already looks like that")
    func skipsEqualContent() async throws {
        try await seed(html: html)

        try await OfflineCacheRepository(coreDataManager: coreDataManager)
            .updateHighlights([HighlightStyle(.stub(color: "red"))], inCachedArticle: "1")

        let stored = try await storedCopy()
        #expect(stored.html == html)
        // A write would have corrected the size.
        #expect(stored.size == 1)
    }

    @Test("An article without an offline copy does not get one")
    func ignoresUncachedArticle() async throws {
        try await seed(html: nil)
        let sut = OfflineCacheRepository(coreDataManager: coreDataManager)

        try await sut.updateHighlights([HighlightStyle(.stub(color: "blue"))], inCachedArticle: "1")
        try await sut.updateHighlights([HighlightStyle(.stub(color: "blue"))], inCachedArticle: "unknown")

        #expect(try await storedCopy().html == nil)
    }
}
