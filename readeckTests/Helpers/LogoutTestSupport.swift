import Combine
import Foundation
@testable import readeck

final class RecordingOfflineCacheSyncUseCase: POfflineCacheSyncUseCase, @unchecked Sendable {
    @MainActor private(set) var isStopped = false

    var isSyncing: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var syncProgress: AnyPublisher<String?, Never> { Just(nil).eraseToAnyPublisher() }

    func syncOfflineArticles(settings: OfflineSettings) async {}
    @MainActor
    func withSyncStopped(_ operation: @MainActor () async throws -> Void) async rethrows {
        isStopped = true
        defer { isStopped = false }
        try await operation()
    }
    func getCachedArticlesCount() -> Int { 0 }
    func getCacheSize() -> String { "0 KB" }
}

final class ConfigurableOfflineBookmarkSyncUseCase: POfflineBookmarkSyncUseCase, @unchecked Sendable {
    var count = 0
    var countAfterSync: Int?
    private(set) var syncCount = 0

    var isSyncing: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
    var syncStatus: AnyPublisher<String?, Never> { Just(nil).eraseToAnyPublisher() }

    func getOfflineBookmarksCount() -> Int { count }

    func syncOfflineBookmarks() async {
        syncCount += 1
        count = countAfterSync ?? count
    }
}

final class RecordingAccountDataRepository: PAccountDataRepository, @unchecked Sendable {
    var error: Error?
    var onDelete: () -> Void = {}
    private(set) var deletions: [Bool] = []

    func deleteAccountData(includingUnsentChanges: Bool) async throws {
        deletions.append(includingUnsentChanges)
        onDelete()
        if let error { throw error }
    }
}

final class RecordingBadgeService: PAppBadgeService, @unchecked Sendable {
    private(set) var badgeCount: Int?

    func requestAuthorization() async -> Bool { true }
    func setBadgeCount(_ count: Int) async { badgeCount = count }
}

final class RecordingSpeechQueue: PSpeechQueue {
    private(set) var clearCount = 0

    nonisolated init() {}

    func clear() { clearCount += 1 }
}
