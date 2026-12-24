//
//  OfflineSettings.swift
//  readeck
//
//  Created by Ilyas Hallak on 08.11.25.
//

import Foundation

struct OfflineSettings: Codable {
    var enabled = false
    var maxUnreadArticles: Double = 20
    var saveImages = false
    var lastSyncDate: Date?

    /// Stored as `maxUnreadArticles` when every unread article should be kept.
    static let unlimited: Double = -1

    private static let limitChoices: [Double] = [10, 20, 50, 100, 250, 500, 1000]

    var maxUnreadArticlesInt: Int {
        Int(maxUnreadArticles)
    }

    /// Nil when there is no limit.
    var articleLimit: Int? {
        maxUnreadArticles < 0 ? nil : maxUnreadArticlesInt
    }

    /// The selectable limits. Older versions allowed other values, a saved one stays selectable.
    var availableLimits: [Double] {
        let limits = Set(Self.limitChoices).union(articleLimit == nil ? [] : [maxUnreadArticles])
        return limits.sorted() + [Self.unlimited]
    }

    var shouldSyncOnAppStart: Bool {
        guard enabled else { return false }

        // Sync if never synced before
        guard let lastSync = lastSyncDate else { return true }

        // Sync if more than 4 hours since last sync
        let fourHoursAgo = Date().addingTimeInterval(-4 * 60 * 60)
        return lastSync < fourHoursAgo
    }
}
