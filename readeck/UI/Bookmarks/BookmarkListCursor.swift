import Foundation

/// Result of asking "what should be selected after archiving a bookmark?"
enum NextSelection: Equatable {
    /// Select the following bookmark in the list.
    case next(String)
    /// The archived bookmark was the last one — clear the selection.
    case clear
    /// Nothing to do (auto-advance not applicable for this id/list).
    case noop
}

/// Decides which bookmark to open after the one with `id` was archived.
///
/// Pure and side-effect free so the index math is unit-testable without any
/// SwiftUI or notification plumbing.
func nextSelection(after id: String, in ids: [String]) -> NextSelection {
    guard let currentIndex = ids.firstIndex(of: id) else {
        return .noop
    }
    let nextIndex = currentIndex + 1
    return nextIndex < ids.count ? .next(ids[nextIndex]) : .clear
}

/// What a list does with its reader after an article was archived or deleted.
enum ReaderChange: Equatable {
    case keep
    case close
    case open(String)
}

/// Applies the "After Archiving" setting to the reader of one list.
///
/// Every loaded list hears about the change, also those in other tabs. Only the list
/// whose reader shows the article may react, otherwise the others open articles too.
///
/// A deleted article can't stay open, so `.stay` and an unknown position close the reader.
func readerChange(
    afterMutating id: String,
    wasDeleted: Bool,
    openId: String?,
    mode: ArchiveAdvanceMode,
    in ids: [String]
) -> ReaderChange {
    guard openId == id else { return .keep }

    switch mode {
    case .stay:
        return wasDeleted ? .close : .keep
    case .returnToList:
        return .close
    case .nextArticle:
        switch nextSelection(after: id, in: ids) {
        case .next(let nextId): return .open(nextId)
        case .clear: return .close
        case .noop: return wasDeleted ? .close : .keep
        }
    }
}
