import SwiftUI

struct AnnotationsListView: View {
    let bookmarkId: String
    @State private var viewModel = AnnotationsListViewModel()
    @State private var annotationToEdit: Annotation?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var appSettings
    var onAnnotationTap: ((String) -> Void)?
    var onAnnotationChanged: ((Annotation) -> Void)?
    var onAnnotationDeleted: ((String) -> Void)?

    enum ViewState {
        case loading
        case empty
        case loaded([Annotation])
        case error(String)
    }

    private var viewState: ViewState {
        if viewModel.isLoading {
            return .loading
        }
        if let error = viewModel.errorMessage, viewModel.showErrorAlert {
            return .error(error)
        }
        if viewModel.annotations.isEmpty {
            return .empty
        }
        return .loaded(viewModel.annotations)
    }

    private var isConfirmingRemoval: Binding<Bool> {
        Binding(
            get: { viewModel.annotationToConfirm != nil },
            set: { if !$0 { viewModel.annotationToConfirm = nil } }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                switch viewState {
                case .loading:
                    HStack {
                        Spacer()
                        ProgressView()
                        Spacer()
                    }

                case .empty:
                    ContentUnavailableView(
                        "No Highlights",
                        systemImage: "pencil.slash",
                        description: Text("This bookmark has no highlights yet.")
                    )

                case .loaded(let annotations):
                    ForEach(annotations) { annotation in
                        AnnotationRow(
                            annotation: annotation,
                            onTap: {
                                onAnnotationTap?(annotation.id)
                                dismiss()
                            },
                            onEdit: { annotationToEdit = annotation }
                        )
                        .swipeActions(edge: .trailing, allowsFullSwipe: annotation.note.isEmpty) {
                            // The destructive role would take the row away before the user confirmed.
                            Button(role: annotation.note.isEmpty ? .destructive : nil) {
                                Task { await viewModel.requestDeletion(of: annotation, bookmarkId: bookmarkId) }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                    }

                case .error:
                    EmptyView()
                }
            }
            .oledScrollBackground(appSettings.theme.isOLED)
            .navigationTitle("Highlights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .task {
                viewModel.onAnnotationChanged = onAnnotationChanged
                viewModel.onAnnotationDeleted = onAnnotationDeleted
                await viewModel.loadAnnotations(for: bookmarkId)
            }
            .highlightEditorSheet(
                annotation: $annotationToEdit,
                bookmarkId: bookmarkId,
                onChange: { viewModel.annotationWasChanged($0) },
                onRemove: { annotation in
                    Task { await viewModel.deleteAnnotation(bookmarkId: bookmarkId, annotationId: annotation.id) }
                },
                onError: { viewModel.showError($0) }
            )
            .highlightRemovalAlert(isPresented: isConfirmingRemoval) { [annotation = viewModel.annotationToConfirm] in
                guard let annotation else { return }
                Task { await viewModel.deleteAnnotation(bookmarkId: bookmarkId, annotationId: annotation.id) }
            }
            .alert("Error", isPresented: $viewModel.showErrorAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                }
            }
        }
    }
}

private struct AnnotationRow: View {
    let annotation: Annotation
    let onTap: () -> Void
    let onEdit: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(highlightColor)
                        .frame(width: 4)
                    details
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onEdit) {
                Image(systemName: "square.and.pencil")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(editLabel)
            .accessibilityIdentifier(AccessibilityID.Annotations.editButton)
        }
        .padding(.vertical, 4)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !annotation.text.isEmpty {
                Text(annotation.text)
                    .font(.body)
                    .foregroundColor(.primary)
            }

            if !annotation.note.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "note.text")
                        .accessibilityHidden(true)
                    Text(annotation.note)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }

            Text(formatDate(annotation.created))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private var editLabel: String {
        ["Edit Highlight".localized, annotation.text, AnnotationColor(rawValue: annotation.color)?.localizedName]
            .compactMap(\.self)
            .joined(separator: ", ")
    }

    private var highlightColor: Color {
        AnnotationColor(rawValue: annotation.color)?.swiftUIColor(isDark: colorScheme == .dark) ?? .gray
    }

    private func formatDate(_ dateString: String) -> String {
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoFormatterNoMillis = ISO8601DateFormatter()
        isoFormatterNoMillis.formatOptions = [.withInternetDateTime]
        var date: Date?
        if let parsedDate = isoFormatter.date(from: dateString) {
            date = parsedDate
        } else if let parsedDate = isoFormatterNoMillis.date(from: dateString) {
            date = parsedDate
        }
        if let date {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .short
            displayFormatter.locale = .autoupdatingCurrent
            return displayFormatter.string(from: date)
        }
        return dateString
    }
}

#Preview {
    NavigationStack {
        AnnotationsListView(bookmarkId: "123")
    }
    .environment(AppSettings())
}
