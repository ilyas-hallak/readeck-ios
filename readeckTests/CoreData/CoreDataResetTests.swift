import CoreData
import Foundation
import Testing
@testable import readeck

@Suite("Core Data Reset Tests")
struct CoreDataResetTests {
    /// The reset works on the store file, so an in-memory store would not prove much.
    private func makeManager(storeURL: URL) -> CoreDataManager {
        let container = NSPersistentContainer(name: "readeck", managedObjectModel: TestCoreDataModel.shared)
        container.persistentStoreDescriptions = [NSPersistentStoreDescription(url: storeURL)]
        container.loadPersistentStores { _, error in
            precondition(error == nil, "Store failed to load: \(String(describing: error))")
        }
        return CoreDataManager(container: container)
    }

    private func addTag(named name: String, to manager: CoreDataManager) throws {
        let context = manager.newBackgroundContext()
        try context.performAndWait {
            let tag = TagEntity(context: context)
            tag.name = name
            try context.save()
        }
    }

    private func tagNames(in manager: CoreDataManager) throws -> [String] {
        let context = manager.context
        return try context.performAndWait {
            let request: NSFetchRequest<TagEntity> = TagEntity.fetchRequest()
            return try context.fetch(request).compactMap(\.name)
        }
    }

    @Test("A reset deletes the data and leaves a store that still works")
    func resetLeavesAWorkingStore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("readeck.sqlite")

        let manager = makeManager(storeURL: storeURL)
        try addTag(named: "old", to: manager)
        #expect(try tagNames(in: manager) == ["old"])

        try manager.resetDatabase()
        #expect(try tagNames(in: manager).isEmpty)

        try addTag(named: "new", to: manager)
        #expect(try tagNames(in: manager) == ["new"])

        // What is written after the reset has to be on disk for the next launch.
        #expect(try tagNames(in: makeManager(storeURL: storeURL)) == ["new"])
    }
}
