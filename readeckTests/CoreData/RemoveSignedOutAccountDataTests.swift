import CoreData
import Foundation
import Testing
@testable import readeck

@Suite("Leftover data of a signed-out account")
struct RemoveSignedOutAccountDataTests {
    @Test("Saved articles and labels only go when nobody is signed in", arguments: [true, false])
    func removesOnlyWhenSignedOut(isSignedIn: Bool) throws {
        let context = CoreDataManager.inMemory().context
        let defaults = makeIsolatedUserDefaults()
        defaults.set(isSignedIn, forKey: "hasFinishedSetup")
        defaults.set(Data(), forKey: "tts_queue")
        try context.performAndWait {
            let settings = SettingEntity(context: context)
            settings.offlineLastSyncDate = Date()
            settings.fontSize = "large"
            for entityName in ["BookmarkEntity", "TagEntity", "ArticleURLEntity"] {
                NSEntityDescription.insertNewObject(forEntityName: entityName, into: context)
            }
            try context.save()

            let migration = RemoveSignedOutAccountData(userDefaults: defaults, urlCache: URLCache())
            try migration.run(in: context)

            #expect(try count("BookmarkEntity", in: context) == (isSignedIn ? 1 : 0))
            #expect(try count("TagEntity", in: context) == (isSignedIn ? 1 : 0))
            #expect(try count("ArticleURLEntity", in: context) == 1)
            #expect(settings.fontSize == "large")
            #expect((settings.offlineLastSyncDate == nil) != isSignedIn)
            #expect((defaults.data(forKey: "tts_queue") == nil) != isSignedIn)
        }
    }

    private func count(_ entityName: String, in context: NSManagedObjectContext) throws -> Int {
        try context.count(for: NSFetchRequest<NSManagedObject>(entityName: entityName))
    }
}
