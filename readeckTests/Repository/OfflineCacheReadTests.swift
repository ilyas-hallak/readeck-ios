import CoreData
import Testing
@testable import readeck

@Suite("Reading cached articles")
struct OfflineCacheReadTests {
    // SQLite rewrites the whole row on any change, including megabytes of HTML.
    @Test("Reading an article leaves its row untouched")
    func readingDoesNotChangeTheRow() throws {
        let manager = CoreDataManager.inMemory()
        let context = manager.context
        let entity = try context.performAndWait {
            let entity = BookmarkEntity(context: context)
            entity.id = "article"
            entity.htmlContent = "<p>Hello</p>"
            try context.save()
            return entity
        }

        let html = OfflineCacheRepository(coreDataManager: manager).getCachedArticle(id: "article")

        #expect(html == "<p>Hello</p>")
        #expect(context.performAndWait { entity.lastAccessDate } == nil)
    }
}
