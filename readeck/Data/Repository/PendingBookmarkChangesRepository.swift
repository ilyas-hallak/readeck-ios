import Foundation
import CoreData
@preconcurrency import Combine
import Synchronization

/// Queues bookmark changes made while offline (or while the server is unreachable)
/// and pushes them out once a connection is available again.
final class PendingBookmarkChangesRepository: PPendingBookmarkChangesRepository {
    private let coreDataManager: CoreDataManager
    private let bookmarksRepository: PBookmarksRepository
    private let logger = Logger.sync

    private let canSyncNow = Mutex(false)
    // Every sync() call chains a fresh pass after whatever is already queued, so concurrent
    // callers (enqueue, connectivity coming back, app resume) never skip or race each other,
    // and each caller's `await` only resolves once a pass started at-or-after its call is done.
    private let latestSync = Mutex<Task<Void, Never>?>(nil)
    // Set once in init and only released with self.
    nonisolated(unsafe) private var subscription: AnyCancellable?

    init(
        coreDataManager: CoreDataManager = .shared,
        bookmarksRepository: PBookmarksRepository,
        networkMonitorRepository: PNetworkMonitorRepository
    ) {
        self.coreDataManager = coreDataManager
        self.bookmarksRepository = bookmarksRepository

        subscription = Publishers.CombineLatest(
            networkMonitorRepository.isConnected,
            networkMonitorRepository.isForcedOffline
        )
        .map { isConnected, isForcedOffline in isConnected && !isForcedOffline }
        .removeDuplicates()
        // Tag each value with its position, so the sink can tell the snapshot taken at
        // subscription time (#1) from a real transition afterwards (network back, server
        // back, "Go Online"). Only a real transition triggers a sync; just constructing this
        // repository never touches Core Data or the network on its own.
        .scan((position: 0, canSync: false)) { previous, canSync in (previous.position + 1, canSync) }
        .sink { [weak self] state in
            guard let self else { return }
            self.canSyncNow.withLock { $0 = state.canSync }
            guard state.canSync, state.position > 1 else { return }
            Task { [weak self] in await self?.sync() }
        }
    }

    // MARK: - Enqueue

    func enqueue(_ change: BookmarkChange, bookmarkId: String) async throws {
        let context = coreDataManager.context
        try await context.perform { [weak self] in
            guard let self else { return }

            let entity = try self.findOrCreateEntity(for: bookmarkId, in: context)
            let current = entity.payload
                .flatMap { try? JSONDecoder().decode(PendingBookmarkChange.self, from: $0) }
                ?? PendingBookmarkChange(bookmarkId: bookmarkId)
            let merged = current.merging(change)

            entity.bookmarkId = bookmarkId
            entity.payload = try JSONEncoder().encode(merged)
            entity.updatedAt = Date()

            self.applyToCache(merged, in: context)
            try context.save()
        }

        Self.post(.pendingBookmarkChangesDidChange)
        Task { await sync() }
    }

    // MARK: - Reading the queue

    func pendingChanges() async -> [String: PendingBookmarkChange] {
        let context = coreDataManager.context
        return await context.perform {
            let entities = (try? context.fetch(PendingBookmarkChangeEntity.fetchRequest())) ?? []
            var result: [String: PendingBookmarkChange] = [:]
            for entity in entities {
                guard let bookmarkId = entity.bookmarkId,
                      let payload = entity.payload,
                      let change = try? JSONDecoder().decode(PendingBookmarkChange.self, from: payload) else { continue }
                result[bookmarkId] = change
            }
            return result
        }
    }

    func pendingCount() async -> Int {
        let context = coreDataManager.context
        return await context.perform {
            (try? context.count(for: PendingBookmarkChangeEntity.fetchRequest())) ?? 0
        }
    }

    // MARK: - Sync

    func sync() async {
        let myTask: Task<Void, Never> = latestSync.withLock { slot in
            let previous = slot
            let task = Task { [weak self] in
                _ = await previous?.value
                await self?.runSyncPass()
            }
            slot = task
            return task
        }
        await myTask.value
    }

    private struct Entry {
        let bookmarkId: String
        let change: PendingBookmarkChange
        let updatedAt: Date
    }

    private enum SyncOutcome {
        case success
        case keep
        case discard
        case connectivityFailure
    }

    private func runSyncPass() async {
        guard canSyncNow.withLock({ $0 }) else { return }

        let context = coreDataManager.context
        let entries: [Entry] = await context.perform {
            let entities = (try? context.fetch(PendingBookmarkChangeEntity.fetchRequest())) ?? []
            return entities.compactMap { entity -> Entry? in
                guard let bookmarkId = entity.bookmarkId,
                      let payload = entity.payload,
                      let change = try? JSONDecoder().decode(PendingBookmarkChange.self, from: payload),
                      let updatedAt = entity.updatedAt else { return nil }
                return Entry(bookmarkId: bookmarkId, change: change, updatedAt: updatedAt)
            }
        }

        for entry in entries {
            guard canSyncNow.withLock({ $0 }) else { return }

            switch await syncEntry(entry.change) {
            case .connectivityFailure:
                logger.warning("Pending change sync stopped, server unreachable")
                return
            case .keep:
                continue
            case .discard:
                logger.error("Discarding pending change for bookmark \(entry.bookmarkId) after a permanent server error")
                await deleteIfUnchanged(bookmarkId: entry.bookmarkId, expectedUpdatedAt: entry.updatedAt)
            case .success:
                await deleteIfUnchanged(bookmarkId: entry.bookmarkId, expectedUpdatedAt: entry.updatedAt)
                if entry.change.isArchived != nil {
                    Self.post(.bookmarkArchiveStateSynced)
                }
            }
        }
    }

    private func syncEntry(_ change: PendingBookmarkChange) async -> SyncOutcome {
        var serverProgress: Int?
        if change.readProgress != nil, !change.overridesServerProgress {
            do {
                serverProgress = try await bookmarksRepository.fetchBookmark(id: change.bookmarkId).readProgress
            } catch {
                return classify(error)
            }
        }

        // Nothing left to send once the max-rule drops the only queued field.
        guard let request = change.updateRequest(serverProgress: serverProgress) else {
            return .success
        }

        do {
            try await bookmarksRepository.updateBookmark(id: change.bookmarkId, updateRequest: request)
            return .success
        } catch {
            return classify(error)
        }
    }

    private func classify(_ error: Error) -> SyncOutcome {
        if error is URLError { return .connectivityFailure }
        if let apiError = error as? APIError {
            switch apiError {
            case .serverError(let statusCode), .serverErrorWithMessage(let statusCode, _):
                return isPermanent(statusCode) ? .discard : .keep
            case .invalidURL, .invalidResponse, .endpointNotAvailable:
                return .keep
            }
        }
        return .keep
    }

    /// Session, permission, timeout and rate limit errors say nothing about the change itself.
    private func isPermanent(_ statusCode: Int) -> Bool {
        (400..<500).contains(statusCode) && ![401, 403, 408, 429].contains(statusCode)
    }

    private func deleteIfUnchanged(bookmarkId: String, expectedUpdatedAt: Date) async {
        let context = coreDataManager.context
        await context.perform {
            let fetchRequest: NSFetchRequest<PendingBookmarkChangeEntity> = PendingBookmarkChangeEntity.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "bookmarkId == %@", bookmarkId)
            fetchRequest.fetchLimit = 1
            guard let entity = (try? context.fetch(fetchRequest))?.first else { return }
            // A newer change may have arrived while this one was in flight; that one stays.
            guard entity.updatedAt == expectedUpdatedAt else { return }
            context.delete(entity)
            try? context.save()
        }
        Self.post(.pendingBookmarkChangesDidChange)
    }

    /// Observers (e.g. `BookmarksViewModel`) assume this notification arrives on the main
    /// thread, like every other UI-facing notification in the app; this type's own methods
    /// run on whatever thread or Task called them, so posting has to hop to main explicitly.
    private static func post(_ name: Notification.Name) {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: name, object: nil)
        }
    }

    // MARK: - Helpers

    private func findOrCreateEntity(for bookmarkId: String, in context: NSManagedObjectContext) throws -> PendingBookmarkChangeEntity {
        let fetchRequest: NSFetchRequest<PendingBookmarkChangeEntity> = PendingBookmarkChangeEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "bookmarkId == %@", bookmarkId)
        fetchRequest.fetchLimit = 1
        return try context.fetch(fetchRequest).first ?? PendingBookmarkChangeEntity(context: context)
    }

    /// Reflects the merged change onto the cached `BookmarkEntity`, if any, so the
    /// offline cache and reader show it right away, without waiting for a sync.
    private func applyToCache(_ pending: PendingBookmarkChange, in context: NSManagedObjectContext) {
        let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", pending.bookmarkId)
        fetchRequest.fetchLimit = 1
        guard let entity = (try? context.fetch(fetchRequest))?.first,
              let bookmark = entity.toDomain() else { return }
        pending.applied(to: bookmark).updateEntity(entity)
    }
}
