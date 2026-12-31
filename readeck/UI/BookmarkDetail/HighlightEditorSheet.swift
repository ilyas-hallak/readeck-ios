import SwiftUI

/// Presents the editor for a highlight, shared by both readers and the annotations list.
private struct HighlightEditorSheet: ViewModifier {
    @Binding var annotation: Annotation?
    let bookmarkId: String
    let onChange: (Annotation) -> Void
    let onRemove: (Annotation) -> Void
    let onError: (String) -> Void

    /// Removed once the sheet is gone, because an error alert cannot show up behind it.
    @State private var annotationToRemove: Annotation?

    func body(content: Content) -> some View {
        content
            .sheet(item: $annotation, onDismiss: removeIfRequested) { annotation in
                HighlightEditorView(
                    viewModel: HighlightEditorViewModel(
                        annotation: annotation, bookmarkId: bookmarkId, onChange: onChange
                    ),
                    onRemove: { annotationToRemove = annotation },
                    onLateError: onError
                )
            }
    }

    private func removeIfRequested() {
        guard let annotation = annotationToRemove else { return }
        annotationToRemove = nil
        onRemove(annotation)
    }
}

extension View {
    func highlightRemovalAlert(isPresented: Binding<Bool>, onRemove: @escaping () -> Void) -> some View {
        alert("Remove this highlight and its note?".localized, isPresented: isPresented) {
            Button("Cancel".localized, role: .cancel) {}
            Button("Remove".localized, role: .destructive, action: onRemove)
        }
    }

    func highlightEditorSheet(
        annotation: Binding<Annotation?>,
        bookmarkId: String,
        onChange: @escaping (Annotation) -> Void,
        onRemove: @escaping (Annotation) -> Void,
        onError: @escaping (String) -> Void
    ) -> some View {
        modifier(HighlightEditorSheet(
            annotation: annotation, bookmarkId: bookmarkId, onChange: onChange, onRemove: onRemove, onError: onError
        ))
    }

    /// The editor inside a reader, where every change shows up in the article.
    func readerHighlightEditor(
        annotation: Binding<Annotation?>,
        bookmarkId: String,
        viewModel: BookmarkDetailViewModel
    ) -> some View {
        highlightEditorSheet(
            annotation: annotation,
            bookmarkId: bookmarkId,
            onChange: { viewModel.annotationWasChanged($0) },
            onRemove: { annotation in
                Task { await viewModel.deleteAnnotation(bookmarkId: bookmarkId, annotationId: annotation.id) }
            },
            onError: { viewModel.actionErrorMessage = $0 }
        )
        .onDisappear {
            // Highlights of a closed article must not be undone from another screen.
            viewModel.discardHighlightUndo()
        }
    }
}
