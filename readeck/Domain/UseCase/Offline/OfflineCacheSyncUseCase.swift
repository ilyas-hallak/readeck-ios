//
//  OfflineCacheSyncUseCase.swift
//  readeck
//
//  Created by Ilyas Hallak on 17.11.25.
//

import Foundation
@preconcurrency import Combine

// MARK: - Protocol

/// Use case for syncing articles for offline reading
/// Handles downloading article content and images based on user settings
protocol POfflineCacheSyncUseCase: Sendable {
    var isSyncing: AnyPublisher<Bool, Never> { get }
    var syncProgress: AnyPublisher<String?, Never> { get }

    func syncOfflineArticles(settings: OfflineSettings) async
    /// Stops a running sync and lets no new one start until `operation` is done.
    @MainActor
    func withSyncStopped(_ operation: @MainActor () async throws -> Void) async rethrows
    func getCachedArticlesCount() -> Int
    func getCacheSize() -> String
}

enum OfflineSyncError: LocalizedError {
    case diskFull
    case connectionLost
    case sessionExpired
    case noLongerWanted

    var errorDescription: String? {
        switch self {
        case .diskFull: "Not enough storage, sync stopped".localized
        case .connectionLost: "Connection lost, sync stopped".localized
        case .sessionExpired, .noLongerWanted: nil
        }
    }
}

// MARK: - Implementation

/// Orchestrates offline article caching with retry logic and progress reporting
/// - Downloads unread bookmarks based on user settings
/// - Prefetches images if enabled
/// - Implements retry logic for temporary server errors (502, 503, 504)
/// - Removes cached articles that are read, archived or beyond the limit
final class OfflineCacheSyncUseCase: POfflineCacheSyncUseCase {
    private static let maxPageSize = 100
    private static let maxRetries = 2
    private static let maxConnectionErrors = 3

    // MARK: - Dependencies

    private let offlineCacheRepository: POfflineCacheRepository
    private let bookmarksRepository: PBookmarksRepository
    private let settingsRepository: PSettingsRepository
    private let pendingChangesRepository: PPendingBookmarkChangesRepository
    private let retryDelay: Duration
    @MainActor private var syncTask: Task<Void, Never>?
    @MainActor private var stopCount = 0

    // MARK: - Published State

    private let _isSyncingSubject = CurrentValueSubject<Bool, Never>(false)
    private let _syncProgressSubject = CurrentValueSubject<String?, Never>(nil)

    var isSyncing: AnyPublisher<Bool, Never> {
        _isSyncingSubject.eraseToAnyPublisher()
    }

    var syncProgress: AnyPublisher<String?, Never> {
        _syncProgressSubject.eraseToAnyPublisher()
    }

    // MARK: - Initialization

    init(
        offlineCacheRepository: POfflineCacheRepository,
        bookmarksRepository: PBookmarksRepository,
        settingsRepository: PSettingsRepository,
        pendingChangesRepository: PPendingBookmarkChangesRepository,
        retryDelay: Duration = .seconds(2)
    ) {
        self.offlineCacheRepository = offlineCacheRepository
        self.bookmarksRepository = bookmarksRepository
        self.settingsRepository = settingsRepository
        self.pendingChangesRepository = pendingChangesRepository
        self.retryDelay = retryDelay
    }

    // MARK: - Public Methods

    /// Downloads the unread articles that are not cached yet, newest first, and removes the
    /// ones that are no longer wanted. An interrupted sync continues where it stopped.
    @MainActor
    func syncOfflineArticles(settings: OfflineSettings) async {
        guard settings.enabled else {
            Logger.sync.info("Offline sync skipped: disabled in settings")
            return
        }
        guard stopCount == 0 else {
            Logger.sync.info("Offline sync skipped: signing out")
            return
        }
        guard !_isSyncingSubject.value else {
            Logger.sync.info("Offline sync skipped: already running")
            return
        }

        _isSyncingSubject.send(true)
        let task = Task { await runSync(settings: settings) }
        syncTask = task
        await task.value
        syncTask = nil
        _isSyncingSubject.send(false)
    }

    @MainActor
    func withSyncStopped(_ operation: @MainActor () async throws -> Void) async rethrows {
        stopCount += 1
        defer { stopCount -= 1 }
        syncTask?.cancel()
        await syncTask?.value
        try await operation()
    }

    @MainActor
    private func runSync(settings: OfflineSettings) async {
        Logger.sync.info("🔄 Starting offline sync (max: \(settings.articleLimit?.description ?? "all") articles, images: \(settings.saveImages))")

        do {
            let bookmarks = try await fetchUnreadBookmarks(limit: settings.articleLimit)
            Logger.sync.info("📚 Fetched \(bookmarks.count) unread bookmarks")

            // First, so there is room for the new ones.
            try await offlineCacheRepository.removeCachedArticles(notIn: Set(bookmarks.map(\.id)))
            let statusMessage = try await cacheArticles(of: bookmarks, settings: settings)

            // Enforce the configured image-cache size limit after prefetching
            // article images, so the image cache stays within the maximum (#44).
            try? await settingsRepository.applyCacheSizeLimit()

            var updatedSettings = try await settingsRepository.loadOfflineSettings()
            updatedSettings.lastSyncDate = Date()
            try await settingsRepository.saveOfflineSettings(updatedSettings)

            Logger.sync.info(statusMessage)
            _syncProgressSubject.send(statusMessage)

            // Clear progress message after 3 seconds
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            _syncProgressSubject.send(nil)
        } catch OfflineSyncError.sessionExpired, OfflineSyncError.noLongerWanted {
            Logger.sync.info("Offline sync stopped: signed out or settings changed")
            _syncProgressSubject.send(nil)
        } catch where Task.isCancelled {
            Logger.sync.info("Offline sync cancelled")
            _syncProgressSubject.send(nil)
        } catch {
            Logger.sync.error("❌ Offline sync failed: \(error.localizedDescription)")
            _syncProgressSubject.send(error is OfflineSyncError ? "❌ \(error.localizedDescription)" : "❌ Sync failed")

            // Clear error message after 5 seconds
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            _syncProgressSubject.send(nil)
        }
    }

    func getCachedArticlesCount() -> Int {
        offlineCacheRepository.getCachedArticlesCount()
    }

    func getCacheSize() -> String {
        offlineCacheRepository.getCacheSize()
    }

    // MARK: - Private Helper Methods

    /// The server returns at most 100 bookmarks per request, so more are loaded page by page.
    private func fetchUnreadBookmarks(limit: Int?) async throws -> [Bookmark] {
        var bookmarks: [Bookmark] = []
        var seenIds = Set<String>()
        var offset = 0

        while offset < limit ?? .max {
            let pageSize = min(Self.maxPageSize, (limit ?? .max) - offset)
            let page = try await bookmarksRepository.fetchBookmarks(
                state: .unread,
                limit: pageSize,
                offset: offset,
                search: nil,
                type: nil,
                tag: nil,
                sort: nil
            )
            // Bookmarks added meanwhile shift the pages, so one can show up twice.
            bookmarks += page.bookmarks.filter { seenIds.insert($0.id).inserted }
            offset += pageSize
            if page.bookmarks.count < pageSize { break }
        }

        // Overlay pending offline changes so an article archived (or still unread
        // after a reset) offline is cached (or skipped) according to its local state.
        let pendingChanges = await pendingChangesRepository.pendingChanges()
        let current = bookmarks.map { pendingChanges[$0.id]?.applied(to: $0) ?? $0 }
        await pendingChangesRepository.refreshCache(with: current)
        return current.filter { !$0.isArchived }
    }

    /// Returns the status message for the finished sync.
    private func cacheArticles(of bookmarks: [Bookmark], settings: OfflineSettings) async throws -> String {
        let cachedIds = try await offlineCacheRepository.cachedArticleIds()
        let missing = bookmarks.filter { !cachedIds.contains($0.id) }
        var errorCount = 0
        var connectionErrorsInARow = 0

        for (index, bookmark) in missing.enumerated() {
            guard try await isStillWanted(settings) else { throw OfflineSyncError.noLongerWanted }
            guard offlineCacheRepository.hasFreeDiskSpace() else { throw OfflineSyncError.diskFull }
            _syncProgressSubject.send("📥 Article \(index + 1)/\(missing.count)\(settings.saveImages ? " + images" : "")...")

            do {
                try await cacheArticle(of: bookmark, saveImages: settings.saveImages)
                connectionErrorsInARow = 0
            } catch {
                if case APIError.serverError(401) = error { throw OfflineSyncError.sessionExpired }
                errorCount += 1
                connectionErrorsInARow = isServerGone(error) ? connectionErrorsInARow + 1 : 0
                // One article may time out, several in a row mean the server is gone.
                guard connectionErrorsInARow < Self.maxConnectionErrors else { throw OfflineSyncError.connectionLost }
            }
        }

        return "✅ Synced: \(missing.count - errorCount), Skipped: \(bookmarks.count - missing.count), Errors: \(errorCount)"
    }

    /// A large sync can run for an hour, so a sign-out or changed settings have to end it.
    private func isStillWanted(_ settings: OfflineSettings) async throws -> Bool {
        guard !Task.isCancelled, settingsRepository.hasFinishedSetup else { return false }
        let current = try await settingsRepository.loadOfflineSettings()
        return current.enabled
            && current.maxUnreadArticles == settings.maxUnreadArticles
            && current.saveImages == settings.saveImages
    }

    private func cacheArticle(of bookmark: Bookmark, saveImages: Bool) async throws {
        for attempt in 0...Self.maxRetries {
            do {
                if attempt > 0 {
                    try await Task.sleep(for: retryDelay * attempt)
                }
                let html = try await bookmarksRepository.fetchBookmarkArticle(id: bookmark.id)
                try await offlineCacheRepository.cacheBookmarkWithMetadata(bookmark: bookmark, html: html, saveImages: saveImages)
                return
            } catch {
                guard isRetryableError(error), attempt < Self.maxRetries else {
                    logCacheError(error: error, bookmark: bookmark, attempt: attempt)
                    throw error
                }
                Logger.sync.warning("⚠️ Temporary error, will retry: \(error.localizedDescription)")
            }
        }
    }

    /// No answer at all, or a proxy that can't reach Readeck.
    private func isServerGone(_ error: Error) -> Bool {
        if case APIError.serverError(502...504) = error { return true }
        return error is URLError
    }

    /// Determines if an error is temporary and should be retried
    /// - Retries on: 502 Bad Gateway, 503 Service Unavailable, 504 Gateway Timeout
    /// - Retries on: Network timeouts and connection losses
    private func isRetryableError(_ error: Error) -> Bool {
        // Retry on temporary server errors
        if let apiError = error as? APIError {
            switch apiError {
            case .serverError(let statusCode):
                // Retry on: 502 Bad Gateway, 503 Service Unavailable, 504 Gateway Timeout
                return statusCode == 502 || statusCode == 503 || statusCode == 504
            case .invalidURL, .invalidResponse, .endpointNotAvailable:
                return false // Don't retry on permanent errors
            case .serverErrorWithMessage(statusCode: let statusCode, message: let message):
                return statusCode == 400
            }
        }

        // Retry on network timeouts
        if let urlError = error as? URLError {
            return urlError.code == .timedOut || urlError.code == .networkConnectionLost
        }

        return false
    }

    private func logCacheError(error: Error, bookmark: Bookmark, attempt: Int) {
        let retryInfo = attempt > 0 ? " (after \(attempt) failed attempts)" : ""

        if let urlError = error as? URLError {
            Logger.sync.error("❌ Failed to cache '\(bookmark.title)'\(retryInfo) - Network error: \(urlError.code.rawValue) (\(urlError.localizedDescription))")
        } else if let decodingError = error as? DecodingError {
            Logger.sync.error("❌ Failed to cache '\(bookmark.title)'\(retryInfo) - Decoding error: \(decodingError)")
        } else if let apiError = error as? APIError {
            switch apiError {
            case .invalidURL:
                Logger.sync.error("❌ Failed to cache '\(bookmark.title)'\(retryInfo) - APIError: Invalid URL for bookmark ID '\(bookmark.id)'")
            case .invalidResponse:
                Logger.sync.error("❌ Failed to cache '\(bookmark.title)'\(retryInfo) - APIError: Invalid server response (nicht 200 OK)")
            case .endpointNotAvailable:
                Logger.sync.error("❌ Failed to cache '\(bookmark.title)'\(retryInfo) - APIError: Endpoint not available on this server")
            case .serverError(let statusCode):
                Logger.sync.error("❌ Failed to cache '\(bookmark.title)'\(retryInfo) - APIError: Server error HTTP \(statusCode)")
            case .serverErrorWithMessage(statusCode: let statusCode, message: let message):
                Logger.network.error("APIError: Server error HTTP \(statusCode): \(message)")
            }
            Logger.sync.error("   Bookmark ID: \(bookmark.id)")
            Logger.sync.error("   URL: \(bookmark.url)")
        } else {
            Logger.sync.error("❌ Failed to cache '\(bookmark.title)'\(retryInfo) - Error: \(error.localizedDescription) (Type: \(type(of: error)))")
        }
    }
}
