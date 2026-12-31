import Foundation

/// The changed texts, in the request as well as in the server's answer. Older servers answer
/// with 200 but leave out a field they do not support.
struct BookmarkTextsDto: Codable, Equatable {
    var title: String?
    var description: String?
    var note: String?
}

extension BookmarkTextsDto {
    init(_ changes: [BookmarkTexts.Field: String]) {
        self.init(title: changes[.title], description: changes[.description], note: changes[.note])
    }

    func toDomain() -> [BookmarkTexts.Field: String] {
        [.title: title, .description: description, .note: note].compactMapValues(\.self)
    }
}
