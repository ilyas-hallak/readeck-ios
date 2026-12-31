import CoreData
import Foundation

/// One-time cleanup: up to 3.3.1, signing out left the saved articles, labels and the
/// read-aloud queue on the device, so the next account could see them offline.
/// Shared links that were not sent yet stay, nobody was asked about those.
struct RemoveSignedOutAccountData: DataMigration {
    let id = "remove-signed-out-account-data"
    nonisolated(unsafe) var userDefaults: UserDefaults = .standard
    var urlCache: URLCache = .shared

    func run(in context: NSManagedObjectContext) throws {
        guard !userDefaults.bool(forKey: "hasFinishedSetup") else { return }

        for entityName in ["BookmarkEntity", "TagEntity"] {
            try deleteAll(entityName, in: context)
        }
        // Otherwise the next account's first offline sync would count as done.
        try context.fetch(SettingEntity.fetchRequest()).forEach { $0.offlineLastSyncDate = nil }
        userDefaults.removeObject(forKey: "tts_queue")
        urlCache.removeAllCachedResponses()
    }

    /// One at a time, because deleting loads the row and each can hold several MB of HTML.
    private func deleteAll(_ entityName: String, in context: NSManagedObjectContext) throws {
        let request = NSFetchRequest<NSManagedObjectID>(entityName: entityName)
        request.resultType = .managedObjectIDResultType

        for id in try context.fetch(request) {
            try autoreleasepool {
                context.delete(context.object(with: id))
                try context.save()
            }
        }
    }
}
