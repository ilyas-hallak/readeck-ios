import CoreData
import Foundation
import Kingfisher

/// One-time cleanup: up to 3.3.1, signing out left the saved articles, labels, images and
/// the read-aloud queue on the device, so the next account could see them offline.
/// Shared links that were not sent yet stay, nobody was asked about those.
struct RemoveSignedOutAccountData: DataMigration {
    let id = "remove-signed-out-account-data"
    nonisolated(unsafe) var userDefaults: UserDefaults = .standard
    var clearCaches: @MainActor @Sendable () -> Void = Self.clearSharedCaches

    func run(in context: NSManagedObjectContext) throws {
        // Signing out always stores false. A missing value says nothing, so keep everything.
        guard userDefaults.object(forKey: "hasFinishedSetup") as? Bool == false else { return }

        for entityName in ["BookmarkEntity", "TagEntity"] {
            try deleteAll(entityName, in: context)
        }
        // Otherwise the next account's first offline sync would count as done.
        try context.fetch(SettingEntity.fetchRequest()).forEach { $0.offlineLastSyncDate = nil }
        // The view context runs on the main queue.
        MainActor.assumeIsolated { clearCaches() }
    }

    /// Clears the queue itself, it may already be loaded and would store its items again.
    @MainActor
    private static func clearSharedCaches() {
        SpeechQueue.shared.clear()
        KingfisherManager.shared.cache.clearCache()
        URLCache.shared.removeAllCachedResponses()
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
