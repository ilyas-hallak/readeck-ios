import SwiftUI

struct HighlightEditorView: View {
    @State private var viewModel: HighlightEditorViewModel
    @State private var isConfirmingDiscard = false
    @State private var isConfirmingRemoval = false
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.dismiss) private var dismiss

    private let onRemove: () -> Void
    private let onLateError: (String) -> Void

    /// `onRemove` is called when the user wants the highlight gone, `onLateError` for errors
    /// that arrive after the editor was closed.
    init(
        viewModel: HighlightEditorViewModel,
        onRemove: @escaping () -> Void,
        onLateError: @escaping (String) -> Void
    ) {
        _viewModel = State(wrappedValue: viewModel)
        self.onRemove = onRemove
        self.onLateError = onLateError
    }

    var body: some View {
        NavigationStack {
            form
                .navigationTitle("Highlight".localized)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent }
        }
        .presentationDetents(detents)
        .interactiveDismissDisabled(viewModel.hasUnsavedNote)
        .task(id: appSettings.isNetworkConnected) {
            await viewModel.loadCapabilities()
        }
        .onDisappear {
            viewModel.editorDidClose(reportingErrorsTo: onLateError)
        }
        .actionErrorAlert($viewModel.errorMessage)
        .alert("Discard your changes to the note?".localized, isPresented: $isConfirmingDiscard) {
            Button("Keep Editing".localized, role: .cancel) {}
            Button("Discard".localized, role: .destructive) { close() }
        }
        .highlightRemovalAlert(isPresented: $isConfirmingRemoval, onRemove: remove)
        .alert(
            "This highlight was changed elsewhere".localized,
            isPresented: isShowingConflict,
            presenting: viewModel.conflict
        ) { conflict in
            Button("Save My Version".localized) { keepOwnVersion(of: conflict) }
            Button("Use Server Version".localized) { useServerVersion(of: conflict) }
            Button("Cancel".localized, role: .cancel) {}
        } message: { conflict in
            Text(message(for: conflict))
        }
    }

    /// High enough for the note and the remove button. An iPad form sheet needs its full height for that.
    private var detents: Set<PresentationDetent> {
        UIDevice.isPad ? [.large] : [.height(500), .large]
    }

    private var form: some View {
        Form {
            Section {
                Text(viewModel.text)
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
            }

            Section {
                AnnotationColorPicker(selectedColor: viewModel.color) { color in
                    Task { await viewModel.selectColor(color) }
                }
                .disabled(!appSettings.isNetworkConnected || viewModel.isSaving)
            } footer: {
                if !appSettings.isNetworkConnected {
                    Text("Highlights can only be changed while you're online.".localized)
                }
            }

            if viewModel.showsNote {
                noteSection
            }

            Section {
                Button("Remove Highlight".localized, role: .destructive) {
                    Task {
                        if await viewModel.removalLosesNote() {
                            isConfirmingRemoval = true
                        } else {
                            remove()
                        }
                    }
                }
                .disabled(!appSettings.isNetworkConnected || viewModel.isSaving)
                .accessibilityIdentifier(AccessibilityID.HighlightEditor.removeButton)
            }
        }
        // Tight, so everything stays in reach above the keyboard.
        .listSectionSpacing(.compact)
        .contentMargins(.top, 8, for: .scrollContent)
    }

    private var noteSection: some View {
        Section {
            if viewModel.canEditNote {
                // Stays editable offline, so a note typed while the connection drops can be finished.
                TextField("Add a note".localized, text: $viewModel.noteDraft, axis: .vertical)
                    .lineLimit(3...5)
                    .disabled(viewModel.isSaving)
                    .accessibilityLabel("Note".localized)
                    .accessibilityIdentifier(AccessibilityID.HighlightEditor.noteField)
            } else {
                Text(viewModel.noteDraft)
            }
        } footer: {
            if viewModel.canEditNote {
                Text(verbatim: "\(viewModel.noteLength)/\(HighlightEditorViewModel.noteLimit)")
                    .monospacedDigit()
                    .foregroundStyle(viewModel.isNoteTooLong ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close".localized) {
                if viewModel.hasUnsavedNote {
                    isConfirmingDiscard = true
                } else {
                    close()
                }
            }
            .accessibilityIdentifier(AccessibilityID.HighlightEditor.closeButton)
        }
        if viewModel.canEditNote {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save".localized) {
                    Task {
                        if await viewModel.saveNote() { close() }
                    }
                }
                .disabled(!viewModel.canSaveNote || !appSettings.isNetworkConnected)
                .accessibilityIdentifier(AccessibilityID.HighlightEditor.saveButton)
            }
        }
    }

    private var isShowingConflict: Binding<Bool> {
        Binding(
            get: { viewModel.conflict != nil },
            set: { if !$0 { viewModel.conflict = nil } }
        )
    }

    private func message(for conflict: HighlightEditorViewModel.Conflict) -> String {
        switch conflict.change {
        case .color:
            "It has another color on the server now.".localized
        case .note where conflict.server.note.isEmpty:
            "The note was deleted on the server.".localized
        case .note:
            String(format: "The note on the server is now:\n%@".localized, conflict.server.note)
        }
    }

    private func keepOwnVersion(of conflict: HighlightEditorViewModel.Conflict) {
        Task {
            let isSaved = await viewModel.keepOwnVersion(of: conflict)
            if isSaved, case .note = conflict.change { close() }
        }
    }

    private func useServerVersion(of conflict: HighlightEditorViewModel.Conflict) {
        Task { await viewModel.useServerVersion(of: conflict) }
    }

    private func remove() {
        onRemove()
        close()
    }

    private func close() {
        viewModel.editorWillClose()
        dismiss()
    }
}
