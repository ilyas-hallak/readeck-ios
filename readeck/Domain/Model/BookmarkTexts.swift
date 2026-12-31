import Foundation

/// The texts of a bookmark that the user can edit.
struct BookmarkTexts: Equatable, Sendable {
    enum Field: CaseIterable, Sendable {
        case title, description, note
    }

    var title = ""
    var description = ""
    var note = ""

    subscript(field: Field) -> String {
        get {
            switch field {
            case .title: title
            case .description: description
            case .note: note
            }
        }
        set {
            switch field {
            case .title: title = newValue
            case .description: description = newValue
            case .note: note = newValue
            }
        }
    }

    /// Without the whitespace the server drops as well, so it does not count as a change.
    var normalized: Self {
        Self(
            title: title.split(whereSeparator: \.isWhitespace).joined(separator: " "),
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

/// Tells open lists and readers about edited texts, sent with `.bookmarkTextsChanged`.
struct BookmarkTextsChange: Sendable {
    let bookmarkId: String
    let texts: BookmarkTexts
}

extension Bookmark {
    mutating func apply(_ texts: BookmarkTexts) {
        title = texts.title
        description = texts.description
    }
}

extension BookmarksPage {
    func applying(_ change: BookmarkTextsChange) -> Self {
        guard let index = bookmarks.firstIndex(where: { $0.id == change.bookmarkId }) else { return self }
        var result = self
        result.bookmarks[index].apply(change.texts)
        return result
    }
}

extension BookmarkDetail {
    var texts: BookmarkTexts {
        get { BookmarkTexts(title: title, description: description, note: note) }
        set {
            title = newValue.title
            description = newValue.description
            note = newValue.note
        }
    }
}
