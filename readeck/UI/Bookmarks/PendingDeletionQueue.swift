import Foundation

/// Keeps deleted bookmarks in their list for three seconds, so a delete can be undone.
@MainActor
@Observable
final class PendingDeletionQueue {
    private(set) var items: [String: PendingDelete] = [:]

    func schedule(_ bookmark: Bookmark, delete: @escaping (Bookmark) async -> Void) {
        guard items[bookmark.id] == nil else { return }
        items[bookmark.id] = PendingDelete(bookmark: bookmark)
        startCountdown(for: bookmark.id)

        items[bookmark.id]?.deleteTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let item = items[bookmark.id] else { return }

            item.isDeleting = true
            items[bookmark.id] = item
            await delete(bookmark)
            items[bookmark.id]?.timer?.invalidate()
            items.removeValue(forKey: bookmark.id)
        }
    }

    /// Does nothing once the delete was sent. Cutting that request off would report a
    /// failed delete although the server may already have done it.
    func undo(bookmarkId: String) {
        guard let item = items[bookmarkId], !item.isDeleting else { return }
        items.removeValue(forKey: bookmarkId)
        item.deleteTask?.cancel()
        item.timer?.invalidate()
    }

    private func startCountdown(for bookmarkId: String) {
        // Scheduled on the main run loop, so the timer fires on the main thread.
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            let isRunning = MainActor.assumeIsolated {
                self?.advanceCountdown(for: bookmarkId) ?? false
            }
            if !isRunning {
                timer.invalidate()
            }
        }
        items[bookmarkId]?.timer = timer
    }

    /// Returns whether the countdown should keep running.
    private func advanceCountdown(for bookmarkId: String) -> Bool {
        guard let item = items[bookmarkId] else { return false }

        item.progress += 1.0 / 30.0 // 3 seconds / 0.1 interval = 30 steps
        // PendingDelete is not observable, writing it back is what updates the UI.
        items[bookmarkId] = item

        return item.progress < 1.0
    }
}

final class PendingDelete: Identifiable {
    let id = UUID()
    let bookmark: Bookmark
    var progress = 0.0
    var isDeleting = false
    var timer: Timer?
    var deleteTask: Task<Void, Never>?

    init(bookmark: Bookmark) {
        self.bookmark = bookmark
    }
}
