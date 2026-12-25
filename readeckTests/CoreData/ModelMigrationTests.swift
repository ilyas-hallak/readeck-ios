import Testing
import Foundation
import CoreData
@testable import readeck

@Suite("Core Data model migration")
struct ModelMigrationTests {

    /// Plain `NSManagedObject`s, so the old model does not claim the entity classes other tests use.
    private func oldModel(named name: String) throws -> NSManagedObjectModel {
        let url = try #require(Bundle.main.url(forResource: name, withExtension: "mom", subdirectory: "readeck.momd"))
        let model = try #require(NSManagedObjectModel(contentsOf: url))
        for entity in model.entities {
            entity.managedObjectClassName = NSStringFromClass(NSManagedObject.self)
        }
        return model
    }

    private func openStore(at url: URL, model: NSManagedObjectModel) throws -> NSPersistentContainer {
        let container = NSPersistentContainer(name: "readeck", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: url)
        description.setOption(true as NSNumber, forKey: NSMigratePersistentStoresAutomaticallyOption)
        description.setOption(true as NSNumber, forKey: NSInferMappingModelAutomaticallyOption)
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        return container
    }

    private func close(_ container: NSPersistentContainer) throws {
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }

    private func makeStoreURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("readeck.sqlite")
    }

    @Test("Cached articles survive the update from every older model", arguments: ["readeck", "readeck 2", "readeck 3"])
    func cachedArticleSurvives(modelName: String) throws {
        let url = try makeStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let old = try openStore(at: url, model: oldModel(named: modelName))
        try old.viewContext.performAndWait {
            let article = NSEntityDescription.insertNewObject(forEntityName: "BookmarkEntity", into: old.viewContext)
            article.setValue("bm1", forKey: "id")
            article.setValue("<p>Text</p>", forKey: "htmlContent")
            try old.viewContext.save()
        }
        try close(old)

        let migrated = try openStore(at: url, model: TestCoreDataModel.shared)

        try migrated.viewContext.performAndWait {
            let article = try #require(migrated.viewContext.fetch(BookmarkEntity.fetchRequest()).first)
            #expect(article.id == "bm1")
            #expect(article.htmlContent == "<p>Text</p>")
            #expect(article.labels == nil)
        }
        try close(migrated)
    }

    @Test("A queued change from model 2 survives without an account and is sent once the bookmark is confirmed")
    func queuedChangeSurvives() async throws {
        let url = try makeStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let old = try openStore(at: url, model: oldModel(named: "readeck 2"))
        try old.viewContext.performAndWait {
            let entry = NSEntityDescription.insertNewObject(forEntityName: "PendingBookmarkChangeEntity", into: old.viewContext)
            entry.setValue("bm1", forKey: "bookmarkId")
            entry.setValue(try JSONEncoder().encode(PendingBookmarkChange(bookmarkId: "bm1").merging(.archive(true))), forKey: "payload")
            entry.setValue(Date(), forKey: "updatedAt")
            try old.viewContext.save()
        }
        try close(old)

        let migrated = try openStore(at: url, model: TestCoreDataModel.shared)
        let server = StubSyncServer()
        let sut = PendingBookmarkChangesRepository(
            coreDataManager: CoreDataManager(container: migrated),
            bookmarksRepository: server,
            networkMonitorRepository: MockNetworkMonitorRepository(),
            accountProvider: StubAccountProvider("me@https://a.example")
        )
        let count = try migrated.viewContext.performAndWait {
            try migrated.viewContext.count(for: PendingBookmarkChangeEntity.fetchRequest())
        }
        #expect(count == 1)

        await sut.sync()

        #expect(server.updateCalls.map(\.id) == ["bm1"])
        #expect(server.updateCalls.first?.request.isArchived == true)
        try close(migrated)
    }
}
