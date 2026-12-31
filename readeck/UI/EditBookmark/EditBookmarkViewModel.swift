import Foundation

@MainActor
@Observable
final class EditBookmarkViewModel {
    enum LoadState {
        case loading, failed, loaded
    }

    /// The user's changes hit fields that somebody edited elsewhere in the meantime.
    struct Conflict {
        let original: BookmarkTexts
        let server: BookmarkTexts
        let fields: [BookmarkTexts.Field]

        /// The server's text from where it was changed, because an alert has no room for long ones.
        func serverExcerpt(of field: BookmarkTexts.Field, length: Int = 200, lead: Int = 30) -> String {
            let text = server[field]
            guard text.count > length else { return text }
            let unchanged = zip(text, original[field]).prefix { $0 == $1 }.count
            let start = min(max(unchanged - lead, 0), text.count - length)
            let excerpt = text.dropFirst(start).prefix(length)
            return (start > 0 ? "…" : "") + excerpt + (start + length < text.count ? "…" : "")
        }
    }

    /// The server's limit since 0.22. It counts Unicode code points, neither bytes nor visible characters.
    static let titleLimit = 1024

    private let getBookmarkUseCase: PGetBookmarkUseCase
    private let getServerInfoUseCase: PGetServerInfoUseCase
    private let editBookmarkTextsUseCase: PEditBookmarkTextsUseCase
    private let bookmarkId: String

    /// The texts on the server when the editor was opened.
    private var original = BookmarkTexts()
    /// Texts sent without an answer. The server may have saved them anyway.
    private var attempts: [BookmarkTexts] = []

    var draft = BookmarkTexts()
    var errorMessage: String?
    var conflict: Conflict?
    private(set) var loadState: LoadState = .loading
    private(set) var isSaving = false
    private(set) var canEditDescription = false
    private(set) var canEditNote = false

    var hasChanges: Bool { draft.normalized != original }
    var titleLength: Int { draft.normalized.title.unicodeScalars.count }
    var isTitleTooLong: Bool { titleLength > Self.titleLimit }
    var canSave: Bool { (hasChanges || !attempts.isEmpty) && isTitleValid && !isSaving }

    /// Bookmarks the server could not fetch have no title. That must not block the other fields.
    private var isTitleValid: Bool {
        let title = draft.normalized.title
        return title == original.title || (!title.isEmpty && !isTitleTooLong)
    }

    init(bookmarkId: String, factory: UseCaseFactory = DefaultUseCaseFactory.shared) {
        self.bookmarkId = bookmarkId
        self.getBookmarkUseCase = factory.makeGetBookmarkUseCase()
        self.getServerInfoUseCase = factory.makeGetServerInfoUseCase()
        self.editBookmarkTextsUseCase = factory.makeEditBookmarkTextsUseCase()
    }

    func load() async {
        guard loadState != .loaded else { return }
        loadState = .loading
        do {
            let texts = try await getBookmarkUseCase.execute(id: bookmarkId).texts
            let info = try await getServerInfoUseCase.execute(endpoint: nil)
            guard info.isReachable else { throw URLError(.cannotConnectToHost) }
            canEditDescription = info.capabilities.supportsBookmarkDescriptionEdit
            canEditNote = info.capabilities.supportsBookmarkNotes
            original = texts.normalized
            draft = original
            loadState = .loaded
        } catch {
            Logger.viewModel.error("❌ Failed to load bookmark for editing: \(error.localizedDescription)")
            loadState = .failed
        }
    }

    /// Returns whether the texts are on the server, so the editor can close.
    func save() async -> Bool {
        guard canSave else { return false }
        isSaving = true
        defer { isSaving = false }

        let edited = draft.normalized
        do {
            let texts = try await editBookmarkTextsUseCase.execute(
                bookmarkId: bookmarkId, original: original, edited: edited, attempts: attempts
            )
            attempts = []
            announce(texts)
            return true
        } catch EditBookmarkTextsError.changedOnServer(let server, let fields) {
            announce(server)
            conflict = Conflict(original: original, server: server, fields: fields)
            adoptSavedFields(from: server, edited: edited)
        } catch EditBookmarkTextsError.notSaved(let server, _) {
            announce(server)
            adoptSavedFields(from: server, edited: edited)
            errorMessage = "The server did not save all changes.".localized
        } catch {
            attempts.append(edited)
            // The user stopped it, the text stays in the editor.
            guard !Task.isCancelled else { return false }
            Logger.viewModel.error("❌ Failed to save bookmark texts: \(error.localizedDescription)")
            errorMessage = Self.message(for: error)
        }
        return false
    }

    /// Call when the editor closes. If the last save got no answer, the open screens
    /// still need to learn what the server has.
    func announceUnansweredSave() async {
        guard !attempts.isEmpty else { return }
        attempts = []
        guard let texts = try? await editBookmarkTextsUseCase.currentTexts(bookmarkId: bookmarkId) else { return }
        announce(texts)
    }

    /// The server's texts are known again. What it saved for the user is no longer a change.
    private func adoptSavedFields(from server: BookmarkTexts, edited: BookmarkTexts) {
        for field in BookmarkTexts.Field.allCases {
            let isSaved = (attempts + [edited]).contains {
                $0[field] != original[field] && server.matches($0, in: field)
            }
            if isSaved { original[field] = server[field] }
        }
        attempts = []
    }

    /// Tells open lists and readers what the server has now.
    private func announce(_ texts: BookmarkTexts) {
        NotificationCenter.default.post(
            name: .bookmarkTextsChanged,
            object: BookmarkTextsChange(bookmarkId: bookmarkId, texts: texts)
        )
    }

    /// Saves the user's texts over the ones from the server.
    func keepOwnVersion(of conflict: Conflict) async -> Bool {
        for field in conflict.fields {
            original[field] = conflict.server[field]
        }
        return await save()
    }

    /// Takes the server's texts for the fields in conflict. Other changes stay in the editor.
    func useServerVersion(of conflict: Conflict) {
        for field in conflict.fields {
            original[field] = conflict.server[field]
            draft[field] = conflict.server[field]
        }
    }

    private static func message(for error: Error) -> String {
        switch error {
        case APIError.serverError(404), APIError.serverErrorWithMessage(statusCode: 404, message: _):
            "The server could not find this bookmark. It may have been deleted.".localized
        default:
            "Could not save the change. Check your connection and try again.".localized
        }
    }
}
