import Foundation
import CoreData

final class OfflineBookmarkManager: Sendable {
    static let shared = OfflineBookmarkManager()

    private let coreDataManager: CoreDataManager
    private let accountProvider: PCurrentAccountProvider

    init(coreDataManager: CoreDataManager = .shared, accountProvider: PCurrentAccountProvider = KeychainAccountProvider()) {
        self.coreDataManager = coreDataManager
        self.accountProvider = accountProvider
    }

    // MARK: - Core Data Stack for Share Extension

    var context: NSManagedObjectContext {
        coreDataManager.context
    }

    // MARK: - Offline Storage Methods

    func saveOfflineBookmark(url: String, title: String = "", tags: [String] = [], html: String? = nil) -> Bool {
        let tagsString = tags.joined(separator: ",")
        let account = accountProvider.currentAccount()

        do {
            try context.safePerform { [weak self] in
                guard let self else { return }

                // Check if URL already exists offline
                let fetchRequest: NSFetchRequest<ArticleURLEntity> = ArticleURLEntity.fetchRequest()
                fetchRequest.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                    NSPredicate(format: "url == %@", url),
                    ArticleURLEntity.ownedPredicate(account: account)
                ])

                let existingEntities = try self.context.fetch(fetchRequest)
                if let existingEntity = existingEntities.first {
                    // Update existing entry
                    existingEntity.account = account
                    existingEntity.tags = tagsString
                    existingEntity.title = title
                    existingEntity.html = html
                } else {
                    // Create new entry
                    let entity = ArticleURLEntity(context: self.context)
                    entity.id = UUID()
                    entity.account = account
                    entity.url = url
                    entity.title = title
                    entity.tags = tagsString
                    entity.html = html
                }

                try self.context.save()
                print("Bookmark saved offline: \(url)")
            }
            return true
        } catch {
            print("Failed to save offline bookmark: \(error)")
            return false
        }
    }

    func getTags() async -> [String] {
        let backgroundContext = coreDataManager.newBackgroundContext()

        do {
            return try await backgroundContext.perform {
                let fetchRequest: NSFetchRequest<TagEntity> = TagEntity.fetchRequest()
                fetchRequest.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]

                let tagEntities = try backgroundContext.fetch(fetchRequest)
                return tagEntities.compactMap(\.name)
            }
        } catch {
            print("Failed to fetch tags: \(error)")
            return []
        }
    }

    func saveTags(_ tags: [String]) async {
        let backgroundContext = coreDataManager.newBackgroundContext()

        do {
            try await backgroundContext.perform {
                // Batch fetch existing tags
                let fetchRequest: NSFetchRequest<TagEntity> = TagEntity.fetchRequest()
                fetchRequest.propertiesToFetch = ["name"]

                let existingEntities = try backgroundContext.fetch(fetchRequest)
                let existingNames = Set(existingEntities.compactMap(\.name))

                // Only insert new tags
                var insertCount = 0
                for tag in tags where !existingNames.contains(tag) {
                    let entity = TagEntity(context: backgroundContext)
                    entity.name = tag
                    entity.count = 0
                    insertCount += 1
                }

                // Only save if there are new tags
                if insertCount > 0 {
                    try backgroundContext.save()
                    print("Saved \(insertCount) new tags to Core Data")
                }
            }
        } catch {
            print("Failed to save tags: \(error)")
        }
    }

    func saveTagsWithCount(_ tags: [BookmarkLabelDto]) async {
        let backgroundContext = coreDataManager.newBackgroundContext()

        do {
            try await backgroundContext.perform {
                // Batch fetch existing tags
                let fetchRequest: NSFetchRequest<TagEntity> = TagEntity.fetchRequest()
                fetchRequest.propertiesToFetch = ["name"]

                let existingEntities = try backgroundContext.fetch(fetchRequest)
                var existingByName: [String: TagEntity] = [:]
                for entity in existingEntities {
                    if let name = entity.name {
                        existingByName[name] = entity
                    }
                }

                // Insert or update tags
                var insertCount = 0
                var updateCount = 0
                for tag in tags {
                    if let existing = existingByName[tag.name] {
                        // Update count if changed
                        if existing.count != tag.count {
                            existing.count = Int32(tag.count)
                            updateCount += 1
                        }
                    } else {
                        // Insert new tag
                        let entity = TagEntity(context: backgroundContext)
                        entity.name = tag.name
                        entity.count = Int32(tag.count)
                        insertCount += 1
                    }
                }

                // Only save if there are changes
                if insertCount > 0 || updateCount > 0 {
                    try backgroundContext.save()
                    print("Saved \(insertCount) new tags and updated \(updateCount) tags to Core Data")
                }
            }
        } catch {
            print("Failed to save tags with count: \(error)")
        }
    }
}
