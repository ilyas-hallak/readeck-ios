import Foundation

protocol PAddLabelsToBookmarkUseCase: Sendable {
    func execute(bookmarkId: String, labels: [String]) async throws
    func execute(bookmarkId: String, label: String) async throws
}

final class AddLabelsToBookmarkUseCase: PAddLabelsToBookmarkUseCase {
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

        try await pendingChangesRepository.enqueue(.addLabels(cleanLabels), bookmarkId: bookmarkId)
    }

    // Convenience method for a single label
    func execute(bookmarkId: String, label: String) async throws {
        try await execute(bookmarkId: bookmarkId, labels: [label])
    }
}

// Custom error for label operations
enum BookmarkUpdateError: LocalizedError {
    case emptyLabels

    var errorDescription: String? {
        switch self {
        case .emptyLabels:
            return "Labels können nicht leer sein"
        }
    }
}
