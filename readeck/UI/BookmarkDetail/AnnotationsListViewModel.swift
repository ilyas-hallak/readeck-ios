import Foundation

@MainActor
@Observable
final class AnnotationsListViewModel {
    private let getAnnotationsUseCase: PGetBookmarkAnnotationsUseCase
    private let deleteAnnotationUseCase: PDeleteAnnotationUseCase

    var annotations: [Annotation] = []
    var isLoading = false
    var errorMessage: String?
    var showErrorAlert = false
    /// Waits for the user's confirmation, because its note would be lost too.
    var annotationToConfirm: Annotation?

    /// Notified with the annotation ID after a successful deletion, so the reader behind
    /// this sheet (BookmarkDetailViewModel) can drop its own undo action and local copy.
    var onAnnotationDeleted: ((String) -> Void)?

    /// Notified with every changed highlight, so the reader can show it.
    var onAnnotationChanged: ((Annotation) -> Void)?

    init(_ factory: UseCaseFactory = DefaultUseCaseFactory.shared) {
        self.getAnnotationsUseCase = factory.makeGetBookmarkAnnotationsUseCase()
        self.deleteAnnotationUseCase = factory.makeDeleteAnnotationUseCase()
    }

    func loadAnnotations(for bookmarkId: String) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            annotations = try await getAnnotationsUseCase.execute(bookmarkId: bookmarkId)
        } catch {
            showError("Failed to load highlights".localized)
        }
    }

    func annotationWasChanged(_ annotation: Annotation) {
        if let index = annotations.firstIndex(where: { $0.id == annotation.id }) {
            annotations[index] = annotation
        }
        onAnnotationChanged?(annotation)
    }

    func showError(_ message: String) {
        errorMessage = message
        showErrorAlert = true
    }

    func requestDeletion(of annotation: Annotation, bookmarkId: String) async {
        guard annotation.note.isEmpty else {
            annotationToConfirm = annotation
            return
        }
        await deleteAnnotation(bookmarkId: bookmarkId, annotationId: annotation.id)
    }

    func deleteAnnotation(bookmarkId: String, annotationId: String) async {
        do {
            try await deleteAnnotationUseCase.execute(bookmarkId: bookmarkId, annotationId: annotationId)
            annotations.removeAll { $0.id == annotationId }
            onAnnotationDeleted?(annotationId)
        } catch {
            showError("Failed to delete highlight".localized)
        }
    }
}
