//
//  InfoApiClient.swift
//  readeck
//
//  Created by Ilyas Hallak

import Foundation

protocol PInfoApiClient: Sendable {
    func getServerInfo(endpoint: String?) async throws -> ServerInfoDto
    func isServerAnswering() async -> Bool
}

final class InfoApiClient: PInfoApiClient {
    private let tokenProvider: TokenProvider
    private let session: HTTPSession
    private let logger = Logger.network

    init(
        tokenProvider: TokenProvider = KeychainTokenProvider(),
        session: HTTPSession = HTTPSessionFactory.makeDefault()
    ) {
        self.tokenProvider = tokenProvider
        self.session = session
    }

    func getServerInfo(endpoint: String? = nil) async throws -> ServerInfoDto {
        let baseEndpoint = try await resolveEndpoint(endpoint)
        let url = try buildInfoURL(baseEndpoint: baseEndpoint)
        var request = try await buildInfoRequest(url: url, useStoredEndpoint: endpoint == nil)

        HTTPHeadersHelper.shared.applyCustomHeaders(to: &request)

        logger.logNetworkRequest(method: "GET", url: url.absoluteString)

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for server info")
            throw APIError.invalidResponse
        }

        guard httpResponse.statusCode != 404 else {
            throw endpointNotAvailable(url)
        }

        guard 200...299 ~= httpResponse.statusCode else {
            logger.logNetworkError(method: "GET", url: url.absoluteString, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        guard !httpResponse.isHTMLPage else {
            throw endpointNotAvailable(url)
        }

        logger.logNetworkRequest(method: "GET", url: url.absoluteString, statusCode: httpResponse.statusCode)

        return try JSONDecoder().decode(ServerInfoDto.self, from: data)
    }

    /// Any HTTP answer counts, also an error: old servers have no `/api/info`.
    func isServerAnswering() async -> Bool {
        do {
            _ = try await getServerInfo()
            return true
        } catch {
            return !error.isConnectionFailure
        }
    }

    // MARK: - Private Helpers

    private func endpointNotAvailable(_ url: URL) -> APIError {
        logger.warning("Server has no /api/info at \(url.absoluteString)")
        return .endpointNotAvailable
    }

    private func resolveEndpoint(_ providedEndpoint: String?) async throws -> String {
        if let providedEndpoint {
            return providedEndpoint
        }
        if let storedEndpoint = await tokenProvider.getEndpoint() {
            return storedEndpoint
        }
        logger.error("No endpoint available for server info")
        throw APIError.invalidURL
    }

    private func buildInfoURL(baseEndpoint: String) throws -> URL {
        guard let url = URL(string: "\(baseEndpoint)/api/info") else {
            logger.error("Invalid endpoint URL for server info: \(baseEndpoint)")
            throw APIError.invalidURL
        }
        return url
    }

    private func buildInfoRequest(url: URL, useStoredEndpoint: Bool) async throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "accept")
        request.timeoutInterval = 5.0

        // Only add token if using stored endpoint (not custom endpoint)
        if useStoredEndpoint, let token = await tokenProvider.getToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        }

        return request
    }
}
