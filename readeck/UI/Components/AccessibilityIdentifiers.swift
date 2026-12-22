import Foundation

/// Stable identifiers for UI automation (Maestro, XCUITest).
/// Values are plain strings on purpose so Maestro flows can reference them directly.
enum AccessibilityID {
    enum Bookmarks {
        static let list = "bookmarks.list"
        static let addButton = "bookmarks.addButton"
        static func tab(_ tab: SidebarTab) -> String { "bookmarks.tab.\(tab)" }
        static func row(_ bookmarkId: String) -> String { "bookmarks.row.\(bookmarkId)" }
    }

    enum SwipeActionButton {
        static func id(_ action: SwipeAction) -> String { "bookmarks.swipe.\(action.rawValue)" }
    }

    enum AddBookmark {
        static let urlField = "addBookmark.urlField"
        static let titleField = "addBookmark.titleField"
        static let saveButton = "addBookmark.saveButton"
        static let closeButton = "addBookmark.closeButton"
        static let keyboardDoneButton = "addBookmark.keyboardDoneButton"
    }

    enum Reader {
        static let menuButton = "reader.menuButton"
        static let shareMenuItem = "reader.menu.share"
        static let readerSettingsMenuItem = "reader.menu.readerSettings"
        static let archiveMenuItem = "reader.menu.archive"
        static let favoriteButton = "reader.favoriteButton"
        static let archiveButton = "reader.archiveButton"
        static let openOriginalButton = "reader.openOriginalButton"
    }

    enum ShareSheet {
        static func option(_ option: ArticleShareOption) -> String { "shareSheet.option.\(option)" }
    }

    enum More {
        static func row(_ tab: SidebarTab) -> String { "more.row.\(tab)" }
    }

    enum Settings {
        static let enableOfflineReadingToggle = "settings.offlineReading.enableToggle"
        static let syncNowButton = "settings.offlineReading.syncNowButton"
        static let offlineReadingRow = "settings.offlineReading.row"
        static let simulateOfflineToggle = "settings.offlineReading.simulateOfflineToggle"
        static let previewCachedArticlesRow = "settings.offlineReading.previewCachedArticlesRow"
        static let saveImagesToggle = "settings.offlineReading.saveImagesToggle"
        static let sortDirectionPicker = "settings.sortDirectionPicker"
        static let listenToggle = "settings.listenToggle"
        static let backSwipeToggle = "settings.backSwipeToggle"
        static let unreadBadgeToggle = "settings.unreadBadgeToggle"
    }

    enum ReaderSettings {
        static let modernReaderToggle = "readerSettings.modernReaderToggle"
        static let hideProgressBarToggle = "readerSettings.hideProgressBarToggle"
        static let hideWordCountToggle = "readerSettings.hideWordCountToggle"
        static let hideHeroImageToggle = "readerSettings.hideHeroImageToggle"
        static let hideSummaryToggle = "readerSettings.hideSummaryToggle"
        static let horizontalMargin = "readerSettings.horizontalMargin"
        static let lineHeight = "readerSettings.lineHeight"
        static let fontSize = "readerSettings.fontSize"
        static func increase(_ setting: String) -> String { "\(setting).increase" }
        static func decrease(_ setting: String) -> String { "\(setting).decrease" }
    }

    enum Player {
        static let miniPlayPauseButton = "player.mini.playPauseButton"
        static let miniCloseButton = "player.mini.closeButton"
        static let playPauseButton = "player.playPauseButton"
        static let seekBackButton = "player.seekBackButton"
        static let nextButton = "player.nextButton"
    }

    enum ReleaseNotes {
        static let doneButton = "releaseNotes.doneButton"
    }
}
