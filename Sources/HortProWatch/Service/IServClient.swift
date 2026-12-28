import Foundation

enum IServError: LocalizedError {
    case noCredentials
    case invalidHost
    case badCredentials
    case twoFactorRequired
    case loginIncomplete
    case notAuthenticated
    case http(Int)
    case unexpectedResponse

    var errorDescription: String? {
        switch self {
        case .noCredentials: return "Server, Account oder Passwort fehlt."
        case .invalidHost: return "Ungültige Server-Adresse."
        case .badCredentials: return "Anmeldung abgelehnt — bitte Account und Passwort prüfen."
        case .twoFactorRequired: return "Dieses Konto verlangt einen Zwei-Faktor-Code. Das unterstützt die App nicht."
        case .loginIncomplete: return "Anmeldung kam nicht zum Abschluss."
        case .notAuthenticated: return "Nicht angemeldet."
        case .http(let code): return "Server antwortete mit HTTP \(code)."
        case .unexpectedResponse: return "Unerwartete Antwort — hat sich die Schnittstelle geändert?"
        }
    }

    /// Wiederholen wäre zwecklos und könnte das Konto sperren.
    var needsUserAction: Bool {
        switch self {
        case .noCredentials, .invalidHost, .badCredentials, .twoFactorRequired: return true
        default: return false
        }
    }
}

struct IServNotification: Decodable, Identifiable {
    let id: Int
    let type: String?
    let groupTitle: String?
    let title: String?
    let message: String?
    let published: Bool?
    let url: String?

    /// Technischer Schlüssel der Art, z. B. "parentletter".
    var kindKey: String { type.flatMap { $0.isEmpty ? nil : $0 } ?? "other" }

    /// Sprungadresse zum Inhalt, etwa direkt zum Elternbrief. Nur auf dem
    /// eigenen Schulserver — fremde Adressen werden verworfen.
    func link(on server: URL) -> URL? {
        guard let url, let target = URL(string: url, relativeTo: server)?.absoluteURL,
              target.scheme == server.scheme, target.host == server.host,
              target.port == server.port else { return nil }
        return target
    }

    /// "Elternbriefe: Neue Elternbriefe" -> "Elternbriefe"
    var module: String {
        let name = (groupTitle ?? "").split(separator: ":").first
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        return name.isEmpty ? "Benachrichtigung" : name
    }

    var text: String {
        for candidate in [message, title] {
            if let candidate, !candidate.isEmpty { return candidate }
        }
        return "Ohne Text"
    }
}

/// Liest die Benachrichtigungen eines IServ-Schulservers.
///
/// Die Schnittstelle ist inoffiziell (siehe API-RECON.md). Es wird nur gelesen:
/// nichts wird als gelesen markiert, die Glocke in IServ bleibt, wie sie ist.
actor IServClient {
    private let session: URLSession
    private let cookieFile: URL
    private var baseURL: URL?

    private struct Page {
        let url: URL
        let html: String
        var isLogin: Bool { html.contains("name=\"_password\"") }
        var isTwoFactor: Bool {
            url.path.contains("/twofactor") || html.contains("two_factor_login_form")
        }
    }

    init(cookieFile: URL = AppPaths.iservCookies) {
        // Ephemeral: eigener Cookie-Speicher, getrennt vom HortPRO-Portal.
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .always
        config.timeoutIntervalForRequest = 30
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["User-Agent": "HortProWatch (macOS)"]
        session = URLSession(configuration: config)
        self.cookieFile = cookieFile
        Self.restoreCookies(from: cookieFile, into: config.httpCookieStorage)
    }

    /// Aus "https://schule.de/iserv/…" wird "schule.de".
    static func normalizeHost(_ input: String) -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for scheme in ["https://", "http://"] where text.hasPrefix(scheme) {
            text.removeFirst(scheme.count)
        }
        return text.split(separator: "/").first.map(String.init) ?? ""
    }

    // MARK: - Öffentliche Aufrufe

    /// `password` wird nur aufgerufen, wenn die Sitzung wirklich abgelaufen ist.
    func notifications(server: URL, username: String,
                       password: @Sendable () async -> String) async throws -> [IServNotification] {
        baseURL = server
        do {
            return try await fetchNotifications()
        } catch IServError.notAuthenticated {
            try await login(username: username, password: password)
            return try await fetchNotifications()
        }
    }

    func signOut() {
        let storage = session.configuration.httpCookieStorage
        for cookie in storage?.cookies ?? [] { storage?.deleteCookie(cookie) }
        try? FileManager.default.removeItem(at: cookieFile)
    }

    // MARK: - Abruf

    private struct Response: Decodable {
        struct Payload: Decodable { let notifications: [IServNotification] }
        let status: String
        let data: Payload
    }

    private func fetchNotifications() async throws -> [IServNotification] {
        guard let baseURL else { throw IServError.invalidHost }
        var request = URLRequest(url: baseURL.appendingPathComponent("iserv/user/api/notifications"))
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw IServError.unexpectedResponse }
        if http.statusCode == 401 || http.statusCode == 403
            || http.url?.path.contains("/iserv/auth/") == true {
            throw IServError.notAuthenticated
        }
        guard (200..<300).contains(http.statusCode) else { throw IServError.http(http.statusCode) }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data),
              decoded.status == "success" else { throw IServError.unexpectedResponse }
        persistCookies()
        return decoded.data.notifications.filter { $0.published != false }
    }

    // MARK: - Anmeldung

    private func login(username: String,
                       password: @Sendable () async -> String) async throws {
        guard let baseURL else { throw IServError.invalidHost }

        // Die Startseite leitet zum Formular — oder, wenn "Angemeldet bleiben"
        // noch greift, direkt in eine neue Sitzung. Dann reicht das schon.
        let start = try await load(URLRequest(url: baseURL.appendingPathComponent("iserv/")))
        if start.isTwoFactor { throw IServError.twoFactorRequired }
        guard start.isLogin else { return }

        let secret = await password()
        guard !username.isEmpty, !secret.isEmpty else { throw IServError.noCredentials }

        var request = URLRequest(url: start.url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode([("_username", username),
                                                 ("_password", secret),
                                                 ("_remember_me", "on")]).utf8)
        let result = try await load(request)
        if result.isTwoFactor { throw IServError.twoFactorRequired }
        if result.isLogin { throw IServError.badCredentials }
        guard result.url.path.hasPrefix("/iserv") else { throw IServError.loginIncomplete }
    }

    /// Lädt eine Seite und folgt auch den Meta-Refresh-Weiterleitungen, die
    /// IServ zwischen Anmeldung und Startseite einschiebt.
    private func load(_ initial: URLRequest) async throws -> Page {
        var request = initial
        for _ in 0..<6 {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, let url = http.url else {
                throw IServError.unexpectedResponse
            }
            guard url.host == baseURL?.host else { throw IServError.loginIncomplete }
            let page = Page(url: url, html: String(decoding: data, as: UTF8.self))
            if page.isLogin || page.isTwoFactor { return page }
            guard http.statusCode < 400 else { throw IServError.http(http.statusCode) }

            guard let next = Self.metaRefresh(in: page.html, relativeTo: url) else { return page }
            // Nie auf einen fremden Server weiterleiten lassen.
            guard next.host == baseURL?.host, next.scheme == baseURL?.scheme else {
                throw IServError.loginIncomplete
            }
            request = URLRequest(url: next)
        }
        throw IServError.loginIncomplete
    }

    static func metaRefresh(in html: String, relativeTo base: URL) -> URL? {
        let options: NSString.CompareOptions = [.regularExpression, .caseInsensitive]
        guard let tag = html.range(of: #"<meta[^>]*http-equiv=["']?refresh["']?[^>]*>"#,
                                   options: options),
              let start = html.range(of: #"url\s*=\s*['"]?"#, options: options, range: tag)
        else { return nil }
        let target = html[start.upperBound..<tag.upperBound]
            .prefix { !"\"'>".contains($0) }
            .replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespaces)
        return URL(string: target, relativeTo: base)?.absoluteURL
    }

    /// Von Hand, weil URLComponents ein "+" stehen lässt — das käme beim
    /// Server als Leerzeichen an und machte manche Passwörter ungültig.
    static func formEncode(_ fields: [(String, String)]) -> String {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._")
        return fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
    }

    // MARK: - Cookies

    private struct StoredCookie: Codable {
        var name, value, domain, path: String
        var expires: Date?
        var secure: Bool
    }

    private static func restoreCookies(from file: URL, into storage: HTTPCookieStorage?) {
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode([StoredCookie].self, from: data)
        else { return }
        for item in stored {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: item.name, .value: item.value, .domain: item.domain, .path: item.path,
            ]
            if let expires = item.expires { properties[.expires] = expires }
            if item.secure { properties[.secure] = "TRUE" }
            if let cookie = HTTPCookie(properties: properties) { storage?.setCookie(cookie) }
        }
    }

    private func persistCookies() {
        let stored = (session.configuration.httpCookieStorage?.cookies ?? []).map {
            StoredCookie(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path,
                         expires: $0.expiresDate, secure: $0.isSecure)
        }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: cookieFile, options: .atomic)
        // Der Cookie ist so gut wie ein Passwort: nur für diesen Benutzer lesbar.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: cookieFile.path)
    }
}
