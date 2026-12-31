import Foundation

enum EditBookmarkTextsError: Error, Equatable {
    /// Somebody changed the same fields elsewhere. Nothing was saved.
    case changedOnServer(BookmarkTexts, fields: [BookmarkTexts.Field])
    /// The server accepted the request but dropped these fields. The texts are what it has now.
    case notSaved(BookmarkTexts, fields: [BookmarkTexts.Field])
}

protocol PEditBookmarkTextsUseCase: Sendable {
    /// Saves the fields that differ between `original` and `edited`, and returns the texts now on the server.
    func execute(bookmarkId: String, original: BookmarkTexts, edited: BookmarkTexts) async throws -> BookmarkTexts
}

final class EditBookmarkTextsUseCase: PEditBookmarkTextsUseCase {
    private let repository: PBookmarksRepository
    private let offlineCacheRepository: POfflineCacheRepository

    init(repository: PBookmarksRepository, offlineCacheRepository: POfflineCacheRepository) {
        self.repository = repository
        self.offlineCacheRepository = offlineCacheRepository
    }

    func execute(bookmarkId: String, original: BookmarkTexts, edited: BookmarkTexts) async throws -> BookmarkTexts {
        // The server does not check for conflicts, the last writer wins.
        let server = try await repository.fetchBookmark(id: bookmarkId).texts.normalized
        let changes = BookmarkTexts.Field.allCases.filter {
            edited[$0] != original[$0] && edited[$0] != server[$0]
        }
        let fieldsToSend = changes.filter { server.matches(original, in: $0) }
        // A field that already matches the edited text was saved by an earlier, interrupted try.
        let conflicts = changes.filter { !fieldsToSend.contains($0) && !server.matches(edited, in: $0) }
        guard conflicts.isEmpty else {
            await offlineCacheRepository.updateCachedTexts(server, bookmarkId: bookmarkId)
            throw EditBookmarkTextsError.changedOnServer(server, fields: conflicts)
        }

        let saved = try await save(fieldsToSend, of: edited, bookmarkId: bookmarkId)
        let result = saved.reduce(into: server) { $0[$1.key] = $1.value }
        await offlineCacheRepository.updateCachedTexts(result, bookmarkId: bookmarkId)

        let missing = fieldsToSend.filter { saved[$0] == nil }
        guard missing.isEmpty else { throw EditBookmarkTextsError.notSaved(result, fields: missing) }
        return result
    }

    private func save(
        _ fields: [BookmarkTexts.Field],
        of texts: BookmarkTexts,
        bookmarkId: String
    ) async throws -> [BookmarkTexts.Field: String] {
        guard !fields.isEmpty else { return [:] }
        let changes = Dictionary(uniqueKeysWithValues: fields.map { ($0, texts[$0]) })
        return try await repository.updateBookmarkTexts(id: bookmarkId, changes: changes)
    }
}
