import Foundation

enum PortalError: LocalizedError {
    case notAuthenticated
    case http(Int)
    case api(String)
    case noCredentials

    var errorDescription: String? {
        switch self {
        case .notAuthenticated: return "Nicht angemeldet — bitte Zugangsdaten prüfen."
        case .http(let code): return "Server antwortete mit HTTP \(code)."
        case .api(let text): return "Portal meldet: \(text)"
        case .noCredentials: return "E-Mail oder Passwort fehlt."
        }
    }
}

/// Zugriff auf das HortPRO Eltern-Portal.
///
/// Die API ist inoffiziell (siehe API-RECON.md). Sitzungen laufen über einen
/// HttpOnly-Cookie; mit `keepSession` hält das Portal sie bis zu acht Wochen
/// und verlängert bei jeder Nutzung.
actor PortalClient {
    static let baseURL = URL(string: "https://elternportal.hortpro.de")!

    private let session: URLSession
    private let decoder: JSONDecoder

    init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = HTTPCookieStorage.shared
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 30
        session = URLSession(configuration: config)

        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = PortalClient.parseDate(text) { return date }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath,
                      debugDescription: "Unlesbares Datum: \(text)"))
        }

        restoreCookies()
    }

    /// Das Portal mischt Offsets ("+02:00") und Zulu mit Millisekunden.
    nonisolated static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    // MARK: - Cookies

    nonisolated private func restoreCookies() {
        guard let data = try? Data(contentsOf: AppPaths.cookies),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: String]]
        else { return }
        for entry in raw {
            var properties: [HTTPCookiePropertyKey: Any] = [:]
            for (key, value) in entry { properties[HTTPCookiePropertyKey(key)] = value }
            if let cookie = HTTPCookie(properties: properties) {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
    }

    nonisolated private func persistCookies() {
        let cookies = HTTPCookieStorage.shared.cookies(for: Self.baseURL) ?? []
        let raw: [[String: String]] = cookies.compactMap { cookie in
            guard let props = cookie.properties else { return nil }
            var out: [String: String] = [:]
            for (key, value) in props {
                if let date = value as? Date {
                    out[key.rawValue] = ISO8601DateFormatter().string(from: date)
                } else {
                    out[key.rawValue] = String(describing: value)
                }
            }
            return out
        }
        guard let data = try? JSONSerialization.data(withJSONObject: raw) else { return }
        try? data.write(to: AppPaths.cookies, options: [.atomic, .completeFileProtection])
    }

    func signOut() {
        for cookie in HTTPCookieStorage.shared.cookies(for: Self.baseURL) ?? [] {
            HTTPCookieStorage.shared.deleteCookie(cookie)
        }
        try? FileManager.default.removeItem(at: AppPaths.cookies)
    }

    // MARK: - Transport

    private func perform<T: Decodable>(_ path: String,
                                       body: [String: Any]? = nil,
                                       as type: T.Type) async throws -> T {
        guard let url = URL(string: path, relativeTo: Self.baseURL) else {
            throw PortalError.api("Ungültiger Pfad \(path)")
        }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("HortProWatch/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue(Self.baseURL.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue(Self.baseURL.absoluteString + "/", forHTTPHeaderField: "Referer")

        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PortalError.http(-1) }
        if http.statusCode == 401 || http.statusCode == 403 { throw PortalError.notAuthenticated }
        guard (200..<300).contains(http.statusCode) else { throw PortalError.http(http.statusCode) }

        let envelope = try decoder.decode(Envelope<T>.self, from: data)
        guard envelope.success, let payload = envelope.data else {
            throw PortalError.api("unerwartete Antwort auf \(path)")
        }
        return payload
    }

    /// Sammel-Endpunkte mit Sortierung, Filter und Paging.
    private func fetchPage<T: Decodable>(_ path: String,
                                         sort: [[String: String]]? = nil,
                                         filter: [[String: Any]]? = nil,
                                         extra: [String: String] = [:],
                                         limit: Int = 25) async throws -> [T] {
        var items = [URLQueryItem(name: "start", value: "0"),
                     URLQueryItem(name: "limit", value: String(limit))]
        if let sort, let data = try? JSONSerialization.data(withJSONObject: sort) {
            items.append(.init(name: "sort", value: String(decoding: data, as: UTF8.self)))
        }
        if let filter, let data = try? JSONSerialization.data(withJSONObject: filter) {
            items.append(.init(name: "filter", value: String(decoding: data, as: UTF8.self)))
        }
        for (key, value) in extra { items.append(.init(name: key, value: value)) }

        var components = URLComponents()
        components.queryItems = items
        let query = components.percentEncodedQuery ?? ""
        let page: Page<T> = try await perform(path + "?" + query, as: Page<T>.self)
        return page.rows
    }

    // MARK: - Endpunkte

    func isSessionAlive() async -> Bool {
        do {
            _ = try await perform("/api/user/session", as: PortalUser.self)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func login(email: String, password: String) async throws -> PortalUser {
        guard !email.isEmpty, !password.isEmpty else { throw PortalError.noCredentials }
        let user: PortalUser = try await perform(
            "/api/user/login",
            body: ["email": email, "password": password, "keepSession": true],
            as: PortalUser.self)
        persistCookies()
        return user
    }

    /// Meldet bei Bedarf neu an — die Sitzung überlebt sonst Wochen.
    func ensureSession(email: String, password: String) async throws {
        if await isSessionAlive() { return }
        try await login(email: email, password: password)
    }

    func kids() async throws -> [Kid] {
        try await fetchPage("/api/kids", limit: 50)
    }

    func presences(kidId: String, limit: Int = 10) async throws -> [Presence] {
        try await fetchPage("/api/kids/\(kidId)/presences",
                            sort: [["property": "date_start", "direction": "DESC"]],
                            limit: limit)
    }

    func messages(kidId: String, limit: Int = 20) async throws -> [PortalMessage] {
        try await fetchPage("/api/kids/\(kidId)/messages",
                            sort: [["property": "latest_message_date", "direction": "DESC"]],
                            filter: [["property": "is_archived", "value": false,
                                      "operator": "eq", "type": "boolean"]],
                            extra: ["mergeIncoming": "true", "query": ""],
                            limit: limit)
    }

    func news(kidId: String, limit: Int = 15) async throws -> [NewsItem] {
        try await fetchPage("/api/kids/\(kidId)/news",
                            sort: [["property": "show_from", "direction": "DESC"]],
                            limit: limit)
    }

    func votings(kidId: String) async throws -> [Voting] {
        try await fetchPage("/api/kids/\(kidId)/votings", limit: 50)
    }

    func messageCount(kidId: String) async throws -> MessageCount {
        try await perform("/api/kids/\(kidId)/messages/count", as: MessageCount.self)
    }
}
