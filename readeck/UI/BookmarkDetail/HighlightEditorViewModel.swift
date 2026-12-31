import Foundation

@MainActor
@Observable
final class HighlightEditorViewModel {
    /// A change that hit a highlight somebody edited elsewhere in the meantime.
    struct Conflict {
        let change: AnnotationChange
        let server: Annotation
    }

    /// The server's limit. It counts Unicode code points, neither bytes nor visible characters.
    static let noteLimit = 1024

    private let updateAnnotationUseCase: PUpdateAnnotationUseCase
    private let getServerInfoUseCase: PGetServerInfoUseCase
    private let getAnnotationsUseCase: PGetBookmarkAnnotationsUseCase
    private let updateCachedHighlightsUseCase: PUpdateCachedHighlightsUseCase
    private let bookmarkId: String
    private let onChange: (Annotation) -> Void

    /// The highlight as last seen on the server, apart from a note the user is still editing.
    private var annotation: Annotation
    private var pendingColor: String?
    private var serverSupportsNotes = false
    /// Takes the errors once the editor is closed and cannot show them itself.
    @ObservationIgnored private var errorSink: ((String) -> Void)?
    /// Set while the editor slides away. An alert would vanish with it.
    @ObservationIgnored private var isClosing = false
    @ObservationIgnored private var lateError: String?

    var noteDraft: String
    var errorMessage: String?
    var conflict: Conflict?
    private(set) var isSaving = false

    var text: String { annotation.text }
    var color: String { pendingColor ?? annotation.color }
    var canEditNote: Bool { serverSupportsNotes }
    /// Without server info, e.g. offline, an existing note can still be read.
    var showsNote: Bool { serverSupportsNotes || !annotation.note.isEmpty }
    var noteLength: Int { trimmedDraft.unicodeScalars.count }
    var isNoteTooLong: Bool { noteLength > Self.noteLimit }
    var hasUnsavedNote: Bool { trimmedDraft != annotation.note.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canSaveNote: Bool { canEditNote && hasUnsavedNote && !isNoteTooLong && !isSaving }

    /// The server trims notes, so surrounding whitespace is no change.
    private var trimmedDraft: String { noteDraft.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// `onChange` gets every visible change right away, and the old state again when saving fails.
    init(
        annotation: Annotation,
        bookmarkId: String,
        factory: UseCaseFactory = DefaultUseCaseFactory.shared,
        onChange: @escaping (Annotation) -> Void
    ) {
        self.updateAnnotationUseCase = factory.makeUpdateAnnotationUseCase()
        self.getServerInfoUseCase = factory.makeGetServerInfoUseCase()
        self.getAnnotationsUseCase = factory.makeGetBookmarkAnnotationsUseCase()
        self.updateCachedHighlightsUseCase = factory.makeUpdateCachedHighlightsUseCase()
        self.annotation = annotation
        self.bookmarkId = bookmarkId
        self.noteDraft = annotation.note
        self.onChange = onChange
    }

    func loadCapabilities() async {
        guard let info = try? await getServerInfoUseCase.execute(endpoint: nil) else { return }
        serverSupportsNotes = info.capabilities.supportsAnnotationNotes
    }

    /// Whether removing the highlight would also lose a note, even one just written on the web.
    func removalLosesNote() async -> Bool {
        guard annotation.note.isEmpty, trimmedDraft.isEmpty else { return true }
        guard canEditNote else { return false }
        let current = try? await getAnnotationsUseCase.execute(bookmarkId: bookmarkId)
        return current?.contains { $0.id == annotation.id && !$0.note.isEmpty } ?? false
    }

    func selectColor(_ color: AnnotationColor) async {
        guard !isSaving, color.rawValue != annotation.color else { return }
        await save(.color(color.rawValue))
    }

    /// Returns whether the note is on the server, so the editor can close.
    func saveNote() async -> Bool {
        guard canSaveNote else { return false }
        return await save(.note(trimmedDraft))
    }

    /// Saves the user's version over the one from the server. Returns whether that worked.
    @discardableResult
    func keepOwnVersion(of conflict: Conflict) async -> Bool {
        switch conflict.change {
        case .color: annotation.color = conflict.server.color
        case .note: annotation.note = conflict.server.note
        }
        return await save(conflict.change)
    }

    func useServerVersion(of conflict: Conflict) async {
        switch conflict.change {
        case .color: adoptKeepingDraft(conflict.server)
        case .note: adopt(conflict.server)
        }
        await updateOfflineCopy(with: conflict.server)
    }

    func editorWillClose() {
        isClosing = true
    }

    func editorDidClose(reportingErrorsTo errorSink: @escaping (String) -> Void) {
        isClosing = true
        self.errorSink = errorSink
        if let message = lateError ?? errorMessage {
            errorSink(message)
        }
    }

    @discardableResult
    private func save(_ change: AnnotationChange) async -> Bool {
        isSaving = true
        defer {
            isSaving = false
            pendingColor = nil
        }
        if case .color(let color) = change { preview(color) }

        do {
            let updated = try await updateAnnotationUseCase.execute(
                bookmarkId: bookmarkId, annotation: annotation, change: change
            )
            switch change {
            case .color: adoptKeepingDraft(updated)
            case .note: adopt(updated)
            }
            await updateOfflineCopy(with: updated)
            return true
        } catch AnnotationUpdateError.changedOnServer(let server) {
            await handle(Conflict(change: change, server: server))
        } catch {
            Logger.viewModel.error("❌ Failed to update highlight: \(error.localizedDescription)")
            onChange(annotation)
            report(Self.message(for: error))
        }
        return false
    }

    private func preview(_ color: String) {
        pendingColor = color
        var preview = annotation
        preview.color = color
        onChange(preview)
    }

    private func updateOfflineCopy(with server: Annotation) async {
        await updateCachedHighlightsUseCase.execute(bookmarkId: bookmarkId, styles: [HighlightStyle(server)])
    }

    private func handle(_ conflict: Conflict) async {
        guard !isClosing else {
            // Nobody is left to ask, so the server's version stays.
            onChange(conflict.server)
            report("This highlight was changed elsewhere. Your change was not saved.".localized)
            await updateOfflineCopy(with: conflict.server)
            return
        }
        onChange(annotation)
        self.conflict = conflict
    }

    private func adopt(_ server: Annotation) {
        annotation = server
        noteDraft = server.note
        onChange(server)
    }

    /// Keeps an unsaved note and the version it is based on, so saving it later still
    /// notices a note that was changed elsewhere.
    private func adoptKeepingDraft(_ server: Annotation) {
        guard hasUnsavedNote else {
            adopt(server)
            return
        }
        annotation.color = server.color
        onChange(server)
    }

    private func report(_ message: String) {
        if let errorSink {
            errorSink(message)
        } else if isClosing {
            lateError = message
        } else {
            errorMessage = message
        }
    }

    private static func message(for error: Error) -> String {
        switch error as? AnnotationUpdateError {
        case .removedOnServer:
            "This highlight no longer exists. It was removed elsewhere.".localized
        case .noteNotSaved:
            "The server did not save the note.".localized
        case .changedOnServer, nil:
            "Could not save the change. Check your connection and try again.".localized
        }
    }
}
