//
//  BookmarkListCursorTests.swift
//  readeckTests
//

import Foundation
import Testing
@testable import readeck

@Suite("Bookmark List Cursor")
struct BookmarkListCursorTests {

    @Test("Returns the following bookmark when one exists")
    func nextExists_ReturnsNext() {
        let ids = ["a", "b", "c"]
        #expect(nextSelection(after: "a", in: ids) == .next("b"))
        #expect(nextSelection(after: "b", in: ids) == .next("c"))
    }

    @Test("Clears selection when the archived bookmark was the last one")
    func lastBookmark_ReturnsClear() {
        #expect(nextSelection(after: "c", in: ["a", "b", "c"]) == .clear)
    }

    @Test("No-op when the id is not in the list")
    func idNotInList_ReturnsNoop() {
        #expect(nextSelection(after: "x", in: ["a", "b", "c"]) == .noop)
    }

    @Test("No-op for an empty list")
    func emptyList_ReturnsNoop() {
        #expect(nextSelection(after: "a", in: []) == .noop)
    }

    @Test("Clears selection for a single-element list")
    func singleElement_ReturnsClear() {
        #expect(nextSelection(after: "a", in: ["a"]) == .clear)
    }
}

@Suite("Reader change after archiving or deleting")
struct ReaderChangeTests {
    private let ids = ["a", "b", "c"]

    @Test("A list whose reader is closed or shows another article does nothing", arguments: [nil, "b"], [false, true])
    func otherListsKeepTheirReader(openId: String?, wasDeleted: Bool) {
        for mode in ArchiveAdvanceMode.allCases {
            #expect(readerChange(afterMutating: "a", wasDeleted: wasDeleted, openId: openId, mode: mode, in: ids) == .keep)
        }
    }

    @Test("The list with the open article follows the setting")
    func openArticleFollowsSetting() {
        #expect(readerChange(afterMutating: "a", wasDeleted: false, openId: "a", mode: .stay, in: ids) == .keep)
        #expect(readerChange(afterMutating: "a", wasDeleted: false, openId: "a", mode: .returnToList, in: ids) == .close)
        #expect(readerChange(afterMutating: "a", wasDeleted: false, openId: "a", mode: .nextArticle, in: ids) == .open("b"))
        #expect(readerChange(afterMutating: "c", wasDeleted: false, openId: "c", mode: .nextArticle, in: ids) == .close)
    }

    @Test("A deleted article never stays open")
    func deletedArticleCloses() {
        #expect(readerChange(afterMutating: "a", wasDeleted: true, openId: "a", mode: .stay, in: ids) == .close)
        #expect(readerChange(afterMutating: "x", wasDeleted: true, openId: "x", mode: .nextArticle, in: ids) == .close)
        #expect(readerChange(afterMutating: "x", wasDeleted: false, openId: "x", mode: .nextArticle, in: ids) == .keep)
    }
}
