//
//  ServerConnectionWatcher.swift
//  readeck
//

import Foundation
import Synchronization

/// Takes the app offline when the server stops answering and brings it back by itself.
///
/// The network path alone can't tell: with a VPN or a captive portal it looks fine while
/// nothing gets through. A single slow or failed request is no proof either, so the small
/// `/api/info` request decides.
final class ServerConnectionWatcher: Sendable {
    private let networkMonitor: PNetworkMonitorRepository
    private let retryInterval: Duration
    private let isServerAnswering: @Sendable () async -> Bool
    private let isWatching = Mutex(false)

    init(
        networkMonitor: PNetworkMonitorRepository,
        retryInterval: Duration = .seconds(5),
        isServerAnswering: @escaping @Sendable () async -> Bool
    ) {
        self.networkMonitor = networkMonitor
        self.retryInterval = retryInterval
        self.isServerAnswering = isServerAnswering
    }

    /// Call when a request hangs or fails to connect. Does nothing while a check is running.
    func checkConnection() {
        let isFirst = isWatching.withLock { isWatching in
            defer { isWatching = true }
            return !isWatching
        }
        guard isFirst else { return }

        Task {
            await watchUntilServerAnswers()
            isWatching.withLock { $0 = false }
        }
    }

    private func watchUntilServerAnswers() async {
        guard !(await isServerAnswering()) else { return }

        networkMonitor.reportConnectionFailure()
        repeat {
            try? await Task.sleep(for: retryInterval)
        } while !(await isServerAnswering())
        networkMonitor.reportConnectionSuccess()
    }
}
