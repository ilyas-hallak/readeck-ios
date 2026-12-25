import Foundation
import Combine

protocol POfflineBookmarkSyncUseCase: Sendable {
    var isSyncing: AnyPublisher<Bool, Never> { get }
    var syncStatus: AnyPublisher<String?, Never> { get }

    func getOfflineBookmarksCount() -> Int
    func syncOfflineBookmarks() async
}

final class OfflineBookmarkSyncUseCase: POfflineBookmarkSyncUseCase {
    private let syncManager: OfflineSyncManager

    init(syncManager: OfflineSyncManager) {
        self.syncManager = syncManager
    }

    var isSyncing: AnyPublisher<Bool, Never> {
        syncManager.$isSyncing.eraseToAnyPublisher()
    }

    var syncStatus: AnyPublisher<String?, Never> {
        syncManager.$syncStatus.eraseToAnyPublisher()
    }

    func getOfflineBookmarksCount() -> Int {
        syncManager.getOfflineBookmarksCount()
    }

    func syncOfflineBookmarks() async {
        await syncManager.syncOfflineBookmarks()
    }
}
