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
/// `/api/info` request decides, unless another request gets its answer in the meantime.
final class ServerConnectionWatcher: Sendable {
    private struct State {
        var isWatching = false
        var isOffline = false
        /// Any request got an answer since the watch began.
        var hasAnswered = false
    }

    private let networkMonitor: PNetworkMonitorRepository
    private let retryInterval: Duration
    private let maxRetryInterval: Duration
    private let isServerAnswering: @Sendable () async -> Bool
    private let state = Mutex(State())

    init(
        networkMonitor: PNetworkMonitorRepository,
        retryInterval: Duration = .seconds(5),
        maxRetryInterval: Duration = .seconds(30),
        isServerAnswering: @escaping @Sendable () async -> Bool
    ) {
        self.networkMonitor = networkMonitor
        self.retryInterval = retryInterval
        self.maxRetryInterval = maxRetryInterval
        self.isServerAnswering = isServerAnswering
    }

    /// Call when a request hangs or fails to connect. Does nothing while a check is running.
    func checkConnection() {
        let isFirst = state.withLock { state in
            guard !state.isWatching else { return false }
            state = State(isWatching: true)
            return true
        }
        guard isFirst else { return }

        Task {
            await watchUntilServerAnswers()
            state.withLock { $0.isWatching = false }
        }
    }

    /// Call when a request got an answer. A slow server is not an unreachable one.
    func reportAnswer() {
        let wasOffline = state.withLock { state in
            state.hasAnswered = true
            defer { state.isOffline = false }
            return state.isOffline
        }
        if wasOffline { networkMonitor.reportConnectionSuccess() }
    }

    private func watchUntilServerAnswers() async {
        guard !(await isServerAnswering()), goOfflineUnlessAnswered() else { return }

        // A server can be away for hours, e.g. a home server without the VPN. Asking less
        // often lets the radio sleep.
        var delay = retryInterval
        repeat {
            try? await Task.sleep(for: delay)
            delay = min(delay * 2, maxRetryInterval)
        } while !(await hasAnswer())
        networkMonitor.reportConnectionSuccess()
    }

    private func goOfflineUnlessAnswered() -> Bool {
        let isOffline = state.withLock { state in
            state.isOffline = !state.hasAnswered
            return state.isOffline
        }
        if isOffline { networkMonitor.reportConnectionFailure() }
        return isOffline
    }

    private func hasAnswer() async -> Bool {
        if state.withLock({ $0.hasAnswered }) { return true }
        return await isServerAnswering()
    }
}
