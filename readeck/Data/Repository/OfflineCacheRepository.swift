//
//  OfflineCacheRepository.swift
//  readeck
//
//  Created by Ilyas Hallak on 17.11.25.
//

import Foundation
import CoreData
import Kingfisher

final class OfflineCacheRepository: POfflineCacheRepository {
    // MARK: - Dependencies

    /// Downloading stops below this, the device needs room for more than articles.
    private static let minimumFreeBytes: Int64 = 500_000_000
    private static let objectIDKey = "objectID"

    private let coreDataManager: CoreDataManager
    private let logger = Logger.sync

    init(coreDataManager: CoreDataManager = .shared) {
        self.coreDataManager = coreDataManager
    }

    // MARK: - Cache Operations

    func cacheBookmarkWithMetadata(bookmark: Bookmark, html: String, saveImages: Bool) async throws {
        if try await cachedArticleIds().contains(bookmark.id) {
            logger.debug("Bookmark \(bookmark.id) is already cached, skipping")
            return
        }

        // First prefetch images into Kingfisher cache
        if saveImages {
            var imageURLs = extractImageURLsFromHTML(html: html)

            // Add hero/thumbnail image if available and cache it with custom key
            if let heroImageUrl = bookmark.resources.image?.src {
                imageURLs.insert(heroImageUrl, at: 0)
                logger.debug("Added hero image: \(heroImageUrl)")

                // Cache hero image with custom key for offline access
                if let heroURL = URL(string: heroImageUrl) {
                    await cacheHeroImage(url: heroURL, bookmarkId: bookmark.id)
                }
            } else if let thumbnailUrl = bookmark.resources.thumbnail?.src {
                imageURLs.insert(thumbnailUrl, at: 0)
                logger.debug("Added thumbnail image: \(thumbnailUrl)")

                // Cache thumbnail with custom key
                if let thumbURL = URL(string: thumbnailUrl) {
                    await cacheHeroImage(url: thumbURL, bookmarkId: bookmark.id)
                }
            }

            let urls = imageURLs.compactMap { URL(string: $0) }
            await prefetchImagesWithKingfisher(imageURLs: urls)
            try Task.checkCancellation()
        }

        // Then embed images as Base64 in HTML
        let processedHTML = saveImages ? await embedImagesAsBase64(html: html) : html

        // Save bookmark with embedded images
        try await saveBookmarkToCache(bookmark: bookmark, html: processedHTML, saveImages: saveImages)
    }

    func getCachedArticle(id: String) -> String? {
        // Keep viewContext access on its queue; only the String? escapes.
        let context = coreDataManager.context
        return context.performAndWait {
            let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "id == %@ AND htmlContent != nil", id)
            fetchRequest.fetchLimit = 1
            do {
                let results = try context.fetch(fetchRequest)
                guard let entity = results.first else { return nil }
                // Update last access date
                entity.lastAccessDate = Date()
                if context.hasChanges {
                    try context.save()
                }
                logger.debug("Retrieved cached article for bookmark \(id)")
                return entity.htmlContent
            } catch {
                logger.error("Error fetching cached article: \(error.localizedDescription)")
                return nil
            }
        }
    }

    func getCachedBookmarkDetail(id: String) -> BookmarkDetail? {
        // No htmlContent filter here: this returns bookmark metadata (title, url, …)
        // even for rows that only come from the bookmark list cache, not the reader cache.
        let context = coreDataManager.context
        return context.performAndWait {
            let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "id == %@", id)
            fetchRequest.fetchLimit = 1
            do {
                return try context.fetch(fetchRequest).first?.toDomain()?.toBookmarkDetail()
            } catch {
                logger.error("Error fetching cached bookmark: \(error.localizedDescription)")
                return nil
            }
        }
    }

    func cachedArticleIds() async throws -> Set<String> {
        let context = coreDataManager.newBackgroundContext()
        return try await context.perform {
            Set(try Self.fetchCachedArticles(["id"], in: context).compactMap { $0["id"] as? String })
        }
    }

    func getCachedBookmarks() async throws -> [Bookmark] {
        // A context of its own, so the main thread stays free and the rows are released afterwards.
        let context = coreDataManager.newBackgroundContext()
        return try await context.perform {
            let fetchRequest = Self.cachedArticlesRequest()
            fetchRequest.sortDescriptors = [NSSortDescriptor(key: "cachedDate", ascending: false)]
            // The HTML holds the embedded images, up to several MB per article. Without this
            // list every article would be read into memory just to show its title.
            let attributes = NSEntityDescription.entity(forEntityName: "BookmarkEntity", in: context)?.attributesByName ?? [:]
            fetchRequest.propertiesToFetch = attributes.keys.filter { $0 != "htmlContent" }

            let bookmarks = try context.fetch(fetchRequest).compactMap { $0.toDomain() }
            self.logger.info("📊 Loaded \(bookmarks.count) cached bookmarks")
            return bookmarks
        }
    }

    func updateCachedTexts(_ texts: BookmarkTexts, bookmarkId: String) async {
        let context = coreDataManager.newBackgroundContext()
        await context.perform { [logger] in
            let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
            fetchRequest.predicate = NSPredicate(format: "id == %@", bookmarkId)
            fetchRequest.fetchLimit = 1
            do {
                guard let entity = try context.fetch(fetchRequest).first else { return }
                // Saving writes the whole row including the article, even if the values are the same.
                guard (entity.title ?? "") != texts.title || (entity.desc ?? "") != texts.description else { return }
                entity.title = texts.title
                entity.desc = texts.description
                try context.save()
            } catch {
                logger.error("Failed to update cached texts: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Cache Statistics

    func getCachedArticlesCount() -> Int {
        // Count on the context's queue; only the Int result escapes the block.
        let context = coreDataManager.context
        return context.performAndWait {
            do {
                return try context.count(for: Self.cachedArticlesRequest())
            } catch {
                logger.error("Error counting cached articles: \(error.localizedDescription)")
                return 0
            }
        }
    }

    func getCacheSize() -> String {
        let context = coreDataManager.newBackgroundContext()
        let totalBytes: Int64? = context.performAndWait {
            do {
                return try Self.fetchCachedArticles(["cacheSize"], in: context)
                    .reduce(0) { $0 + ($1["cacheSize"] as? Int64 ?? 0) }
            } catch {
                logger.error("Error calculating cache size: \(error.localizedDescription)")
                return nil
            }
        }
        guard let totalBytes else {
            return "0 KB"
        }
        return ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    func hasFreeDiskSpace() -> Bool {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let available = values?.volumeAvailableCapacityForImportantUsage else { return true }
        return available > Self.minimumFreeBytes
    }

    // MARK: - Cache Management

    func clearCache() async throws {
        try await removeCachedArticles(notIn: [])
    }

    func removeCachedArticles(notIn ids: Set<String>) async throws {
        let context = coreDataManager.newBackgroundContext()

        let imageURLs: [URL] = try await context.perform {
            var imageURLs: [URL] = []
            let obsolete = try Self.fetchCachedArticles(["id", "imageURLs"], in: context)
                .filter { !ids.contains($0["id"] as? String ?? "") }

            for row in obsolete {
                guard let objectID = row[Self.objectIDKey] as? NSManagedObjectID,
                      let entity = context.object(with: objectID) as? BookmarkEntity else { continue }
                imageURLs += (row["imageURLs"] as? String ?? "").split(separator: ",").compactMap { URL(string: String($0)) }

                entity.htmlContent = nil
                entity.cachedDate = nil
                entity.lastAccessDate = nil
                entity.imageURLs = nil
                entity.cacheSize = 0
                // One at a time, so the old HTML of all articles is never in memory together.
                try context.save()
                context.refresh(entity, mergeChanges: false)
            }

            self.logger.info("Removed \(obsolete.count) cached articles")
            return imageURLs
        }

        for url in imageURLs {
            do {
                try await KingfisherManager.shared.cache.removeImage(forKey: url.cacheKey)
            } catch {
                logger.warning("Failed to remove cached image \(url.cacheKey): \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Private Helper Methods

    /// Fetch requests are not Sendable, so each context block builds its own.
    private static func cachedArticlesRequest() -> NSFetchRequest<BookmarkEntity> {
        let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "htmlContent != nil")
        return fetchRequest
    }

    /// Reads single columns of the cached articles, without loading their HTML.
    private static func fetchCachedArticles(_ properties: [String], in context: NSManagedObjectContext) throws -> [[String: Any]] {
        let objectID = NSExpressionDescription()
        objectID.name = objectIDKey
        objectID.expression = NSExpression.expressionForEvaluatedObject()
        objectID.expressionResultType = .objectIDAttributeType

        let request = NSFetchRequest<NSDictionary>(entityName: "BookmarkEntity")
        request.predicate = NSPredicate(format: "htmlContent != nil")
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = properties + [objectID]
        return try context.fetch(request).compactMap { $0 as? [String: Any] }
    }

    private func saveBookmarkToCache(bookmark: Bookmark, html: String, saveImages: Bool) async throws {
        // Not the view context: saving several MB per article would block the main thread.
        let context = coreDataManager.newBackgroundContext()

        try await context.perform { [weak self] in
            guard let self else { return }

            let entity = try self.findOrCreateEntity(for: bookmark.id, in: context)
            bookmark.updateEntity(entity)
            self.updateEntityWithCacheData(entity: entity, bookmark: bookmark, html: html, saveImages: saveImages)

            try context.save()
            self.logger.info("💾 Saved bookmark \(bookmark.id) to Core Data with HTML (\(html.utf8.count) bytes)")
        }
    }

    private func findOrCreateEntity(for bookmarkId: String, in context: NSManagedObjectContext) throws -> BookmarkEntity {
        let fetchRequest: NSFetchRequest<BookmarkEntity> = BookmarkEntity.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "id == %@", bookmarkId)
        fetchRequest.fetchLimit = 1

        let existingEntities = try context.fetch(fetchRequest)
        return existingEntities.first ?? BookmarkEntity(context: context)
    }

    private func updateEntityWithCacheData(entity: BookmarkEntity, bookmark: Bookmark, html: String, saveImages: Bool) {
        entity.htmlContent = html
        entity.cachedDate = Date()
        entity.lastAccessDate = Date()
        entity.cacheSize = Int64(html.utf8.count)

        // Note: imageURLs are now embedded in HTML as Base64, so we don't store them separately
        // We still track hero/thumbnail URLs for cleanup purposes
        if saveImages {
            var imageURLs: [String] = []

            // Add hero/thumbnail image if available
            if let heroImageUrl = bookmark.resources.image?.src {
                imageURLs.append(heroImageUrl)
                logger.debug("Tracking hero image for cleanup: \(heroImageUrl)")
            } else if let thumbnailUrl = bookmark.resources.thumbnail?.src {
                imageURLs.append(thumbnailUrl)
                logger.debug("Tracking thumbnail image for cleanup: \(thumbnailUrl)")
            }

            if !imageURLs.isEmpty {
                entity.imageURLs = imageURLs.joined(separator: ",")
            }
        }
    }

    private func extractImageURLsFromHTML(html: String) -> [String] {
        var imageURLs: [String] = []

        // Simple regex pattern for img tags
        let pattern = #"<img[^>]+src=\"([^\"]+)\""#

        if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
            let nsString = html as NSString
            let results = regex.matches(in: html, options: [], range: NSRange(location: 0, length: nsString.length))

            for result in results where result.numberOfRanges >= 2 {
                let urlRange = result.range(at: 1)
                if let url = nsString.substring(with: urlRange) as String? {
                    // Only include absolute URLs (http/https)
                    if url.hasPrefix("http") {
                        imageURLs.append(url)
                    }
                }
            }
        }

        logger.debug("Extracted \(imageURLs.count) image URLs from HTML")
        return imageURLs
    }

    private func embedImagesAsBase64(html: String) async -> String {
        logger.info("🔄 Starting Base64 image embedding for offline HTML")

        var modifiedHTML = html
        let imageURLs = extractImageURLsFromHTML(html: html)

        logger.info("📊 Found \(imageURLs.count) images to embed")

        var successCount = 0
        var failedCount = 0

        for (index, imageURL) in imageURLs.enumerated() {
            logger.debug("Processing image \(index + 1)/\(imageURLs.count): \(imageURL)")

            guard let url = URL(string: imageURL) else {
                logger.warning("❌ Invalid URL: \(imageURL)")
                failedCount += 1
                continue
            }

            // Try to get image from Kingfisher cache
            let result = await withCheckedContinuation { (continuation: CheckedContinuation<KFCrossPlatformImage?, Never>) in
                KingfisherManager.shared.cache.retrieveImage(forKey: url.cacheKey) { result in
                    switch result {
                    case .success(let cacheResult):
                        if let image = cacheResult.image {
                            continuation.resume(returning: image)
                        } else {
                            continuation.resume(returning: nil)
                        }
                    case .failure(let error):
                        self.logger.error("Kingfisher cache retrieval error: \(error)")
                        continuation.resume(returning: nil)
                    }
                }
            }

            guard let image = result else {
                logger.warning("❌ Image not found in Kingfisher cache: \(imageURL)")
                logger.warning("   Cache key: \(url.cacheKey)")
                failedCount += 1
                continue
            }

            // Convert image to Base64
            guard let imageData = image.jpegData(compressionQuality: 0.85) else {
                logger.warning("❌ Failed to convert image to JPEG: \(imageURL)")
                failedCount += 1
                continue
            }

            let base64String = imageData.base64EncodedString()
            let dataURI = "data:image/jpeg;base64,\(base64String)"

            // Replace URL with Base64 data URI
            let beforeLength = modifiedHTML.utf8.count
            modifiedHTML = modifiedHTML.replacingOccurrences(of: imageURL, with: dataURI)
            let afterLength = modifiedHTML.utf8.count

            if afterLength > beforeLength {
                logger.debug("✅ Embedded image \(index + 1) as Base64: \(imageURL)")
                logger.debug("   Size: \(imageData.count) bytes, Base64: \(base64String.utf8.count) bytes")
                logger.debug("   HTML grew by: \(afterLength - beforeLength) bytes")
                successCount += 1
            } else {
                logger.warning("⚠️ Image URL found but not replaced in HTML: \(imageURL)")
                failedCount += 1
            }
        }

        logger.info("✅ Base64 embedding complete: \(successCount) succeeded, \(failedCount) failed out of \(imageURLs.count) images")
        logger.info("📈 HTML size: \(html.utf8.count) → \(modifiedHTML.utf8.count) bytes (growth: \(modifiedHTML.utf8.count - html.utf8.count) bytes)")

        return modifiedHTML
    }

    private func prefetchImagesWithKingfisher(imageURLs: [URL]) async {
        guard !imageURLs.isEmpty else { return }

        logger.info("🔄 Starting Kingfisher prefetch for \(imageURLs.count) images")

        // Log all URLs that will be prefetched
        for (index, url) in imageURLs.enumerated() {
            logger.debug("[\(index + 1)/\(imageURLs.count)] Prefetching: \(url.absoluteString)")
            logger.debug("   Cache key: \(url.cacheKey)")
        }

        // Configure Kingfisher options for offline caching
        let options: KingfisherOptionsInfo = [
            .cacheOriginalImage,
            .diskCacheExpiration(.never), // Keep images as long as article is cached
            .backgroundDecode
        ]

        // Use Kingfisher's prefetcher with offline-friendly options
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let prefetcher = ImagePrefetcher(
                urls: imageURLs,
                options: options,
                progressBlock: { [weak self] skippedResources, failedResources, completedResources in
                    let progress = completedResources.count + failedResources.count + skippedResources.count
                    self?.logger.debug("Prefetch progress: \(progress)/\(imageURLs.count)")

                    // Log failures immediately as they happen
                    if !failedResources.isEmpty {
                        for failure in failedResources {
                            self?.logger.error("❌ Image prefetch failed: \(failure.downloadURL.absoluteString)")
                        }
                    }
                },
                completionHandler: { [weak self] skippedResources, failedResources, completedResources in
                    self?.logger.info("✅ Prefetch completed: \(completedResources.count)/\(imageURLs.count) images cached")

                    if !failedResources.isEmpty {
                        self?.logger.warning("❌ Failed to cache \(failedResources.count) images:")
                        for resource in failedResources {
                            self?.logger.warning("   - \(resource.downloadURL.absoluteString)")
                        }
                    }

                    if !skippedResources.isEmpty {
                        self?.logger.info("⏭️ Skipped \(skippedResources.count) images (already cached):")
                        for resource in skippedResources {
                            self?.logger.debug("   - \(resource.downloadURL.absoluteString)")
                        }
                    }

                    // Verify cache after prefetch
                    Task { [weak self] in
                        await self?.verifyPrefetchedImages(imageURLs)
                        continuation.resume()
                    }
                }
            )
            prefetcher.start()
        }
    }

    private func verifyPrefetchedImages(_ imageURLs: [URL]) async {
        logger.info("🔍 Verifying prefetched images in cache...")

        var cachedCount = 0
        var missingCount = 0

        for url in imageURLs {
            let isCached = await withCheckedContinuation { continuation in
                KingfisherManager.shared.cache.retrieveImage(forKey: url.cacheKey) { result in
                    switch result {
                    case .success(let cacheResult):
                        continuation.resume(returning: cacheResult.image != nil)
                    case .failure:
                        continuation.resume(returning: false)
                    }
                }
            }

            if isCached {
                cachedCount += 1
                logger.debug("✅ Verified in cache: \(url.absoluteString)")
            } else {
                missingCount += 1
                logger.warning("❌ NOT in cache after prefetch: \(url.absoluteString)")
            }
        }

        logger.info("📊 Cache verification: \(cachedCount) cached, \(missingCount) missing out of \(imageURLs.count) total")
    }

    /// Caches hero/thumbnail image with a custom key for offline retrieval
    private func cacheHeroImage(url: URL, bookmarkId: String) async {
        let cacheKey = "bookmark-\(bookmarkId)-hero"
        logger.debug("Caching hero image with key: \(cacheKey)")

        // First check if already cached with custom key
        let isAlreadyCached = await withCheckedContinuation { continuation in
            ImageCache.default.retrieveImage(forKey: cacheKey) { result in
                switch result {
                case .success(let cacheResult):
                    continuation.resume(returning: cacheResult.image != nil)
                case .failure:
                    continuation.resume(returning: false)
                }
            }
        }

        if isAlreadyCached {
            logger.debug("Hero image already cached with key: \(cacheKey)")
            return
        }

        // Download and cache image with custom key
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<KFCrossPlatformImage?, Never>) in
            KingfisherManager.shared.retrieveImage(with: url) { result in
                switch result {
                case .success(let imageResult):
                    continuation.resume(returning: imageResult.image)
                case .failure(let error):
                    self.logger.error("Failed to download hero image: \(error.localizedDescription)")
                    continuation.resume(returning: nil)
                }
            }
        }

        if let image = result {
            // Store with custom key for offline access
            do {
                try await ImageCache.default.store(image, forKey: cacheKey)
                logger.info("✅ Cached hero image with key: \(cacheKey)")
            } catch {
                logger.error("Failed to cache hero image with key \(cacheKey): \(error.localizedDescription)")
            }
        } else {
            logger.warning("❌ Failed to cache hero image for bookmark: \(bookmarkId)")
        }
    }
}
