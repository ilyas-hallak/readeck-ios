import CoreData
import Foundation
import Testing
@testable import readeck

@Suite("Leftover data of a signed-out account")
@MainActor
struct RemoveSignedOutAccountDataTests {
    @Test("Saved articles and labels only go after signing out", arguments: [true, false, nil])
    // swiftlint:disable:next discouraged_optional_boolean
    func removesOnlyWhenSignedOut(hasFinishedSetup: Bool?) throws {
        let isKept = hasFinishedSetup != false
        let caches = CacheSpy()
        let context = CoreDataManager.inMemory().context
        let defaults = makeIsolatedUserDefaults()
        defaults.set(hasFinishedSetup, forKey: "hasFinishedSetup")
        try context.performAndWait {
            let settings = SettingEntity(context: context)
            settings.offlineLastSyncDate = Date()
            settings.fontSize = "large"
            for entityName in ["BookmarkEntity", "TagEntity", "ArticleURLEntity"] {
                NSEntityDescription.insertNewObject(forEntityName: entityName, into: context)
            }
            try context.save()

            let migration = RemoveSignedOutAccountData(userDefaults: defaults) { caches.isCleared = true }
            try migration.run(in: context)

            #expect(try count("BookmarkEntity", in: context) == (isKept ? 1 : 0))
            #expect(try count("TagEntity", in: context) == (isKept ? 1 : 0))
            #expect(try count("ArticleURLEntity", in: context) == 1)
            #expect(settings.fontSize == "large")
            #expect((settings.offlineLastSyncDate != nil) == isKept)
        }
        #expect(caches.isCleared != isKept)
    }

    private func count(_ entityName: String, in context: NSManagedObjectContext) throws -> Int {
        try context.count(for: NSFetchRequest<NSManagedObject>(entityName: entityName))
    }
}

@MainActor
private final class CacheSpy {
    var isCleared = false
}
