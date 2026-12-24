import Foundation

// swiftlint:disable discouraged_optional_boolean
/// One bookmark's not-yet-synced changes, merged into a single entry so the queue
/// never holds more than one pending change per bookmark.
struct PendingBookmarkChange: Codable, Equatable, Sendable {
    let bookmarkId: String
    var readProgress: Int?
    var readAnchor: String?
    /// Set by `resetProgress`. While true, `readProgress` is sent as-is instead of
    /// being compared against the server's value, so a reset to 0 isn't lost to the
    /// max-of-both rule that normal progress updates follow.
    var overridesServerProgress = false
    var isArchived: Bool?
    var isMarked: Bool?
    var addedLabels: Set<String> = []
    var removedLabels: Set<String> = []

    init(bookmarkId: String) {
        self.bookmarkId = bookmarkId
    }

    /// Folds a new change into this entry. The result always wins over what is stored,
    /// except for progress, which only grows unless a reset happened first.
    func merging(_ change: BookmarkChange) -> Self {
        var result = self
        switch change {
        case .progress(let progress, let anchor):
            if result.overridesServerProgress {
                result.readProgress = progress
                result.readAnchor = anchor
            } else {
                let merged = max(result.readProgress ?? 0, progress)
                if merged != result.readProgress {
                    result.readAnchor = anchor
                }
                result.readProgress = merged
            }
        case .resetProgress:
            result.readProgress = 0
            result.readAnchor = nil
            result.overridesServerProgress = true
        case .archive(let isArchived):
            result.isArchived = isArchived
        case .favorite(let isMarked):
            result.isMarked = isMarked
        // The last change wins and is always sent. An opposite one must not cancel out,
        // the earlier change may already be on its way to the server.
        case .addLabels(let labels):
            result.removedLabels.subtract(labels)
            result.addedLabels.formUnion(labels)
        case .removeLabels(let labels):
            result.addedLabels.subtract(labels)
            result.removedLabels.formUnion(labels)
        }
        return result
    }

    /// Overlays this change onto a freshly fetched bookmark, so the UI reflects it
    /// before the sync has reached the server.
    func applied(to bookmark: Bookmark) -> Bookmark {
        var result = bookmark
        if let isArchived { result.isArchived = isArchived }
        if let isMarked { result.isMarked = isMarked }
        result.readProgress = effectiveReadProgress(serverProgress: bookmark.readProgress)
        result.labels = applyingLabelChanges(to: bookmark.labels)
        return result
    }

    /// Same overlay for the reader/detail screen.
    func applied(to detail: BookmarkDetail) -> BookmarkDetail {
        var result = detail
        if let isArchived { result.isArchived = isArchived }
        if let isMarked { result.isMarked = isMarked }
        result.readProgress = effectiveReadProgress(serverProgress: detail.readProgress ?? 0)
        result.labels = applyingLabelChanges(to: detail.labels)
        return result
    }

    /// Builds the request to send to the server, or nil when there is nothing to send,
    /// e.g. a progress update that the max-rule drops because the server is already ahead.
    func updateRequest(serverProgress: Int?) -> BookmarkUpdateRequest? {
        var progress: Int?
        var anchor: String?
        if let readProgress, overridesServerProgress || readProgress > (serverProgress ?? 0) {
            progress = readProgress
            anchor = readAnchor
        }

        let labelsToAdd = addedLabels.isEmpty ? nil : Array(addedLabels)
        let labelsToRemove = removedLabels.isEmpty ? nil : Array(removedLabels)

        guard progress != nil || isArchived != nil || isMarked != nil || labelsToAdd != nil || labelsToRemove != nil else {
            return nil
        }

        return BookmarkUpdateRequest(
            addLabels: labelsToAdd,
            isArchived: isArchived,
            isMarked: isMarked,
            readAnchor: anchor,
            readProgress: progress,
            removeLabels: labelsToRemove
        )
    }

    private func effectiveReadProgress(serverProgress: Int) -> Int {
        guard let readProgress else { return serverProgress }
        return overridesServerProgress ? readProgress : max(readProgress, serverProgress)
    }

    private func applyingLabelChanges(to labels: [String]) -> [String] {
        guard !addedLabels.isEmpty || !removedLabels.isEmpty else { return labels }
        var result = labels.filter { !removedLabels.contains($0) }
        for label in addedLabels where !result.contains(label) {
            result.append(label)
        }
        return result
    }
}

extension BookmarksPage {
    func applying(_ pendingChanges: [String: PendingBookmarkChange]) -> Self {
        var result = self
        result.bookmarks = bookmarks.map { pendingChanges[$0.id]?.applied(to: $0) ?? $0 }
        return result
    }

    func filtered(by state: BookmarkState) -> Self {
        var result = self
        result.bookmarks = bookmarks.filter { bookmark in
            switch state {
            case .all: true
            case .unread: !bookmark.isArchived
            case .favorite: bookmark.isMarked
            case .archived: bookmark.isArchived
            }
        }
        return result
    }
}
// swiftlint:enable discouraged_optional_boolean
