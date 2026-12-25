import CoreData
import Foundation
import Testing
@testable import readeck

@Suite("AccountDataRepository")
struct AccountDataRepositoryTests {
    private let coreDataManager = CoreDataManager.inMemory()
    private let urlCache = URLCache(memoryCapacity: 1_000_000, diskCapacity: 0)
    private let cachedRequest = URLRequest(url: URL(string: "https://a.example/api/bookmarks/1/article")!)

    private func makeSUT(account: String?) -> AccountDataRepository {
        AccountDataRepository(
            coreDataManager: coreDataManager,
            accountProvider: StubAccountProvider(account),
            urlCache: urlCache
        )
    }

    private func seed() async throws {
        let context = coreDataManager.newBackgroundContext()
        try await context.perform {
            // More than one delete batch.
            for index in 0..<45 {
                let bookmark = BookmarkEntity(context: context)
                bookmark.id = "bm\(index)"
                bookmark.htmlContent = "<p>secret</p>"
            }
            TagEntity(context: context).name = "label"
            for account in [nil, "a", "b"] {
                let article = ArticleURLEntity(context: context)
                article.url = "https://example.com"
                article.account = account
            }
            for account in ["a", "b"] {
                let change = PendingBookmarkChangeEntity(context: context)
                change.account = account
                change.bookmarkId = "bm1"
            }
            let settings = SettingEntity(context: context)
            settings.theme = "dark"
            settings.offlineEnabled = true
            settings.offlineLastSyncDate = Date()
            try context.save()
        }
        let response = URLResponse(url: cachedRequest.url!, mimeType: "text/html", expectedContentLength: 6, textEncodingName: nil)
        urlCache.storeCachedResponse(CachedURLResponse(response: response, data: Data("secret".utf8)), for: cachedRequest)
    }

    private func count(_ entity: String) async throws -> Int {
        let context = coreDataManager.newBackgroundContext()
        return try await context.perform { try context.count(for: NSFetchRequest<NSManagedObject>(entityName: entity)) }
    }

    private func accountsWithChanges() async throws -> [String] {
        let context = coreDataManager.newBackgroundContext()
        return try await context.perform {
            try context.fetch(PendingBookmarkChangeEntity.fetchRequest()).compactMap(\.account).sorted()
        }
    }

    private func accountsWithOfflineBookmarks() async throws -> [String] {
        let context = coreDataManager.newBackgroundContext()
        return try await context.perform {
            try context.fetch(ArticleURLEntity.fetchRequest()).map { $0.account ?? "none" }.sorted()
        }
    }

    @Test("Deletes the account's data, but not app settings or another account's changes")
    func deletesEverythingOfTheAccount() async throws {
        try await seed()

        try await makeSUT(account: "a").deleteAccountData(includingUnsentChanges: true)

        #expect(try await count("BookmarkEntity") == 0)
        #expect(try await count("TagEntity") == 0)
        #expect(try await accountsWithOfflineBookmarks() == ["b"])
        #expect(try await accountsWithChanges() == ["b"])
        #expect(urlCache.cachedResponse(for: cachedRequest) == nil)

        let context = coreDataManager.newBackgroundContext()
        try await context.perform {
            let settings = try #require(try context.fetch(SettingEntity.fetchRequest()).first)
            #expect(settings.theme == "dark")
            #expect(settings.offlineEnabled)
            #expect(settings.offlineLastSyncDate == nil)
        }
    }

    @Test("Keeps what the server does not have yet when asked to")
    func keepsUnsentChanges() async throws {
        try await seed()

        try await makeSUT(account: "a").deleteAccountData(includingUnsentChanges: false)

        #expect(try await count("BookmarkEntity") == 0)
        // The one without an account now belongs to the account that signed out.
        #expect(try await accountsWithOfflineBookmarks() == ["a", "a", "b"])
        #expect(try await accountsWithChanges() == ["a", "b"])
    }
}
