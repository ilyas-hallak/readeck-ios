import Foundation

protocol PSyncPendingBookmarkChangesUseCase: Sendable {
    func pendingCount() async -> Int
    func sync() async
    func pendingChanges() async -> [String: PendingBookmarkChange]
}

final class SyncPendingBookmarkChangesUseCase: PSyncPendingBookmarkChangesUseCase {
    private let repository: PPendingBookmarkChangesRepository

    init(repository: PPendingBookmarkChangesRepository) {
        self.repository = repository
    }

    func pendingCount() async -> Int {
        await repository.pendingCount()
    }

    func sync() async {
        await repository.sync()
    }

    func pendingChanges() async -> [String: PendingBookmarkChange] {
        await repository.pendingChanges()
    }
}
