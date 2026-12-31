import Foundation
import CoreData
@preconcurrency import Combine
import Synchronization

/// Queues bookmark changes made while offline (or while the server is unreachable)
/// and pushes them out once a connection is available again. Entries belong to the account
/// they were made with, other accounts neither see nor send them.
final class PendingBookmarkChangesRepository: PPendingBookmarkChangesRepository {
    private let coreDataManager: CoreDataManager
    private let bookmarksRepository: PBookmarksRepository
    private let accountProvider: PCurrentAccountProvider
    private let retryInterval: Duration
    private let logger = Logger.sync

    private let canSyncNow = Mutex(false)
    // Every sync() call chains a fresh pass after whatever is already queued, so concurrent
    // callers (enqueue, connectivity coming back, app resume) never skip or race each other,
    // and each caller's `await` only resolves once a pass started at-or-after its call is done.
    private let latestSync = Mutex<Task<Void, Never>?>(nil)
    private let isRetryScheduled = Mutex(false)
    // Set once in init and only released with self.
    nonisolated(unsafe) private var subscription: AnyCancellable?

    init(
        coreDataManager: CoreDataManager = .shared,
        bookmarksRepository: PBookmarksRepository,
        networkMonitorRepository: PNetworkMonitorRepository,
        accountProvider: PCurrentAccountProvider,
        retryInterval: Duration = .seconds(60)
    ) {
        self.coreDataManager = coreDataManager
        self.bookmarksRepository = bookmarksRepository
        self.accountProvider = accountProvider
        self.retryInterval = retryInterval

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
        let account = accountProvider.currentAccount()
        let context = coreDataManager.context
        try await context.perform { [weak self] in
            guard let self else { return }

            let entity = try self.findEntity(bookmarkId: bookmarkId, account: account, in: context)
                ?? PendingBookmarkChangeEntity(context: context)
            let current = entity.change ?? PendingBookmarkChange(bookmarkId: bookmarkId)
            let merged = current.merging(change)

            entity.account = account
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
        guard let account = accountProvider.currentAccount() else { return [:] }
        let context = coreDataManager.context
        return await context.perform { Self.pendingChanges(of: account, in: context) }
    }

    func pendingCount() async -> Int {
        guard let account = accountProvider.currentAccount() else { return 0 }
        let context = coreDataManager.context
        return await context.perform {
            (try? context.count(for: Self.fetchRequest(account: account))) ?? 0
        }
    }

    // MARK: - Cache

    func refreshCache(with bookmarks: [Bookmark]) async {
        guard !bookmarks.isEmpty, let account = accountProvider.currentAccount() else { return }
        let context = coreDataManager.context
        await context.perform { [logger] in
            // Read again here, so a change made since the fetch is not overwritten.
            let pending = Self.pendingChanges(of: account, in: context)
            let cachedStates = Self.cachedStates(of: bookmarks.map(\.id), in: context)

            for bookmark in bookmarks.map({ pending[$0.id]?.applied(to: $0) ?? $0 }) {
                guard let cached = cachedStates[bookmark.id], cached != CachedState(bookmark) else { continue }
                Self.cachedBookmark(id: bookmark.id, in: context).map(bookmark.updateEntity)
            }

            guard context.hasChanges else { return }
            do {
                try context.save()
            } catch {
                logger.error("Failed to refresh cached bookmarks: \(error.localizedDescription)")
            }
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
        let change: PendingBookmarkChange
        let updatedAt: Date
    }

    private enum SyncOutcome {
        case success
        case keep
        case retryLater
        case discard
        case stopped
        case serverUnavailable
    }

    private func runSyncPass() async {
        guard let account = accountProvider.currentAccount(), canSync(as: account) else { return }

        switch await adoptUnboundEntries(for: account) {
        case .stopped:
            return
        case .serverUnavailable:
            scheduleRetry()
            return
        default:
            break
        }

        for entry in await entries(of: account) {
            guard canSync(as: account) else { return }

            switch await outcome(for: entry.change, account: account) {
            case .serverUnavailable:
                logger.warning("Pending change sync stopped, server unavailable")
                scheduleRetry()
                return
            case .stopped:
                logger.warning("Pending change sync stopped, session or connection changed")
                return
            case .keep:
                continue
            case .retryLater:
                scheduleRetry()
            case .discard:
                logger.error("Discarding pending change for bookmark \(entry.change.bookmarkId) after a permanent server error")
                await deleteIfUnchanged(entry, account: account)
            case .success:
                await deleteIfUnchanged(entry, account: account)
                if entry.change.isArchived != nil {
                    Self.post(.bookmarkArchiveStateSynced)
                }
            }
        }
    }

    private func canSync(as account: String) -> Bool {
        canSyncNow.withLock { $0 } && accountProvider.currentAccount() == account
    }

    private func entries(of account: String) async -> [Entry] {
        let context = coreDataManager.context
        return await context.perform {
            let entities = (try? context.fetch(Self.fetchRequest(account: account))) ?? []
            return entities.compactMap { entity in
                guard let change = entity.change, let updatedAt = entity.updatedAt else { return nil }
                return Entry(change: change, updatedAt: updatedAt)
            }
        }
    }

    /// Nothing else would start a sync when only the server comes back.
    private func scheduleRetry() {
        let isFirst = isRetryScheduled.withLock { isScheduled in
            defer { isScheduled = true }
            return !isScheduled
        }
        guard isFirst else { return }

        Task { [weak self, retryInterval] in
            try? await Task.sleep(for: retryInterval)
            self?.isRetryScheduled.withLock { $0 = false }
            await self?.sync()
        }
    }

    // MARK: - Entries without an account

    /// Entries from before they were bound to an account. Bookmark ids are unique across servers,
    /// so an entry belongs to this account if the account has the bookmark. All others stay.
    private func adoptUnboundEntries(for account: String) async -> SyncOutcome {
        let context = coreDataManager.context
        let bookmarkIds = await context.perform {
            ((try? context.fetch(Self.fetchRequest(account: nil))) ?? []).compactMap(\.bookmarkId)
        }

        for bookmarkId in bookmarkIds {
            guard canSync(as: account) else { return .stopped }
            do {
                _ = try await bookmarksRepository.fetchBookmark(id: bookmarkId)
            } catch {
                switch classify(error) {
                case .stopped: return .stopped
                case .serverUnavailable: return .serverUnavailable
                case .retryLater: scheduleRetry()
                default: break
                }
                continue
            }
            guard canSync(as: account) else { return .stopped }
            await bind(bookmarkId: bookmarkId, to: account)
        }
        return .success
    }

    private func bind(bookmarkId: String, to account: String) async {
        let context = coreDataManager.context
        await context.perform { [weak self] in
            // Finds the account's own entry first. Then there is nothing to bind.
            guard let entity = try? self?.findEntity(bookmarkId: bookmarkId, account: account, in: context),
                  entity.account == nil else { return }
            entity.account = account
            try? context.save()
        }
        Self.post(.pendingBookmarkChangesDidChange)
    }

    // MARK: - Sending

    private func outcome(for change: PendingBookmarkChange, account: String) async -> SyncOutcome {
        let first = await send(change, account: account)
        guard first == .discard else { return first }
        // A proxy answers 404 as well while Readeck is down. Only trust the rejection
        // if Readeck itself is there and rejects the change again.
        guard await isReadeckAnswering() else { return .serverUnavailable }
        let second = await send(change, account: account)
        // Another account's rejection says nothing about this change.
        return second == .discard && !canSync(as: account) ? .stopped : second
    }

    private func isReadeckAnswering() async -> Bool {
        do {
            _ = try await bookmarksRepository.fetchBookmarks(state: nil, limit: 1, offset: nil, search: nil, type: nil, tag: nil, sort: nil)
            return true
        } catch {
            return false
        }
    }

    private func send(_ change: PendingBookmarkChange, account: String) async -> SyncOutcome {
        do {
            var serverProgress: Int?
            if change.readProgress != nil, !change.overridesServerProgress {
                serverProgress = try await bookmarksRepository.fetchBookmark(id: change.bookmarkId).readProgress
            }
            // Nothing left to send once the max-rule drops the only queued field.
            guard let request = change.updateRequest(serverProgress: serverProgress) else { return .success }

            // The account may have changed since the pass started or while the progress was fetched.
            guard canSync(as: account) else { return .stopped }
            try await bookmarksRepository.updateBookmark(id: change.bookmarkId, updateRequest: request)
            return .success
        } catch {
            return classify(error)
        }
    }

    private func classify(_ error: Error) -> SyncOutcome {
        if error is URLError { return .serverUnavailable }
        switch error as? APIError {
        case .serverError(let statusCode), .serverErrorWithMessage(let statusCode, _):
            return classify(statusCode: statusCode)
        case .invalidResponse:
            return .serverUnavailable
        case .invalidURL, .endpointNotAvailable:
            return .keep
        case nil:
            return .retryLater
        }
    }

    private func classify(statusCode: Int) -> SyncOutcome {
        switch statusCode {
        case 401: .stopped
        case 403: .keep
        case 408, 429: .serverUnavailable
        case 400..<500: .discard
        case _ where API.recoverableGatewayStatusCodes.contains(statusCode): .serverUnavailable
        default: .retryLater
        }
    }

    private func deleteIfUnchanged(_ entry: Entry, account: String) async {
        let context = coreDataManager.context
        await context.perform { [weak self] in
            // A newer change may have arrived while this one was in flight; that one stays.
            guard let entity = try? self?.findEntity(bookmarkId: entry.change.bookmarkId, account: account, in: context),
                  entity.account == account,
                  entity.updatedAt == entry.updatedAt else { return }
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

    private static func fetchRequest(account: String?) -> NSFetchRequest<PendingBookmarkChangeEntity> {
        let request: NSFetchRequest<PendingBookmarkChangeEntity> = PendingBookmarkChangeEntity.fetchRequest()
        request.predicate = account.map { NSPredicate(format: "account == %@", $0) } ?? NSPredicate(format: "account == nil")
        return request
    }

    private static func pendingChanges(of account: String, in context: NSManagedObjectContext) -> [String: PendingBookmarkChange] {
        let changes = ((try? context.fetch(fetchRequest(account: account))) ?? []).compactMap(\.change)
        return Dictionary(changes.map { ($0.bookmarkId, $0) }) { first, _ in first }
    }

    /// The account's entry, or one without an account: who changes a bookmark has it, so it is theirs.
    private func findEntity(bookmarkId: String, account: String?, in context: NSManagedObjectContext) throws -> PendingBookmarkChangeEntity? {
        for candidate in [account, nil] {
            let request = Self.fetchRequest(account: candidate)
            request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                request.predicate, NSPredicate(format: "bookmarkId == %@", bookmarkId)
            ].compactMap(\.self))
            request.fetchLimit = 1
            if let entity = try context.fetch(request).first { return entity }
        }
        return nil
    }

    /// Reflects the merged change onto the cached `BookmarkEntity`, if any, so the
    /// offline cache and reader show it right away, without waiting for a sync.
    private func applyToCache(_ pending: PendingBookmarkChange, in context: NSManagedObjectContext) {
        guard let entity = Self.cachedBookmark(id: pending.bookmarkId, in: context),
              let bookmark = entity.toDomain() else { return }
        pending.applied(to: bookmark).updateEntity(entity)
    }

    private static func cachedBookmark(id: String, in context: NSManagedObjectContext) -> BookmarkEntity? {
        let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", id)
        fetchRequest.fetchLimit = 1
        return (try? context.fetch(fetchRequest))?.first
    }

    /// Reads single columns, because loading the entities would pull every article's HTML into memory.
    private static func cachedStates(of ids: [String], in context: NSManagedObjectContext) -> [String: CachedState] {
        let request = NSFetchRequest<NSDictionary>(entityName: "BookmarkEntity")
        request.predicate = NSPredicate(format: "id IN %@", ids)
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["id", "title", "desc", "isArchived", "isMarked", "readProgress", "labels"]

        let rows = (try? context.fetch(request)) ?? []
        let states = rows.compactMap { row in (row["id"] as? String).map { ($0, CachedState(row)) } }
        return Dictionary(states) { first, _ in first }
    }
}

private struct CachedState: Equatable {
    let title: String
    let description: String
    let isArchived: Bool
    let isMarked: Bool
    let readProgress: Int
    let labels: String

    init(_ bookmark: Bookmark) {
        title = bookmark.title
        description = bookmark.description
        isArchived = bookmark.isArchived
        isMarked = bookmark.isMarked
        readProgress = bookmark.readProgress
        labels = bookmark.labels.joined(separator: "\n")
    }

    init(_ row: NSDictionary) {
        title = row["title"] as? String ?? ""
        description = row["desc"] as? String ?? ""
        isArchived = row["isArchived"] as? Bool ?? false
        isMarked = row["isMarked"] as? Bool ?? false
        readProgress = row["readProgress"] as? Int ?? 0
        labels = row["labels"] as? String ?? ""
    }
}

private extension PendingBookmarkChangeEntity {
    var change: PendingBookmarkChange? {
        payload.flatMap { try? JSONDecoder().decode(PendingBookmarkChange.self, from: $0) }
    }
}
