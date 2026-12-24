//
//  OfflineGatedHTTPSession.swift
//  readeck
//

import Foundation
import Combine
import Synchronization

/// Fails requests at once while the user works offline or the server does not answer, and
/// cancels the requests that are still waiting when that starts. Callers then see the same
/// `URLError` as on a real offline device, so the existing offline paths apply.
///
/// It also reports requests that hang or fail to connect, see `ServerConnectionWatcher`.
final class OfflineGatedHTTPSession: HTTPSession {
    private struct InFlightRequest {
        let task: Task<(Data, URLResponse), Error>
        let isSignedIn: Bool
    }

    private struct State {
        var isForcedOffline = false
        var isServerUnreachable = false
        var inFlight: [UUID: InFlightRequest] = [:]

        /// Requests without a token belong to the login, maybe on another server.
        /// An unreachable old server must not block them.
        func isBlocked(isSignedIn: Bool) -> Bool {
            isForcedOffline || (isServerUnreachable && isSignedIn)
        }
    }

    private let base: HTTPSession
    private let slowRequestDelay: Duration
    private let onConnectionProblem: @Sendable () -> Void
    private let state = Mutex(State())
    // Set once in init and only released with self.
    nonisolated(unsafe) private var subscriptions = Set<AnyCancellable>()

    init(
        base: HTTPSession,
        isForcedOffline: AnyPublisher<Bool, Never>,
        isServerUnreachable: AnyPublisher<Bool, Never> = Just(false).eraseToAnyPublisher(),
        slowRequestDelay: Duration = .seconds(5),
        onConnectionProblem: @escaping @Sendable () -> Void = {}
    ) {
        self.base = base
        self.slowRequestDelay = slowRequestDelay
        self.onConnectionProblem = onConnectionProblem

        isForcedOffline
            .sink { [weak self] isForced in self?.update { $0.isForcedOffline = isForced } }
            .store(in: &subscriptions)
        isServerUnreachable
            .sink { [weak self] isUnreachable in self?.update { $0.isServerUnreachable = isUnreachable } }
            .store(in: &subscriptions)
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let id = UUID()
        let isSignedIn = request.value(forHTTPHeaderField: "Authorization") != nil
        guard let task = startTask(for: request, id: id, isSignedIn: isSignedIn) else {
            throw URLError(.notConnectedToInternet)
        }
        defer { unregister(id: id) }

        let slowRequestTimer = isSignedIn ? makeSlowRequestTimer() : nil
        defer { slowRequestTimer?.cancel() }

        do {
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            // A request cut off by going offline reads like any other offline failure.
            if state.withLock({ $0.isBlocked(isSignedIn: isSignedIn) }) { throw URLError(.notConnectedToInternet) }
            if isSignedIn, error.isConnectionFailure { onConnectionProblem() }
            throw error
        }
    }

    private func makeSlowRequestTimer() -> Task<Void, Never> {
        Task { [slowRequestDelay, onConnectionProblem] in
            try? await Task.sleep(for: slowRequestDelay)
            guard !Task.isCancelled else { return }
            onConnectionProblem()
        }
    }

    private func startTask(for request: URLRequest, id: UUID, isSignedIn: Bool) -> Task<(Data, URLResponse), Error>? {
        state.withLock { state in
            guard !state.isBlocked(isSignedIn: isSignedIn) else { return nil }
            let task = Task { [base] in try await base.data(for: request) }
            state.inFlight[id] = InFlightRequest(task: task, isSignedIn: isSignedIn)
            return task
        }
    }

    private func unregister(id: UUID) {
        state.withLock { _ = $0.inFlight.removeValue(forKey: id) }
    }

    private func update(_ change: (inout State) -> Void) {
        let blocked = state.withLock { state in
            change(&state)
            return state.inFlight.values.filter { state.isBlocked(isSignedIn: $0.isSignedIn) }
        }
        blocked.forEach { $0.task.cancel() }
    }
}

extension Error {
    /// The request never got an answer, as opposed to an answer that reports an error.
    var isConnectionFailure: Bool {
        guard let urlError = self as? URLError else { return false }
        switch urlError.code {
        case .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .networkConnectionLost, .notConnectedToInternet:
            return true
        default:
            return false
        }
    }
}
