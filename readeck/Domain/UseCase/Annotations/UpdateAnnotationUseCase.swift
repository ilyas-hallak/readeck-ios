import Foundation

enum AnnotationChange: Equatable {
    case color(String)
    case note(String)
}

enum AnnotationUpdateError: Error, Equatable {
    /// The field to change has another value on the server than the one the user saw.
    case changedOnServer(Annotation)
    case removedOnServer
    /// The server accepted the request but dropped the note, like servers before 0.22 do.
    case noteNotSaved
}

protocol PUpdateAnnotationUseCase: Sendable {
    /// `annotation` is the version the user saw when making `change`.
    func execute(bookmarkId: String, annotation: Annotation, change: AnnotationChange) async throws -> Annotation
}

final class UpdateAnnotationUseCase: PUpdateAnnotationUseCase {
    private let repository: PAnnotationsRepository

    init(repository: PAnnotationsRepository) {
        self.repository = repository
    }

    func execute(bookmarkId: String, annotation: Annotation, change: AnnotationChange) async throws -> Annotation {
        let annotations = try await repository.fetchAnnotations(bookmarkId: bookmarkId)
        guard let current = annotations.first(where: { $0.id == annotation.id }) else {
            throw AnnotationUpdateError.removedOnServer
        }

        switch change {
        case .color(let color):
            guard [annotation.color, color].contains(current.color) else {
                throw AnnotationUpdateError.changedOnServer(current)
            }
            return try await repository.updateAnnotation(
                bookmarkId: bookmarkId, annotationId: annotation.id, color: color, note: nil
            )

        case .note(let note):
            guard [annotation.note, note].contains(current.note) else {
                throw AnnotationUpdateError.changedOnServer(current)
            }
            // The API demands a color, so the one the server has goes back unchanged.
            let updated = try await repository.updateAnnotation(
                bookmarkId: bookmarkId, annotationId: annotation.id, color: current.color, note: note
            )
            guard updated.note == note else { throw AnnotationUpdateError.noteNotSaved }
            return updated
        }
    }
}
