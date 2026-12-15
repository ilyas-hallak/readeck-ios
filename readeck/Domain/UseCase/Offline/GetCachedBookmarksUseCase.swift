//
//  GetCachedBookmarksUseCase.swift
//  readeck
//
//  Created by Ilyas Hallak on 30.11.25.
//

import Foundation

protocol PGetCachedBookmarksUseCase: Sendable {
    func execute() async throws -> [Bookmark]
}

final class GetCachedBookmarksUseCase: PGetCachedBookmarksUseCase {
    private let offlineCacheRepository: POfflineCacheRepository

    init(offlineCacheRepository: POfflineCacheRepository) {
        self.offlineCacheRepository = offlineCacheRepository
    }

    func execute() async throws -> [Bookmark] {
        // Entries archived offline are already reflected in the cache by
        // PendingBookmarkChangesRepository; this just keeps them out of the unread list.
        try await offlineCacheRepository.getCachedBookmarks().filter { !$0.isArchived }
    }
}
