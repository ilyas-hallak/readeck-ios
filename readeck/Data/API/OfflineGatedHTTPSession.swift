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
/// It also reports requests that hang or fail to connect, and those that got an answer,
/// see `ServerConnectionWatcher`.
final class OfflineGatedHTTPSession: HTTPSession {
    private struct InFlightRequest {
        let task: Task<(Data, URLResponse), Error>
        let signedInHost: String?
    }

    private struct State {
        var isForcedOffline = false
        var isServerUnreachable = false
        /// The server that stopped answering, or the current one as long as it answers.
        var serverHost: String?
        var inFlight: [UUID: InFlightRequest] = [:]

        /// Requests without a token or to another host belong to the login on a new server.
        /// An unreachable old server must not block them.
        func isBlocked(signedInHost: String?) -> Bool {
            if isForcedOffline { return true }
            guard isServerUnreachable, let signedInHost else { return false }
            return serverHost == nil || serverHost == signedInHost
        }
    }

    private let base: HTTPSession
    private let slowRequestDelay: Duration
    private let onAnswer: @Sendable () -> Void
    private let onConnectionProblem: @Sendable () -> Void
    private let state = Mutex(State())
    // Set once in init and only released with self.
    nonisolated(unsafe) private var subscriptions = Set<AnyCancellable>()

    init(
        base: HTTPSession,
        isForcedOffline: AnyPublisher<Bool, Never>,
        isServerUnreachable: AnyPublisher<Bool, Never> = Just(false).eraseToAnyPublisher(),
        slowRequestDelay: Duration = .seconds(5),
        onConnectionProblem: @escaping @Sendable () -> Void = {},
        onAnswer: @escaping @Sendable () -> Void = {}
    ) {
        self.base = base
        self.slowRequestDelay = slowRequestDelay
        self.onAnswer = onAnswer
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
        let signedInHost = signedInHost(of: request)
        guard let task = startTask(for: request, id: id, signedInHost: signedInHost) else {
            throw URLError(.notConnectedToInternet)
        }
        defer { unregister(id: id) }

        let slowRequestTimer = signedInHost == nil ? nil : makeSlowRequestTimer()
        defer { slowRequestTimer?.cancel() }

        do {
            let answer = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            if signedInHost != nil { onAnswer() }
            return answer
        } catch {
            // A request cut off by going offline reads like any other offline failure.
            if state.withLock({ $0.isBlocked(signedInHost: signedInHost) }) { throw URLError(.notConnectedToInternet) }
            if signedInHost != nil, error.isConnectionFailure { onConnectionProblem() }
            throw error
        }
    }

    /// Nil for a request without a token.
    private func signedInHost(of request: URLRequest) -> String? {
        guard request.value(forHTTPHeaderField: "Authorization") != nil, let url = request.url else { return nil }
        return "\(url.host() ?? ""):\(url.port ?? 0)"
    }

    private func makeSlowRequestTimer() -> Task<Void, Never> {
        Task { [slowRequestDelay, onConnectionProblem] in
            try? await Task.sleep(for: slowRequestDelay)
            guard !Task.isCancelled else { return }
            onConnectionProblem()
        }
    }

    private func startTask(for request: URLRequest, id: UUID, signedInHost: String?) -> Task<(Data, URLResponse), Error>? {
        state.withLock { state in
            guard !state.isBlocked(signedInHost: signedInHost) else { return nil }
            if let signedInHost, !state.isServerUnreachable { state.serverHost = signedInHost }
            let task = Task { [base] in try await base.data(for: request) }
            state.inFlight[id] = InFlightRequest(task: task, signedInHost: signedInHost)
            return task
        }
    }

    private func unregister(id: UUID) {
        state.withLock { _ = $0.inFlight.removeValue(forKey: id) }
    }

    private func update(_ change: (inout State) -> Void) {
        let blocked = state.withLock { state in
            change(&state)
            return state.inFlight.values.filter { state.isBlocked(signedInHost: $0.signedInHost) }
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
