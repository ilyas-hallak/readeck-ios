import Foundation

final class BookmarksRepository: PBookmarksRepository {
    private let api: PAPI

    init(api: PAPI) {
        self.api = api
    }

    // swiftlint:disable:next discouraged_optional_collection
    func fetchBookmarks(state: BookmarkState? = nil, limit: Int? = nil, offset: Int? = nil, search: String? = nil, type: [BookmarkType]? = nil, tag: String? = nil, sort: String? = nil) async throws -> BookmarksPage {
        let bookmarkDtos = try await api.getBookmarks(state: state, limit: limit, offset: offset, search: search, type: type, tag: tag, sort: sort)
        return bookmarkDtos.toDomain()
    }

    func fetchBookmark(id: String) async throws -> BookmarkDetail {
        let bookmarkDetailDto = try await api.getBookmark(id: id)
        return BookmarkDetail(
            id: bookmarkDetailDto.id,
            title: bookmarkDetailDto.title,
            url: bookmarkDetailDto.url,
            description: bookmarkDetailDto.description,
            siteName: bookmarkDetailDto.siteName,
            authors: bookmarkDetailDto.authors ?? [],
            created: bookmarkDetailDto.created,
            updated: bookmarkDetailDto.updated,
            wordCount: bookmarkDetailDto.wordCount,
            readingTime: bookmarkDetailDto.readingTime,
            hasArticle: bookmarkDetailDto.hasArticle,
            loaded: bookmarkDetailDto.loaded,
            isMarked: bookmarkDetailDto.isMarked,
            isArchived: bookmarkDetailDto.isArchived,
            labels: bookmarkDetailDto.labels,
            thumbnailUrl: bookmarkDetailDto.resources.thumbnail?.src ?? "",
            imageUrl: bookmarkDetailDto.resources.image?.src ?? "",
            lang: bookmarkDetailDto.lang ?? "",
            readProgress: bookmarkDetailDto.readProgress,
            note: bookmarkDetailDto.note ?? ""
        )
    }

    func fetchBookmarkArticle(id: String) async throws -> String {
        try await api.getBookmarkArticle(id: id)
    }

    func createBookmark(createRequest: CreateBookmarkRequest) async throws -> String {
        let dto = CreateBookmarkRequestDto(
            url: createRequest.url,
            title: createRequest.title,
            labels: createRequest.labels
        )

        let response = try await api.createBookmark(createRequest: dto)

        // Check whether creation succeeded
        guard response.status == 0 || response.status == 202 else {
            throw CreateBookmarkError.serverError(response.message)
        }

        return response.message
    }

    func deleteBookmark(id: String) async throws {
        try await api.deleteBookmark(id: id)
    }

    func updateBookmark(id: String, updateRequest: BookmarkUpdateRequest) async throws {
        let dto = UpdateBookmarkRequestDto(
            addLabels: updateRequest.addLabels,
            isArchived: updateRequest.isArchived,
            isDeleted: updateRequest.isDeleted,
            isMarked: updateRequest.isMarked,
            labels: updateRequest.labels,
            readAnchor: updateRequest.readAnchor,
            readProgress: updateRequest.readProgress,
            removeLabels: updateRequest.removeLabels,
            title: updateRequest.title
        )

        try await api.updateBookmark(id: id, updateRequest: dto)
    }

    func updateBookmarkTexts(id: String, changes: [BookmarkTexts.Field: String]) async throws -> [BookmarkTexts.Field: String] {
        try await api.updateBookmarkTexts(id: id, changes: BookmarkTextsDto(changes)).toDomain()
    }

    func searchBookmarks(search: String) async throws -> BookmarksPage {
        try await api.searchBookmarks(search: search).toDomain()
    }

    func createShareLink(id: String) async throws -> URL {
        let dto = try await api.getBookmarkShareLink(id: id)
        guard let url = URL(string: dto.url) else {
            throw APIError.invalidResponse
        }
        return url
    }

    func shareByEmail(id: String, email: String, format: EmailShareFormat) async throws {
        let dto = ShareBookmarkEmailRequestDto(email: email, format: format.rawValue)
        try await api.shareBookmarkByEmail(id: id, request: dto)
    }
}
