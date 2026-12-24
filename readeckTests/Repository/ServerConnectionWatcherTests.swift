import Combine
import Foundation
import Synchronization
import Testing
@testable import readeck

@Suite("ServerConnectionWatcher Tests")
struct ServerConnectionWatcherTests {
    private final class FakeServer: Sendable {
        private let state: Mutex<(isAnswering: Bool, checks: Int)>
        var checks: Int { state.withLock { $0.checks } }

        init(isAnswering: Bool) {
            state = Mutex((isAnswering, 0))
        }

        func setAnswering(_ isAnswering: Bool) {
            state.withLock { $0.isAnswering = isAnswering }
        }

        func check() -> Bool {
            state.withLock {
                $0.checks += 1
                return $0.isAnswering
            }
        }
    }

    private final class UnreachableLog: Sendable {
        private let values = Mutex<[Bool]>([])
        var all: [Bool] { values.withLock { $0 } }
        func append(_ value: Bool) { values.withLock { $0.append(value) } }
    }

    private func makeSUT(_ server: FakeServer) -> (ServerConnectionWatcher, UnreachableLog, AnyCancellable) {
        let networkMonitor = NetworkMonitorRepository()
        let log = UnreachableLog()
        let subscription = networkMonitor.isServerUnreachable.sink { log.append($0) }
        let watcher = ServerConnectionWatcher(
            networkMonitor: networkMonitor,
            retryInterval: .milliseconds(20)
        ) {
            server.check()
        }
        return (watcher, log, subscription)
    }

    @Test("A slow request does not take the app offline while the server answers")
    func answeringServerStaysOnline() async {
        let server = FakeServer(isAnswering: true)
        let (watcher, log, subscription) = makeSUT(server)

        watcher.checkConnection()
        await waitUntil { server.checks == 1 }
        try? await Task.sleep(for: .milliseconds(100))

        #expect(log.all == [false])
        #expect(server.checks == 1)
        subscription.cancel()
    }

    @Test("Goes offline when the server is gone and online again when it is back")
    func goesOfflineAndComesBack() async {
        let server = FakeServer(isAnswering: false)
        let (watcher, log, subscription) = makeSUT(server)

        watcher.checkConnection()
        await waitUntil { log.all == [false, true] }
        #expect(log.all == [false, true])

        server.setAnswering(true)
        await waitUntil { log.all == [false, true, false] }
        #expect(log.all == [false, true, false])
        subscription.cancel()
    }

    @Test("A slow server that still answers requests does not take the app offline")
    func slowServerStaysOnline() async {
        let networkMonitor = NetworkMonitorRepository()
        let log = UnreachableLog()
        let subscription = networkMonitor.isServerUnreachable.sink { log.append($0) }
        let checks = Mutex(0)
        let watcher = ServerConnectionWatcher(networkMonitor: networkMonitor, retryInterval: .milliseconds(20)) {
            // The check runs into its timeout while the slow request is still answered.
            try? await Task.sleep(for: .milliseconds(200))
            checks.withLock { $0 += 1 }
            return false
        }

        watcher.checkConnection()
        watcher.reportAnswer()
        await waitUntil { checks.withLock { $0 } == 1 }
        try? await Task.sleep(for: .milliseconds(100))

        #expect(log.all == [false])
        subscription.cancel()
    }

    @Test("An answer brings the app back online without waiting for the next check")
    func answerEndsOfflineMode() async {
        let networkMonitor = NetworkMonitorRepository()
        let log = UnreachableLog()
        let subscription = networkMonitor.isServerUnreachable.sink { log.append($0) }
        let watcher = ServerConnectionWatcher(networkMonitor: networkMonitor, retryInterval: .seconds(1)) { false }

        watcher.checkConnection()
        await waitUntil { log.all == [false, true] }
        watcher.reportAnswer()

        #expect(log.all == [false, true, false])
        subscription.cancel()
    }

    @Test("Asks less and less often while the server stays away")
    func checksBackOff() async {
        let server = FakeServer(isAnswering: false)
        let watcher = ServerConnectionWatcher(
            networkMonitor: NetworkMonitorRepository(),
            retryInterval: .milliseconds(20),
            maxRetryInterval: .milliseconds(160)
        ) {
            server.check()
        }

        watcher.checkConnection()
        try? await Task.sleep(for: .milliseconds(620))

        // At 0, 20, 60, 140, 300, 460 and 620 ms. A fixed interval would make it about 30.
        #expect((2...7).contains(server.checks))
        server.setAnswering(true)
    }

    @Test("Notices a second outage as well")
    func noticesSecondOutage() async {
        let server = FakeServer(isAnswering: true)
        let (watcher, log, subscription) = makeSUT(server)
        watcher.checkConnection()
        await waitUntil { server.checks == 1 }

        server.setAnswering(false)
        // The first check may still be wrapping up, so report until it is picked up.
        await waitUntil {
            watcher.checkConnection()
            return log.all.last == true
        }

        #expect(log.all.last == true)
        server.setAnswering(true)
        await waitUntil { log.all.last == false }
        subscription.cancel()
    }

    private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while !condition() && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
