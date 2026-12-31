//
//  PBookmarksRepository.swift
//  readeck
//
//  Created by Ilyas Hallak on 14.07.25.
//

import Foundation

protocol PBookmarksRepository: Sendable {
    // Bookmark API methods
    // swiftlint:disable:next discouraged_optional_collection
    func fetchBookmarks(state: BookmarkState?, limit: Int?, offset: Int?, search: String?, type: [BookmarkType]?, tag: String?, sort: String?) async throws -> BookmarksPage
    func fetchBookmark(id: String) async throws -> BookmarkDetail
    func fetchBookmarkArticle(id: String) async throws -> String
    func createBookmark(createRequest: CreateBookmarkRequest) async throws -> String
    func updateBookmark(id: String, updateRequest: BookmarkUpdateRequest) async throws
    /// Returns the texts the server confirms, which may lack a field it does not support.
    func updateBookmarkTexts(id: String, changes: [BookmarkTexts.Field: String]) async throws -> [BookmarkTexts.Field: String]
    func deleteBookmark(id: String) async throws
    func searchBookmarks(search: String) async throws -> BookmarksPage
    func createShareLink(id: String) async throws -> URL
    func shareByEmail(id: String, email: String, format: EmailShareFormat) async throws
}
