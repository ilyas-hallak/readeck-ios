import Foundation
import Testing
@testable import readeck

@Suite("Bookmark Sorting")
struct BookmarkSortingTests {
    private func bookmark(_ id: String, title: String, created: String, readingTime: Int?) -> Bookmark {
        Bookmark(
            id: id,
            title: title,
            url: "",
            href: "",
            description: "",
            authors: [],
            created: created,
            published: nil,
            updated: "",
            siteName: "",
            site: "",
            readingTime: readingTime,
            wordCount: nil,
            hasArticle: true,
            isArchived: false,
            isDeleted: false,
            isMarked: false,
            labels: [],
            lang: nil,
            loaded: true,
            readProgress: 0,
            documentType: "article",
            state: 0,
            textDirection: "ltr",
            type: "article",
            resources: BookmarkResources(article: nil, icon: nil, image: nil, log: nil, props: nil, thumbnail: nil)
        )
    }

    private var bookmarks: [Bookmark] {
        [
            bookmark("oldest", title: "banana", created: "2026-01-01T10:00:00Z", readingTime: 3),
            bookmark("newest", title: "Apple", created: "2026-03-01T10:00:00Z", readingTime: nil),
            bookmark("middle", title: "cherry", created: "2026-02-01T10:00:00Z", readingTime: 9)
        ]
    }

    @Test("Sorts by the chosen field and direction")
    func sortsByFieldAndDirection() {
        #expect(bookmarks.sorted(by: .created, direction: .descending).map(\.id) == ["newest", "middle", "oldest"])
        #expect(bookmarks.sorted(by: .created, direction: .ascending).map(\.id) == ["oldest", "middle", "newest"])
        #expect(bookmarks.sorted(by: .title, direction: .ascending).map(\.id) == ["newest", "oldest", "middle"])
        #expect(bookmarks.sorted(by: .duration, direction: .descending).map(\.id) == ["middle", "oldest", "newest"])
    }
}
