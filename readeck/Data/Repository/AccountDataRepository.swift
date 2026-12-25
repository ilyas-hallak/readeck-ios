import CoreData
import Foundation

final class AccountDataRepository: PAccountDataRepository {
    private static let batchSize = 20

    private let coreDataManager: CoreDataManager
    private let accountProvider: PCurrentAccountProvider
    private let urlCache: URLCache

    init(
        coreDataManager: CoreDataManager = .shared,
        accountProvider: PCurrentAccountProvider,
        urlCache: URLCache = .shared
    ) {
        self.coreDataManager = coreDataManager
        self.accountProvider = accountProvider
        self.urlCache = urlCache
    }

    func deleteAccountData(includingUnsentChanges: Bool) async throws {
        let account = accountProvider.currentAccount()
        let context = coreDataManager.newBackgroundContext()

        try await context.perform {
            for entity in ["BookmarkEntity", "TagEntity"] {
                try Self.deleteAll(entity, in: context)
            }
            if includingUnsentChanges {
                try Self.deleteAll("ArticleURLEntity", where: ArticleURLEntity.ownedPredicate(account: account), in: context)
                // Another account's changes stay, nobody was asked about those.
                if let account {
                    try Self.deleteAll("PendingBookmarkChangeEntity", where: NSPredicate(format: "account == %@", account), in: context)
                }
            } else if let account {
                try Self.bindOfflineBookmarks(to: account, in: context)
            }
            try Self.resetLastSyncDate(in: context)
        }

        // The URL cache holds server answers, so article texts and lists as well.
        urlCache.removeAllCachedResponses()
    }

    /// In small batches, because deleting loads the rows and each can hold several MB of HTML.
    private static func deleteAll(_ entityName: String, where predicate: NSPredicate? = nil, in context: NSManagedObjectContext) throws {
        let request = NSFetchRequest<NSManagedObjectID>(entityName: entityName)
        request.predicate = predicate
        request.resultType = .managedObjectIDResultType
        let ids = try context.fetch(request)

        for start in stride(from: 0, to: ids.count, by: batchSize) {
            try autoreleasepool {
                ids[start..<min(start + batchSize, ids.count)].forEach { context.delete(context.object(with: $0)) }
                try context.save()
                context.reset()
            }
        }
    }

    /// Otherwise the next account would send them as its own.
    private static func bindOfflineBookmarks(to account: String, in context: NSManagedObjectContext) throws {
        let request: NSFetchRequest<ArticleURLEntity> = ArticleURLEntity.fetchRequest()
        request.predicate = NSPredicate(format: "account == nil")
        try context.fetch(request).forEach { $0.account = account }
        if context.hasChanges { try context.save() }
    }

    /// Otherwise the next account's first sync would count as done.
    private static func resetLastSyncDate(in context: NSManagedObjectContext) throws {
        let request: NSFetchRequest<SettingEntity> = SettingEntity.fetchRequest()
        try context.fetch(request).forEach { $0.offlineLastSyncDate = nil }
        if context.hasChanges { try context.save() }
    }
}
