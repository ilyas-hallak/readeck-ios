import Foundation
import Testing
@testable import readeck

@Suite("ServerInfoRepository")
struct ServerInfoRepositoryTests {
    private final class StubInfoApiClient: PInfoApiClient, @unchecked Sendable {
        var isDown = false
        private(set) var requestCount = 0

        func getServerInfo(endpoint: String?) async throws -> ServerInfoDto {
            requestCount += 1
            if isDown { throw URLError(.cannotConnectToHost) }
            return ServerInfoDto(
                version: ServerInfoDto.VersionInfo(canonical: "0.23.6", release: "0.23.6", build: ""),
                features: []
            )
        }
    }

    @Test("A server that is back is asked again, right after it was unreachable")
    func recoversAfterOutage() async throws {
        let client = StubInfoApiClient()
        let sut = ServerInfoRepository(apiClient: client)
        client.isDown = true
        #expect(await sut.checkServerReachability() == false)

        client.isDown = false

        #expect(try await sut.getServerInfo().capabilities.supportsAnnotationNotes)
    }

    @Test("The info of a reachable server stays cached")
    func cachesReachableServer() async throws {
        let client = StubInfoApiClient()
        let sut = ServerInfoRepository(apiClient: client)

        #expect(await sut.checkServerReachability())
        _ = try await sut.getServerInfo()

        #expect(client.requestCount == 1)
    }
}
