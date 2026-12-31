import Foundation

final class AnnotationsRepository: PAnnotationsRepository {
    private let api: PAPI

    init(api: PAPI) {
        self.api = api
    }

    func createAnnotation(bookmarkId: String, color: String, startOffset: Int, endOffset: Int, startSelector: String, endSelector: String) async throws -> Annotation {
        try await api.createAnnotation(bookmarkId: bookmarkId, color: color, startOffset: startOffset, endOffset: endOffset, startSelector: startSelector, endSelector: endSelector)
            .toDomain()
    }

    func fetchAnnotations(bookmarkId: String) async throws -> [Annotation] {
        try await api.getBookmarkAnnotations(bookmarkId: bookmarkId).map { $0.toDomain() }
    }

    func updateAnnotation(bookmarkId: String, annotationId: String, color: String, note: String?) async throws -> Annotation {
        let annotations = try await api.updateAnnotation(
            bookmarkId: bookmarkId,
            annotationId: annotationId,
            updateRequest: UpdateAnnotationRequestDto(color: color, note: note)
        )
        guard let updated = annotations.first(where: { $0.id == annotationId }) else {
            throw APIError.invalidResponse
        }
        return updated.toDomain()
    }

    func deleteAnnotation(bookmarkId: String, annotationId: String) async throws {
        try await api.deleteAnnotation(bookmarkId: bookmarkId, annotationId: annotationId)
    }
}
