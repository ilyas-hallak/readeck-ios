import Foundation

/// A single user action on a bookmark that may need to wait for a connection.
/// Queued as a `PendingBookmarkChange` until it can reach the server.
enum BookmarkChange: Equatable, Sendable {
    case progress(Int, anchor: String?)
    case resetProgress
    case archive(Bool)
    case favorite(Bool)
    case addLabels([String])
    case removeLabels([String])
}
