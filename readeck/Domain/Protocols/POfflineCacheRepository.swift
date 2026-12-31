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
    /// Does nothing without an offline copy of the article.
    func updateHighlights(_ styles: [HighlightStyle], inCachedArticle id: String) async throws
    func cachedArticleIds() async throws -> Set<String>
    func getCachedArticle(id: String) -> String?
    func getCachedBookmarkDetail(id: String) -> BookmarkDetail?
    func getCachedBookmarks() async throws -> [Bookmark]

    // Cache statistics
    func getCachedArticlesCount() -> Int
    func getCacheSize() -> String

    // Cache management
    func clearCache() async throws
    /// Removes every cached article that is not in `ids`.
    func removeCachedArticles(notIn ids: Set<String>) async throws
    func hasFreeDiskSpace() -> Bool
}
