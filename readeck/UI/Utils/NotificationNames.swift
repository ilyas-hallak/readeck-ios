import Foundation

extension Notification.Name {
    // MARK: - App Lifecycle
    static let settingsChanged = Notification.Name("SettingsChanged")
    static let setupStatusChanged = Notification.Name("SetupStatusChanged")

    // MARK: - Authentication
    static let unauthorizedAPIResponse = Notification.Name("UnauthorizedAPIResponse")

    // MARK: - UI Interactions
    static let dismissKeyboard = Notification.Name("DismissKeyboard")
    static let addBookmarkFromShare = Notification.Name("AddBookmarkFromShare")
    static let bookmarkDeleted = Notification.Name("BookmarkDeleted")
    static let bookmarkTextsChanged = Notification.Name("BookmarkTextsChanged")
    static let bookmarkArchived = Notification.Name("BookmarkArchived")
    static let bookmarkArchiveStateSynced = Notification.Name("BookmarkArchiveStateSynced")
    static let pendingBookmarkChangesDidChange = Notification.Name("PendingBookmarkChangesDidChange")

    // MARK: - User Preferences
    static let cardLayoutChanged = Notification.Name("cardLayoutChanged")
    static let tagSortOrderChanged = Notification.Name("tagSortOrderChanged")
}
