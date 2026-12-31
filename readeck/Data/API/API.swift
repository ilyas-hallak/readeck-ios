//
//  API.swift
//  readeck
//
//  Created by Ilyas Hallak on 10.06.25.
//

import Foundation

protocol PAPI: Sendable {
    var tokenProvider: TokenProvider { get }
    func login(endpoint: String, username: String, password: String) async throws -> UserDto
    // swiftlint:disable:next discouraged_optional_collection
    func getBookmarks(state: BookmarkState?, limit: Int?, offset: Int?, search: String?, type: [BookmarkType]?, tag: String?, sort: String?) async throws -> BookmarksPageDto
    func getBookmark(id: String) async throws -> BookmarkDetailDto
    func getBookmarkArticle(id: String) async throws -> String
    func createBookmark(createRequest: CreateBookmarkRequestDto) async throws -> CreateBookmarkResponseDto
    func updateBookmark(id: String, updateRequest: UpdateBookmarkRequestDto) async throws
    func deleteBookmark(id: String) async throws
    func searchBookmarks(search: String) async throws -> BookmarksPageDto
    func getBookmarkLabels() async throws -> [BookmarkLabelDto]
    func getBookmarkAnnotations(bookmarkId: String) async throws -> [AnnotationDto]
    func createAnnotation(bookmarkId: String, color: String, startOffset: Int, endOffset: Int, startSelector: String, endSelector: String) async throws -> AnnotationDto
    func updateAnnotation(bookmarkId: String, annotationId: String, updateRequest: UpdateAnnotationRequestDto) async throws -> [AnnotationDto]
    func deleteAnnotation(bookmarkId: String, annotationId: String) async throws
    func getBookmarkShareLink(id: String) async throws -> BookmarkShareLinkDto
    func shareBookmarkByEmail(id: String, request: ShareBookmarkEmailRequestDto) async throws

    // OAuth methods
    func registerOAuthClient(endpoint: String, request: OAuthClientCreateDto) async throws -> OAuthClientResponseDto
    func exchangeOAuthToken(endpoint: String, request: OAuthTokenRequestDto) async throws -> OAuthTokenResponseDto
    func revokeOAuthToken() async throws
}

final class API: PAPI {
    let tokenProvider: TokenProvider
    private let session: HTTPSession
    private let logger = Logger.network

    /// Logout must not hang waiting for an unreachable server, so the revoke
    /// call gets a much shorter timeout than the session default.
    private static let revokeTimeoutInterval: TimeInterval = 5

    init(
        tokenProvider: TokenProvider = KeychainTokenProvider(),
        session: HTTPSession = HTTPSessionFactory.makeDefault()
    ) {
        self.tokenProvider = tokenProvider
        self.session = session
    }

    private var baseURL: String {
        get async {
            // Always get endpoint from tokenProvider (it has its own cache)
            guard let url = await tokenProvider.getEndpoint() else {
                return ""
            }
            return url
        }
    }

    private func handleUnauthorizedResponse(_ statusCode: Int) {
        if statusCode == 401 {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .unauthorizedAPIResponse, object: nil)
            }
        }
    }

    /// Builds an endpoint string from a path and query items, letting Foundation apply the
    /// percent-encoding. URLComponents leaves "+" untouched, which a server reads as a space,
    /// so it is escaped explicitly.
    private func makeEndpoint(path: String, queryItems: [URLQueryItem]) -> String {
        guard !queryItems.isEmpty else { return path }

        var components = URLComponents()
        components.queryItems = queryItems

        guard let query = components.percentEncodedQuery else { return path }
        return "\(path)?\(query.replacingOccurrences(of: "+", with: "%2B"))"
    }

    /// Unified request builder that ensures all headers are applied consistently
    private func buildRequest(
        url: String,
        method: HTTPMethod,
        body: Data? = nil,
        useBaseURL: Bool = true,
        additionalHeaders: [String: String] = [:]
    ) async throws -> URLRequest {
        let fullURL: String
        if useBaseURL {
            let baseURL = await self.baseURL
            let fullEndpoint = url.hasPrefix("/api") ? url : "/api\(url)"
            fullURL = "\(baseURL)\(fullEndpoint)"
        } else {
            // For login, url is already a full URL
            fullURL = url
        }

        guard let requestURL = URL(string: fullURL) else {
            throw APIError.invalidURL
        }

        var request = URLRequest(url: requestURL)
        request.httpMethod = method.rawValue

        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        if let token = await tokenProvider.getToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        for (key, value) in additionalHeaders {
            request.setValue(value, forHTTPHeaderField: key)
        }

        HTTPHeadersHelper.shared.applyCustomHeaders(to: &request)

        if let body {
            request.httpBody = body
        }

        return request
    }

    private func makeJSONRequestWithHeaders<T: Codable>(
        endpoint: String,
        method: HTTPMethod = .GET,
        body: Data? = nil,
        responseType: T.Type
    ) async throws -> (T, HTTPURLResponse) {
        let request = try await buildRequest(
            url: endpoint,
            method: method,
            body: body,
            useBaseURL: true
        )

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            handleUnauthorizedResponse(httpResponse.statusCode)
            throw APIError.serverError(httpResponse.statusCode)
        }

        let decoded = try JSONDecoder().decode(T.self, from: data)
        return (decoded, httpResponse)
    }

    // Separate method for JSON requests
    private func makeJSONRequest<T: Codable>(
        endpoint: String,
        method: HTTPMethod = .GET,
        body: Data? = nil,
        cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy,
        responseType: T.Type
    ) async throws -> T {
        var request = try await buildRequest(
            url: endpoint,
            method: method,
            body: body,
            useBaseURL: true
        )
        request.cachePolicy = cachePolicy

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            handleUnauthorizedResponse(httpResponse.statusCode)
            // Try to extract error message from response body
            if let errorResponse = try? JSONDecoder().decode(APIErrorResponse.self, from: data) {
                throw APIError.serverErrorWithMessage(statusCode: httpResponse.statusCode, message: errorResponse.message)
            }
            throw APIError.serverError(httpResponse.statusCode)
        }

        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct APIErrorResponse: Codable {
        let status: Int
        let message: String
    }

    // Separate method for string requests (HTML/text)
    private func makeStringRequest(
        endpoint: String,
        method: HTTPMethod = .GET,
        timeoutInterval: TimeInterval? = nil
    ) async throws -> String {
        var request = try await buildRequest(
            url: endpoint,
            method: method,
            body: nil,
            useBaseURL: true
        )

        if let timeoutInterval {
            request.timeoutInterval = timeoutInterval
        }

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for \(endpoint)")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            logger.error("Server error for \(endpoint): HTTP \(httpResponse.statusCode)")
            logger.error("Response data: \(String(data: data, encoding: .utf8) ?? "Unable to decode")")
            handleUnauthorizedResponse(httpResponse.statusCode)
            throw APIError.serverError(httpResponse.statusCode)
        }

        // Als String dekodieren statt als JSON
        guard let string = String(data: data, encoding: .utf8) else {
            logger.error("Unable to decode response as UTF-8 string for \(endpoint)")
            logger.error("Data size: \(data.count) bytes")
            throw APIError.invalidResponse
        }

        return string
    }

    func login(endpoint: String, username: String, password: String) async throws -> UserDto {
        logger.info("Attempting login for user: \(username) at endpoint: \(endpoint)")
        let loginEndpoint = endpoint + "/api/auth"
        guard URL(string: loginEndpoint) != nil else {
            logger.error("Invalid URL for login endpoint: \(loginEndpoint)")
            throw APIError.invalidURL
        }

        let loginRequest = LoginRequestDto(application: "api doc", username: username, password: password)
        let requestData = try JSONEncoder().encode(loginRequest)

        let request = try await buildRequest(
            url: loginEndpoint,
            method: .POST,
            body: requestData,
            useBaseURL: false
        )

        logger.logNetworkRequest(method: "POST", url: loginEndpoint)

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for login request")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            handleUnauthorizedResponse(httpResponse.statusCode)
            logger.logNetworkError(method: "POST", url: loginEndpoint, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        guard !httpResponse.isHTMLPage else {
            logger.warning("Server has no password login at \(loginEndpoint)")
            throw APIError.endpointNotAvailable
        }

        logger.logNetworkRequest(method: "POST", url: loginEndpoint, statusCode: httpResponse.statusCode)
        logger.info("Login successful for user: \(username)")
        return try JSONDecoder().decode(UserDto.self, from: data)
    }

    // swiftlint:disable:next discouraged_optional_collection
    func getBookmarks(state: BookmarkState? = nil, limit: Int? = nil, offset: Int? = nil, search: String? = nil, type: [BookmarkType]? = nil, tag: String? = nil, sort: String? = nil) async throws -> BookmarksPageDto {
        logger.debug("Fetching bookmarks with state: \(state?.rawValue ?? "all"), limit: \(limit ?? 0), offset: \(offset ?? 0)")
        var queryItems: [URLQueryItem] = []

        // Add query parameters based on the state
        if let state {
            switch state {
            case .unread:
                queryItems.append(URLQueryItem(name: "is_archived", value: "false"))
            case .favorite:
                queryItems.append(URLQueryItem(name: "is_marked", value: "true"))
            case .archived:
                queryItems.append(URLQueryItem(name: "is_archived", value: "true"))
            case .all:
                break
            }
        }

        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: "\(limit)"))
        }
        if let offset {
            queryItems.append(URLQueryItem(name: "offset", value: "\(offset)"))
        }

        if let search {
            queryItems.append(URLQueryItem(name: "search", value: search))
        }

        // Any type filter makes the server drop bookmarks without a type, for example
        // pages it could not fetch. So asking for every type means sending no filter.
        if let type, !type.isEmpty, Set(type) != Set(BookmarkType.allCases) {
            for t in type {
                queryItems.append(URLQueryItem(name: "type", value: t.rawValue))
            }
        }

        if let tag {
            // URL-encode label with quotes for proper API handling
            let encodedTag = "\"\(tag)\""
            queryItems.append(URLQueryItem(name: "labels", value: encodedTag))
        }

        if let sort {
            queryItems.append(URLQueryItem(name: "sort", value: sort))
        }

        let endpoint = makeEndpoint(path: "/api/bookmarks", queryItems: queryItems)

        logger.logNetworkRequest(method: "GET", url: await self.baseURL + (endpoint.hasPrefix("/api") ? endpoint : "/api\(endpoint)"))

        let (bookmarks, response) = try await makeJSONRequestWithHeaders(
            endpoint: endpoint,
            responseType: [BookmarkDto].self
        )

        logger.logNetworkRequest(method: "GET", url: await self.baseURL + (endpoint.hasPrefix("/api") ? endpoint : "/api\(endpoint)"), statusCode: response.statusCode)
        logger.info("Fetched \(bookmarks.count) bookmarks")

        // Header auslesen
        let currentPage = response.value(forHTTPHeaderField: "Current-Page").flatMap { Int($0) }
        let totalCount = response.value(forHTTPHeaderField: "Total-Count").flatMap { Int($0) }
        let totalPages = response.value(forHTTPHeaderField: "Total-Pages").flatMap { Int($0) }
        let linksHeader = response.value(forHTTPHeaderField: "Link")
        let links = linksHeader?.components(separatedBy: ",")

        return BookmarksPageDto(
            bookmarks: bookmarks,
            currentPage: currentPage,
            totalCount: totalCount,
            totalPages: totalPages,
            links: links
        )
    }

    func getBookmark(id: String) async throws -> BookmarkDetailDto {
        logger.debug("Fetching bookmark: \(id)")
        let endpoint = "/api/bookmarks/\(id)"
        logger.logNetworkRequest(method: "GET", url: await self.baseURL + endpoint)

        let result = try await makeJSONRequest(
            endpoint: endpoint,
            responseType: BookmarkDetailDto.self
        )

        logger.info("Successfully fetched bookmark: \(id)")
        return result
    }

    // MARK: - Bookmark article (GET + 502 recovery)

    /// Gateway/upstream status codes where the origin is likely fine but the proxy failed to relay
    /// the response. Covers the standard 502/503/504 plus Cloudflare origin codes 520–524
    /// (524 = proxy timed out waiting for the origin, the typical failure for very large articles).
    /// All of these are recovered via the streaming sync fallback and are worth retrying.
    static let recoverableGatewayStatusCodes: Set<Int> = [502, 503, 504, 520, 521, 522, 523, 524]

    func getBookmarkArticle(id: String) async throws -> String {
        logger.debug("Fetching article for bookmark: \(id)")
        let endpoint = "/api/bookmarks/\(id)/article"
        // Proxied instances (e.g. Cloudflare) may return transient 502/503/504 or 520–524 while the
        // origin is slow or busy — common for very large articles that take long to generate.
        let requestTimeout: TimeInterval = 300
        let maxAttempts = 4

        for attempt in 1...maxAttempts {
            logger.logNetworkRequest(method: "GET", url: await self.baseURL + endpoint)
            if attempt > 1 {
                logger.info("Retrying article fetch for bookmark \(id) (attempt \(attempt) of \(maxAttempts))")
            }

            do {
                let result = try await fetchBookmarkArticleRecoveringFromGatewayError(
                    id: id,
                    endpoint: endpoint,
                    timeout: requestTimeout
                )
                logger.info("Successfully fetched article for bookmark: \(id)")
                return result
            } catch {
                let apiStatus: Int? = {
                    guard let apiError = error as? APIError else { return nil }
                    if case .serverError(let code) = apiError { return code }
                    return nil
                }()
                let isTransientHTTP = apiStatus.map { Self.recoverableGatewayStatusCodes.contains($0) } ?? false
                let isTimeout = (error as? URLError)?.code == .timedOut
                let canRetry = attempt < maxAttempts && (isTransientHTTP || isTimeout)

                guard canRetry else {
                    throw error
                }

                if let status = apiStatus {
                    logger.warning("Transient HTTP \(status) loading article \(id); backing off before retry")
                } else {
                    logger.warning("Request timed out loading article \(id); backing off before retry")
                }

                let backoffSeconds = pow(2.0, Double(attempt - 1)) * 0.5 + Double.random(in: 0...0.25)
                try await Task.sleep(nanoseconds: UInt64(backoffSeconds * 1_000_000_000))
            }
        }

        throw APIError.invalidResponse
    }

    private func fetchBookmarkArticleRecoveringFromGatewayError(id: String, endpoint: String, timeout: TimeInterval) async throws -> String {
        switch try await fetchBookmarkArticleGETOutcome(endpoint: endpoint, timeout: timeout, additionalHeaders: [:]) {
        case let .success(html):
            logger.debug("Bookmark article fetch path: GET /article")
            return html
        case .gatewayError:
            break
        case let .httpFailure(statusCode):
            handleUnauthorizedResponse(statusCode)
            throw APIError.serverError(statusCode)
        }

        switch try await fetchBookmarkArticleGETOutcome(
            endpoint: endpoint,
            timeout: timeout,
            additionalHeaders: ["Accept-Encoding": "gzip, deflate, br"]
        ) {
        case let .success(html):
            logger.info("Bookmark article fetch path: GET /article with Accept-Encoding after gateway error")
            return html
        case .gatewayError:
            break
        case let .httpFailure(statusCode):
            handleUnauthorizedResponse(statusCode)
            throw APIError.serverError(statusCode)
        }

        logger.info("Bookmark article fetch path: POST /bookmarks/sync multipart fallback after gateway error")
        return try await fetchBookmarkArticleThroughSync(bookmarkId: id, timeout: timeout)
    }

    private func fetchBookmarkArticleGETOutcome(
        endpoint: String,
        timeout: TimeInterval,
        additionalHeaders: [String: String]
    ) async throws -> BookmarkArticleGETOutcome {
        var request = try await buildRequest(
            url: endpoint,
            method: .GET,
            body: nil,
            useBaseURL: true,
            additionalHeaders: additionalHeaders
        )
        request.timeoutInterval = timeout
        // The server sends Last-Modified without Cache-Control, so URLCache would treat the
        // article as fresh for a while and hide highlights that were just added or removed.
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for \(endpoint)")
            throw APIError.invalidResponse
        }

        if Self.recoverableGatewayStatusCodes.contains(httpResponse.statusCode) {
            return .gatewayError(statusCode: httpResponse.statusCode)
        }

        guard 200...299 ~= httpResponse.statusCode else {
            logger.error("Server error for \(endpoint): HTTP \(httpResponse.statusCode)")
            logger.error("Response data: \(String(data: data, encoding: .utf8) ?? "Unable to decode")")
            return .httpFailure(statusCode: httpResponse.statusCode)
        }

        guard let string = String(data: data, encoding: .utf8) else {
            logger.error("Unable to decode response as UTF-8 string for \(endpoint)")
            logger.error("Data size: \(data.count) bytes")
            throw APIError.invalidResponse
        }

        return .success(string)
    }

    private func fetchBookmarkArticleThroughSync(bookmarkId: String, timeout: TimeInterval) async throws -> String {
        let endpoint = "/api/bookmarks/sync"
        let bodyData = try JSONEncoder().encode(BookmarkSyncRequestBody(bookmarkId: bookmarkId))

        var request = try await buildRequest(
            url: endpoint,
            method: .POST,
            body: bodyData,
            useBaseURL: true
        )
        request.timeoutInterval = timeout

        let baseURL = await self.baseURL
        let fullURL = "\(baseURL)\(endpoint)"
        logger.logNetworkRequest(method: "POST", url: fullURL)

        let (data, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for sync article fallback")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            logger.error("Server error for \(endpoint): HTTP \(httpResponse.statusCode)")
            logger.error("Response data: \(String(data: data, encoding: .utf8) ?? "Unable to decode")")
            handleUnauthorizedResponse(httpResponse.statusCode)
            throw APIError.serverError(httpResponse.statusCode)
        }

        logger.logNetworkRequest(method: "POST", url: fullURL, statusCode: httpResponse.statusCode)

        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")
        do {
            return try MultipartMixedHTMLExtractor.extractHTML(data: data, contentTypeValue: contentType, bookmarkId: bookmarkId)
        } catch {
            logger.error("Failed to parse sync multipart HTML: \(error)")
            throw APIError.invalidResponse
        }
    }

    func createBookmark(createRequest: CreateBookmarkRequestDto) async throws -> CreateBookmarkResponseDto {
        logger.info("Creating bookmark for URL: \(createRequest.url)")
        let requestData = try JSONEncoder().encode(createRequest)
        let endpoint = "/api/bookmarks"
        logger.logNetworkRequest(method: "POST", url: await self.baseURL + endpoint)

        let result = try await makeJSONRequest(
            endpoint: endpoint,
            method: .POST,
            body: requestData,
            responseType: CreateBookmarkResponseDto.self
        )

        logger.info("Successfully created bookmark: \(result.status)")
        return result
    }

    func updateBookmark(id: String, updateRequest: UpdateBookmarkRequestDto) async throws {
        logger.info("Updating bookmark: \(id)")
        let requestData = try JSONEncoder().encode(updateRequest)
        let endpoint = "/api/bookmarks/\(id)"

        let request = try await buildRequest(
            url: endpoint,
            method: .PATCH,
            body: requestData,
            useBaseURL: true,
            additionalHeaders: ["Accept": "application/json"]
        )

        let baseURL = await self.baseURL
        let fullURL = "\(baseURL)\(endpoint)"
        logger.logNetworkRequest(method: "PATCH", url: fullURL)

        let (_, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for PATCH \(fullURL)")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            handleUnauthorizedResponse(httpResponse.statusCode)
            logger.logNetworkError(method: "PATCH", url: fullURL, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        // A login or error page from a proxy also comes back as 200, but nothing was saved.
        guard !httpResponse.isHTMLPage else {
            logger.error("Got an HTML page instead of an API response for PATCH \(fullURL)")
            throw APIError.invalidResponse
        }

        logger.logNetworkRequest(method: "PATCH", url: fullURL, statusCode: httpResponse.statusCode)
        logger.info("Successfully updated bookmark: \(id)")
    }

    func deleteBookmark(id: String) async throws {
        logger.info("Deleting bookmark: \(id)")
        let endpoint = "/api/bookmarks/\(id)"

        let request = try await buildRequest(
            url: endpoint,
            method: .DELETE,
            body: nil,
            useBaseURL: true,
            additionalHeaders: ["Accept": "application/json"]
        )

        let baseURL = await self.baseURL
        let fullURL = "\(baseURL)\(endpoint)"
        logger.logNetworkRequest(method: "DELETE", url: fullURL)

        let (_, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for DELETE \(fullURL)")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            handleUnauthorizedResponse(httpResponse.statusCode)
            logger.logNetworkError(method: "DELETE", url: fullURL, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        logger.logNetworkRequest(method: "DELETE", url: fullURL, statusCode: httpResponse.statusCode)
        logger.info("Successfully deleted bookmark: \(id)")
    }

    func searchBookmarks(search: String) async throws -> BookmarksPageDto {
        logger.debug("Searching bookmarks with query: \(search)")
        let endpoint = makeEndpoint(path: "/api/bookmarks", queryItems: [URLQueryItem(name: "search", value: search)])
        logger.logNetworkRequest(method: "GET", url: await self.baseURL + endpoint)

        let (bookmarks, response) = try await makeJSONRequestWithHeaders(
            endpoint: endpoint,
            responseType: [BookmarkDto].self
        )

        logger.logNetworkRequest(method: "GET", url: await self.baseURL + endpoint, statusCode: response.statusCode)
        logger.info("Found \(bookmarks.count) bookmarks matching search: \(search)")

        let currentPage = response.value(forHTTPHeaderField: "Current-Page").flatMap { Int($0) }
        let totalCount = response.value(forHTTPHeaderField: "Total-Count").flatMap { Int($0) }
        let totalPages = response.value(forHTTPHeaderField: "Total-Pages").flatMap { Int($0) }
        let linksHeader = response.value(forHTTPHeaderField: "Link")
        let links = linksHeader?.components(separatedBy: ",")

        return BookmarksPageDto(
            bookmarks: bookmarks,
            currentPage: currentPage,
            totalCount: totalCount,
            totalPages: totalPages,
            links: links
        )
    }

    func getBookmarkShareLink(id: String) async throws -> BookmarkShareLinkDto {
        logger.debug("Fetching share link for bookmark: \(id)")
        let endpoint = "/api/bookmarks/\(id)/share/link"
        logger.logNetworkRequest(method: "GET", url: await self.baseURL + endpoint)

        let result = try await makeJSONRequest(
            endpoint: endpoint,
            responseType: BookmarkShareLinkDto.self
        )

        logger.info("Successfully created share link for bookmark: \(id)")
        return result
    }

    func shareBookmarkByEmail(id: String, request: ShareBookmarkEmailRequestDto) async throws {
        logger.debug("Sharing bookmark by email: \(id)")
        let endpoint = "/api/bookmarks/\(id)/share/email"
        let requestData = try JSONEncoder().encode(request)
        logger.logNetworkRequest(method: "POST", url: await self.baseURL + endpoint)

        _ = try await makeJSONRequest(
            endpoint: endpoint,
            method: .POST,
            body: requestData,
            responseType: ServerMessageDto.self
        )

        logger.info("Successfully sent bookmark by email: \(id)")
    }

    func getBookmarkLabels() async throws -> [BookmarkLabelDto] {
        logger.debug("Fetching bookmark labels")
        let endpoint = "/api/bookmarks/labels"
        logger.logNetworkRequest(method: "GET", url: await self.baseURL + endpoint)

        let result = try await makeJSONRequest(
            endpoint: endpoint,
            responseType: [BookmarkLabelDto].self
        )

        logger.info("Successfully fetched \(result.count) bookmark labels")
        return result
    }

    func getBookmarkAnnotations(bookmarkId: String) async throws -> [AnnotationDto] {
        logger.debug("Fetching annotations for bookmark: \(bookmarkId)")
        let endpoint = "/api/bookmarks/\(bookmarkId)/annotations"
        logger.logNetworkRequest(method: "GET", url: await self.baseURL + endpoint)

        let result = try await makeJSONRequest(
            endpoint: endpoint,
            // The server sends no max-age, so iOS would guess one and hide edits from the web.
            cachePolicy: .reloadIgnoringLocalCacheData,
            responseType: [AnnotationDto].self
        )

        logger.info("Successfully fetched \(result.count) annotations for bookmark: \(bookmarkId)")
        return result
    }

    func createAnnotation(bookmarkId: String, color: String, startOffset: Int, endOffset: Int, startSelector: String, endSelector: String) async throws -> AnnotationDto {
        logger.debug("Creating annotation for bookmark: \(bookmarkId)")
        let endpoint = "/api/bookmarks/\(bookmarkId)/annotations"
        logger.logNetworkRequest(method: "POST", url: await self.baseURL + endpoint)

        let bodyDict: [String: Any] = [
            "color": color,
            "start_offset": startOffset,
            "end_offset": endOffset,
            "start_selector": startSelector,
            "end_selector": endSelector
        ]

        let bodyData = try JSONSerialization.data(withJSONObject: bodyDict, options: [])

        let result = try await makeJSONRequest(
            endpoint: endpoint,
            method: .POST,
            body: bodyData,
            responseType: AnnotationDto.self
        )

        logger.info("Successfully created annotation for bookmark: \(bookmarkId)")
        return result
    }

    func updateAnnotation(bookmarkId: String, annotationId: String, updateRequest: UpdateAnnotationRequestDto) async throws -> [AnnotationDto] {
        let endpoint = "/api/bookmarks/\(bookmarkId)/annotations/\(annotationId)"
        logger.logNetworkRequest(method: "PATCH", url: await self.baseURL + endpoint)

        let response = try await makeJSONRequest(
            endpoint: endpoint,
            method: .PATCH,
            body: JSONEncoder().encode(updateRequest),
            responseType: UpdateAnnotationResponseDto.self
        )

        logger.info("Successfully updated annotation: \(annotationId)")
        return response.annotations
    }

    func deleteAnnotation(bookmarkId: String, annotationId: String) async throws {
        logger.info("Deleting annotation: \(annotationId) from bookmark: \(bookmarkId)")
        let endpoint = "/api/bookmarks/\(bookmarkId)/annotations/\(annotationId)"

        let request = try await buildRequest(
            url: endpoint,
            method: .DELETE,
            body: nil,
            useBaseURL: true,
            additionalHeaders: ["Accept": "application/json"]
        )

        let baseURL = await self.baseURL
        let fullURL = "\(baseURL)\(endpoint)"
        logger.logNetworkRequest(method: "DELETE", url: fullURL)

        let (_, response) = try await session.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for DELETE \(fullURL)")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            handleUnauthorizedResponse(httpResponse.statusCode)
            logger.logNetworkError(method: "DELETE", url: fullURL, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        logger.logNetworkRequest(method: "DELETE", url: fullURL, statusCode: httpResponse.statusCode)
        logger.info("Successfully deleted annotation: \(annotationId)")
    }

    // MARK: - OAuth Methods

    func registerOAuthClient(endpoint: String, request: OAuthClientCreateDto) async throws -> OAuthClientResponseDto {
        logger.info("Registering OAuth client for endpoint: \(endpoint)")
        guard let url = URL(string: "\(endpoint)/api/oauth/client") else {
            logger.error("Invalid URL for OAuth client registration: \(endpoint)")
            throw APIError.invalidURL
        }

        let requestData = try JSONEncoder().encode(request)
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.httpBody = requestData

        // Apply custom headers (e.g., for proxy authentication)
        HTTPHeadersHelper.shared.applyCustomHeaders(to: &urlRequest)

        logger.logNetworkRequest(method: "POST", url: url.absoluteString)

        let (data, response) = try await session.data(for: urlRequest)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for OAuth client registration")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            logger.logNetworkError(method: "POST", url: url.absoluteString, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        logger.logNetworkRequest(method: "POST", url: url.absoluteString, statusCode: httpResponse.statusCode)
        let clientResponse = try JSONDecoder().decode(OAuthClientResponseDto.self, from: data)
        logger.info("Successfully registered OAuth client: \(clientResponse.clientId)")
        return clientResponse
    }

    func exchangeOAuthToken(endpoint: String, request: OAuthTokenRequestDto) async throws -> OAuthTokenResponseDto {
        let isRefresh = request.grantType == "refresh_token"
        logger.info(isRefresh ? "Refreshing OAuth access token" : "Exchanging OAuth authorization code for access token")

        guard let url = URL(string: "\(endpoint)/api/oauth/token") else {
            logger.error("Invalid URL for OAuth token exchange: \(endpoint)")
            throw APIError.invalidURL
        }

        // Build form data based on grant type
        var formData: [String: String] = [
            "grant_type": request.grantType,
            "client_id": request.clientId
        ]

        // Add fields based on grant type
        if isRefresh {
            if let refreshToken = request.refreshToken {
                formData["refresh_token"] = refreshToken
            }
        } else {
            if let code = request.code {
                formData["code"] = code
            }
            if let codeVerifier = request.codeVerifier {
                formData["code_verifier"] = codeVerifier
            }
            if let redirectUri = request.redirectUri {
                formData["redirect_uri"] = redirectUri
            }
        }

        let formBody = formData.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")" }
            .joined(separator: "&")

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.httpBody = formBody.data(using: .utf8)

        // Apply custom headers (e.g., for proxy authentication)
        HTTPHeadersHelper.shared.applyCustomHeaders(to: &urlRequest)

        logger.logNetworkRequest(method: "POST", url: url.absoluteString)

        let (data, response) = try await session.data(for: urlRequest)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for OAuth token \(isRefresh ? "refresh" : "exchange")")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            logger.logNetworkError(method: "POST", url: url.absoluteString, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        logger.logNetworkRequest(method: "POST", url: url.absoluteString, statusCode: httpResponse.statusCode)
        let tokenResponse = try JSONDecoder().decode(OAuthTokenResponseDto.self, from: data)
        logger.info("Successfully \(isRefresh ? "refreshed" : "exchanged") OAuth token")
        return tokenResponse
    }

    /// The token being revoked also authenticates the request.
    func revokeOAuthToken() async throws {
        guard let endpoint = await tokenProvider.getEndpoint(), let token = await tokenProvider.getToken() else {
            logger.error("Cannot revoke OAuth token: missing endpoint or token")
            throw APIError.invalidResponse
        }

        guard let url = URL(string: "\(endpoint)/api/oauth/revoke") else {
            logger.error("Invalid URL for OAuth token revoke: \(endpoint)")
            throw APIError.invalidURL
        }

        let requestData = try JSONEncoder().encode(OAuthRevokeRequestDto(token: token))
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = Self.revokeTimeoutInterval
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.httpBody = requestData

        HTTPHeadersHelper.shared.applyCustomHeaders(to: &urlRequest)

        logger.logNetworkRequest(method: "POST", url: url.absoluteString)

        let (_, response) = try await session.data(for: urlRequest)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("Invalid HTTP response for OAuth token revoke")
            throw APIError.invalidResponse
        }

        guard 200...299 ~= httpResponse.statusCode else {
            logger.logNetworkError(method: "POST", url: url.absoluteString, error: APIError.serverError(httpResponse.statusCode))
            throw APIError.serverError(httpResponse.statusCode)
        }

        logger.logNetworkRequest(method: "POST", url: url.absoluteString, statusCode: httpResponse.statusCode)
        logger.info("Revoked OAuth token on logout")
    }
}

enum HTTPMethod: String {
    case GET
    case POST
    case PUT
    case PATCH
    case DELETE
}

enum APIError: Error, Equatable {
    case invalidURL
    case invalidResponse
    case serverError(Int)
    case serverErrorWithMessage(statusCode: Int, message: String)
    /// The server does not know this API path, so it is too old or too new for it.
    case endpointNotAvailable
}

extension APIError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid URL"
        case .invalidResponse:
            return "Invalid server response"
        case .serverError(let statusCode):
            return "Server error: HTTP \(statusCode)"
        case .serverErrorWithMessage(_, let message):
            return message
        case .endpointNotAvailable:
            return "This server does not support this request"
        }
    }
}

extension HTTPURLResponse {
    /// Readeck redirects unknown API paths to its HTML login page, and URLSession
    /// follows that redirect. An HTML answer on an API path means the endpoint is missing.
    var isHTMLPage: Bool {
        value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/html") ?? false
    }
}
