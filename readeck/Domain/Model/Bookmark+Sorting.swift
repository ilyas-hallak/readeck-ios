import Foundation

extension Array where Element == Bookmark {
    /// Sorts like the server does for the same settings, for lists that come from the cache.
    func sorted(by field: BookmarkSortField, direction: BookmarkSortDirection) -> [Bookmark] {
        switch field {
        case .created: sorted(by: \.created, direction)
        case .published: sorted(by: { $0.published ?? "" }, direction)
        case .domain: sorted(by: { $0.site.lowercased() }, direction)
        case .duration: sorted(by: { $0.readingTime ?? 0 }, direction)
        case .site: sorted(by: { $0.siteName.lowercased() }, direction)
        case .title: sorted(by: { $0.title.lowercased() }, direction)
        }
    }

    private func sorted<Value: Comparable>(by value: (Bookmark) -> Value, _ direction: BookmarkSortDirection) -> [Bookmark] {
        sorted { direction == .ascending ? value($0) < value($1) : value($0) > value($1) }
    }
}
