//
//  OfflineGatedHTTPSessionTests.swift
//  readeckTests
//

import Testing
import Foundation
import Combine
import Synchronization
@testable import readeck

/// Never answers, like a server behind a connection that drops every packet.
private final class HangingHTTPSession: HTTPSession {
    private let calls = Mutex(0)
    var callCount: Int { calls.withLock { $0 } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        calls.withLock { $0 += 1 }
        try await Task.sleep(for: .seconds(60))
        throw URLError(.timedOut)
    }
}

@Suite("OfflineGatedHTTPSession Tests")
struct OfflineGatedHTTPSessionTests {
    private let request = URLRequest(url: URL(string: "https://readeck.example.com/api/bookmarks")!)

    @Test("Requests pass through while online")
    func passesThroughWhileOnline() async throws {
        let base = MockHTTPSession(.json("{}"))
        let session = OfflineGatedHTTPSession(base: base, isForcedOffline: Just(false).eraseToAnyPublisher())

        let (data, _) = try await session.data(for: request)

        #expect(data == Data("{}".utf8))
        #expect(base.requests.count == 1)
    }

    @Test("Requests fail at once while forced offline")
    func failsFastWhileForcedOffline() async {
        let base = MockHTTPSession(.json("{}"))
        let session = OfflineGatedHTTPSession(base: base, isForcedOffline: Just(true).eraseToAnyPublisher())

        await #expect(throws: URLError(.notConnectedToInternet)) {
            _ = try await session.data(for: request)
        }
        #expect(base.requests.isEmpty)
    }

    @Test("Going offline cuts off a hanging request")
    func goingOfflineCancelsHangingRequest() async throws {
        let forcedOffline = CurrentValueSubject<Bool, Never>(false)
        let session = OfflineGatedHTTPSession(
            base: HangingHTTPSession(),
            isForcedOffline: forcedOffline.eraseToAnyPublisher()
        )
        let request = request
        let pending = Task { try await session.data(for: request) }
        try await Task.sleep(for: .milliseconds(50))

        let start = ContinuousClock.now
        forcedOffline.send(true)

        await #expect(throws: URLError(.notConnectedToInternet)) {
            _ = try await pending.value
        }
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    // MARK: - Server does not answer

    private var signedInRequest: URLRequest {
        var request = request
        request.setValue("Bearer token", forHTTPHeaderField: "Authorization")
        return request
    }

    @Test("A hanging request asks for a connection check and is cut off once the server is known to be gone")
    func hangingRequestIsCutOff() async throws {
        // The subject is thread-safe, it is just not marked Sendable.
        nonisolated(unsafe) let unreachable = CurrentValueSubject<Bool, Never>(false)
        let session = OfflineGatedHTTPSession(
            base: HangingHTTPSession(),
            isForcedOffline: Just(false).eraseToAnyPublisher(),
            isServerUnreachable: unreachable.eraseToAnyPublisher(),
            slowRequestDelay: .milliseconds(20),
            onConnectionProblem: { unreachable.send(true) },
            onAnswer: {}
        )

        let start = ContinuousClock.now
        await #expect(throws: URLError(.notConnectedToInternet)) {
            _ = try await session.data(for: signedInRequest)
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test("While the server is unreachable signed-in requests fail at once, the login still goes out")
    func unreachableServerBlocksOnlySignedInRequests() async throws {
        let base = MockHTTPSession(.json("{}"))
        let session = OfflineGatedHTTPSession(
            base: base,
            isForcedOffline: Just(false).eraseToAnyPublisher(),
            isServerUnreachable: Just(true).eraseToAnyPublisher()
        )

        await #expect(throws: URLError(.notConnectedToInternet)) {
            _ = try await session.data(for: signedInRequest)
        }
        #expect(base.requests.isEmpty)

        _ = try await session.data(for: request)
        #expect(base.requests.count == 1)
    }

    @Test("An unreachable old server does not block the sign-in on a new one")
    func unreachableServerDoesNotBlockAnotherHost() async throws {
        nonisolated(unsafe) let unreachable = CurrentValueSubject<Bool, Never>(false)
        let answers = Mutex(0)
        let session = OfflineGatedHTTPSession(
            base: MockHTTPSession(.json("{}")),
            isForcedOffline: Just(false).eraseToAnyPublisher(),
            isServerUnreachable: unreachable.eraseToAnyPublisher(),
            onConnectionProblem: {},
            onAnswer: { answers.withLock { $0 += 1 } }
        )
        _ = try await session.data(for: signedInRequest)
        unreachable.send(true)

        await #expect(throws: URLError(.notConnectedToInternet)) {
            _ = try await session.data(for: signedInRequest)
        }
        var newServerRequest = signedInRequest
        newServerRequest.url = URL(string: "https://new.example.org/api/profile")
        _ = try await session.data(for: newServerRequest)

        #expect(answers.withLock { $0 } == 2)
    }

    @Test("Only a missing answer asks for a connection check, a quick answer does not")
    func quickAnswerNeedsNoCheck() async throws {
        let checks = Mutex(0)
        let session = OfflineGatedHTTPSession(
            base: MockHTTPSession(.json("{}", status: 503)),
            isForcedOffline: Just(false).eraseToAnyPublisher(),
            slowRequestDelay: .milliseconds(50),
            onConnectionProblem: { checks.withLock { $0 += 1 } },
            onAnswer: {}
        )

        _ = try await session.data(for: signedInRequest)
        try await Task.sleep(for: .milliseconds(150))

        #expect(checks.withLock { $0 } == 0)
    }

    @Test("Connection failures are told apart from other errors")
    func connectionFailures() {
        #expect(URLError(.timedOut).isConnectionFailure)
        #expect(URLError(.cannotConnectToHost).isConnectionFailure)
        #expect(!URLError(.cancelled).isConnectionFailure)
        #expect(!URLError(.serverCertificateUntrusted).isConnectionFailure)
        #expect(!APIError.serverError(500).isConnectionFailure)
    }
}
