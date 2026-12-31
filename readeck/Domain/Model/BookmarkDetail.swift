import Foundation

struct BookmarkDetail {
    let id: String
    var title: String
    let url: String
    var description: String
    let siteName: String
    let authors: [String]
    let created: String
    let updated: String
    let wordCount: Int?
    let readingTime: Int?
    let hasArticle: Bool
    /// Whether the server has finished processing the bookmark. False right after
    /// creation while Readeck fetches and extracts the page; flips to true once done
    /// (even for photo/video bookmarks that never produce an article).
    let loaded: Bool
    var isMarked: Bool
    var isArchived: Bool
    var labels: [String]
    let thumbnailUrl: String
    let imageUrl: String
    let lang: String
    var content: String?
    var readProgress: Int?
    /// The user's own note. Empty for cached bookmarks, the offline cache does not store it.
    var note = ""
}

extension BookmarkDetail {
    static let empty = BookmarkDetail(
        id: "",
        title: "",
        url: "",
        description: "",
        siteName: "",
        authors: [],
        created: "",
        updated: "",
        wordCount: 0,
        readingTime: 0,
        hasArticle: false,
        loaded: false,
        isMarked: false,
        isArchived: false,
        labels: [],
        thumbnailUrl: "",
        imageUrl: "",
        lang: "",
        readProgress: 0
    )
}
