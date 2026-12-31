import Foundation

protocol PUpdateCachedHighlightsUseCase: Sendable {
    /// Gives highlights their new color and note in the offline copy of an article, if there is one.
    func execute(bookmarkId: String, styles: [HighlightStyle]) async
}

final class UpdateCachedHighlightsUseCase: PUpdateCachedHighlightsUseCase {
    private let offlineCacheRepository: POfflineCacheRepository

    init(offlineCacheRepository: POfflineCacheRepository) {
        self.offlineCacheRepository = offlineCacheRepository
    }

    func execute(bookmarkId: String, styles: [HighlightStyle]) async {
        do {
            try await offlineCacheRepository.updateHighlights(styles, inCachedArticle: bookmarkId)
        } catch {
            // The change is on the server, and the next online visit repairs the copy.
            Logger.sync.error("Failed to update highlights in cached article: \(error.localizedDescription)")
        }
    }
}
