//
//  POfflineCacheRepository.swift
//  readeck
//
//  Created by Ilyas Hallak on 17.11.25.
//

import Foundation

protocol POfflineCacheRepository: Sendable {
    // Cache operations
    func cacheBookmarkWithMetadata(bookmark: Bookmark, html: String, saveImages: Bool) async throws
    func cachedArticleIds() async throws -> Set<String>
    func getCachedArticle(id: String) -> String?
    func getCachedBookmarkDetail(id: String) -> BookmarkDetail?
    func getCachedBookmarks() async throws -> [Bookmark]
    /// Changes title and description of a cached bookmark. The note is not cached.
    func updateCachedTexts(_ texts: BookmarkTexts, bookmarkId: String) async

    // Cache statistics
    func getCachedArticlesCount() -> Int
    func getCacheSize() -> String

    // Cache management
    func clearCache() async throws
    /// Removes every cached article that is not in `ids`.
    func removeCachedArticles(notIn ids: Set<String>) async throws
    func hasFreeDiskSpace() -> Bool
}
