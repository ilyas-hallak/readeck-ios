import Foundation

protocol PRemoveLabelsFromBookmarkUseCase: Sendable {
    func execute(bookmarkId: String, labels: [String]) async throws
    func execute(bookmarkId: String, label: String) async throws
}

final class RemoveLabelsFromBookmarkUseCase: PRemoveLabelsFromBookmarkUseCase {
    private let pendingChangesRepository: PPendingBookmarkChangesRepository

    init(pendingChangesRepository: PPendingBookmarkChangesRepository) {
        self.pendingChangesRepository = pendingChangesRepository
    }

    func execute(bookmarkId: String, labels: [String]) async throws {
        // Validierung der Labels
        guard !labels.isEmpty else {
            throw BookmarkUpdateError.emptyLabels
        }

        // Entferne leere Labels und Duplikate
        let cleanLabels = Array(Set(labels.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }))

        guard !cleanLabels.isEmpty else {
            throw BookmarkUpdateError.emptyLabels
        }

        try await pendingChangesRepository.enqueue(.removeLabels(cleanLabels), bookmarkId: bookmarkId)
    }

    // Convenience method for a single label
    func execute(bookmarkId: String, label: String) async throws {
        try await execute(bookmarkId: bookmarkId, labels: [label])
    }
}
