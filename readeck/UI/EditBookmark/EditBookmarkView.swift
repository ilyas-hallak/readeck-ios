import SwiftUI

struct EditBookmarkView: View {
    @State private var viewModel: EditBookmarkViewModel
    @State private var isConfirmingDiscard = false
    @Environment(AppSettings.self) private var appSettings
    @Environment(\.dismiss) private var dismiss

    init(bookmarkId: String) {
        _viewModel = State(wrappedValue: EditBookmarkViewModel(bookmarkId: bookmarkId))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Edit Bookmark".localized)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent }
        }
        .interactiveDismissDisabled(viewModel.hasChanges || viewModel.isSaving)
        .task { await viewModel.load() }
        .actionErrorAlert($viewModel.errorMessage)
        .alert("Discard your changes?".localized, isPresented: $isConfirmingDiscard) {
            Button("Keep Editing".localized, role: .cancel) {}
            Button("Discard".localized, role: .destructive) { dismiss() }
        }
        .alert(
            "This bookmark was changed elsewhere".localized,
            isPresented: isShowingConflict,
            presenting: viewModel.conflict
        ) { conflict in
            Button("Save My Version".localized) {
                closeIfSaved { await viewModel.keepOwnVersion(of: conflict) }
            }
            Button("Use Server Version".localized) { viewModel.useServerVersion(of: conflict) }
            Button("Cancel".localized, role: .cancel) {}
        } message: { conflict in
            Text(message(for: conflict))
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.loadState {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            ContentUnavailableView {
                Label("Could not load the bookmark".localized, systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check your connection and try again.".localized)
            } actions: {
                Button("Try Again".localized) {
                    Task { await viewModel.load() }
                }
            }
        case .loaded:
            form
        }
    }

    private var form: some View {
        // Stays editable offline, so a text typed while the connection drops can be finished.
        Form {
            if !appSettings.isNetworkConnected {
                Section {
                    Label("You're offline. Changes can only be saved while you're online.".localized, systemImage: "wifi.slash")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            titleSection
            if viewModel.canEditDescription {
                Section("Description".localized) {
                    textField("Add a description", text: $viewModel.draft.description)
                        .accessibilityIdentifier(AccessibilityID.EditBookmark.descriptionField)
                }
            }
            if viewModel.canEditNote {
                Section("Note".localized) {
                    textField("Add a note", text: $viewModel.draft.note)
                        .accessibilityIdentifier(AccessibilityID.EditBookmark.noteField)
                }
            }
        }
        .disabled(viewModel.isSaving)
    }

    private var titleSection: some View {
        Section {
            TextField("Title".localized, text: $viewModel.draft.title, axis: .vertical)
                .lineLimit(1...5)
                .accessibilityIdentifier(AccessibilityID.EditBookmark.titleField)
        } header: {
            Text("Title".localized)
        } footer: {
            if viewModel.titleLength > EditBookmarkViewModel.titleLimit - 100 {
                Text(verbatim: "\(viewModel.titleLength)/\(EditBookmarkViewModel.titleLimit)")
                    .monospacedDigit()
                    .foregroundStyle(viewModel.isTitleTooLong ? .red : .secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func textField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder.localized, text: text, axis: .vertical)
            .lineLimit(3...10)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close".localized) {
                if viewModel.hasChanges {
                    isConfirmingDiscard = true
                } else {
                    dismiss()
                }
            }
            .disabled(viewModel.isSaving)
            .accessibilityIdentifier(AccessibilityID.EditBookmark.closeButton)
        }
        ToolbarItem(placement: .confirmationAction) {
            if viewModel.isSaving {
                ProgressView()
            } else {
                Button("Save".localized) {
                    closeIfSaved { await viewModel.save() }
                }
                .disabled(!viewModel.canSave || !appSettings.isNetworkConnected)
                .accessibilityIdentifier(AccessibilityID.EditBookmark.saveButton)
            }
        }
    }

    private var isShowingConflict: Binding<Bool> {
        Binding(
            get: { viewModel.conflict != nil },
            set: { if !$0 { viewModel.conflict = nil } }
        )
    }

    private func closeIfSaved(_ save: @escaping () async -> Bool) {
        Task {
            if await save() { dismiss() }
        }
    }

    private func message(for conflict: EditBookmarkViewModel.Conflict) -> String {
        conflict.fields
            .map { message(for: $0, serverText: conflict.server[$0]) }
            .joined(separator: "\n\n")
    }

    private func message(for field: BookmarkTexts.Field, serverText: String) -> String {
        // Descriptions and notes have no limit, an alert has.
        let excerpt = serverText.count > 200 ? serverText.prefix(200) + "…" : serverText
        return switch field {
        case .title:
            String(format: "The title on the server is now:\n%@".localized, excerpt)
        case .description where serverText.isEmpty:
            "The description was deleted on the server.".localized
        case .description:
            String(format: "The description on the server is now:\n%@".localized, excerpt)
        case .note where serverText.isEmpty:
            "The note was deleted on the server.".localized
        case .note:
            String(format: "The note on the server is now:\n%@".localized, excerpt)
        }
    }
}

/// Menu entry for the editor. Editing needs the server, so it is locked while offline.
struct EditBookmarkButton: View {
    let isOnline: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Edit".localized)
            if !isOnline {
                Text("Only available online".localized)
            }
            Image(systemName: "pencil")
        }
        .disabled(!isOnline)
        .accessibilityIdentifier(AccessibilityID.EditBookmark.menuItem)
    }
}
