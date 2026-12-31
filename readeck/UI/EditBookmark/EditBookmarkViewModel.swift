import Foundation

@MainActor
@Observable
final class EditBookmarkViewModel {
    enum LoadState {
        case loading, failed, loaded
    }

    /// The user's changes hit fields that somebody edited elsewhere in the meantime.
    struct Conflict {
        let server: BookmarkTexts
        let fields: [BookmarkTexts.Field]
    }

    /// The server's limit since 0.22. It counts Unicode code points, neither bytes nor visible characters.
    static let titleLimit = 1024

    private let getBookmarkUseCase: PGetBookmarkUseCase
    private let getServerInfoUseCase: PGetServerInfoUseCase
    private let editBookmarkTextsUseCase: PEditBookmarkTextsUseCase
    private let bookmarkId: String

    /// The texts on the server when the editor was opened.
    private var original = BookmarkTexts()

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
    var canSave: Bool { hasChanges && isTitleValid && !isSaving }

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

        do {
            let texts = try await editBookmarkTextsUseCase.execute(
                bookmarkId: bookmarkId, original: original, edited: draft.normalized
            )
            NotificationCenter.default.post(
                name: .bookmarkTextsChanged,
                object: BookmarkTextsChange(bookmarkId: bookmarkId, texts: texts)
            )
            return true
        } catch EditBookmarkTextsError.changedOnServer(let server, let fields) {
            conflict = Conflict(server: server, fields: fields)
        } catch {
            Logger.viewModel.error("❌ Failed to save bookmark texts: \(error.localizedDescription)")
            errorMessage = Self.message(for: error)
        }
        return false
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
        case EditBookmarkTextsError.notSaved:
            "The server did not save all changes.".localized
        case APIError.serverError(404), APIError.serverErrorWithMessage(statusCode: 404, message: _):
            "The server could not find this bookmark. It may have been deleted.".localized
        default:
            "Could not save the change. Check your connection and try again.".localized
        }
    }
}
