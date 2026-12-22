import Foundation
import Security

/// Where the friends server lives. The publishable ("anon") key is meant to ship inside apps:
/// every table is locked down by row-level security on the server, so the key alone reads nothing.
enum ServerConfig {
    static var url: URL? { SupabaseSecrets.url.flatMap(URL.init(string:)) }
    static var anonKey: String? { SupabaseSecrets.anonKey }
    static var isConfigured: Bool { url != nil && anonKey != nil }
}

struct ServerError: LocalizedError, Equatable {
    let status: Int
    let message: String
    var errorDescription: String? { message }

    static let offline = ServerError(status: -1, message: "You're offline. Check your connection and try again.")
    static let notConfigured = ServerError(status: -2, message: "Friends aren't switched on in this build yet.")
    static let signedOut = ServerError(status: 401, message: "Please sign in again.")
}

/// A signed-in session. Kept in the Keychain (never UserDefaults), readable only on this device
/// while it is unlocked.
struct AuthSession: Codable, Equatable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: UUID
    var email: String?
}

enum Keychain {
    private static let service = "com.kasra.postcard.session"

    static func save(_ session: AuthSession?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: "session"]
        SecItemDelete(base as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    static func load() -> AuthSession? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "session",
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(AuthSession.self, from: data)
    }
}

/// A small hand-written client for the parts of Supabase Postcard uses (auth, REST, storage).
/// No third-party code: every request is plain HTTPS with the publishable key plus the user's
/// short-lived token, so the server's row-level security decides what each person can touch.
actor SupabaseClient {
    private let base: URL
    private let anonKey: String
    private(set) var session: AuthSession?
    private let urlSession: URLSession
    private var refreshing: Task<AuthSession, Error>?

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let date = iso.date(from: s) ?? isoPlain.date(from: s) { return date }
            // Postgres "date" columns and timestamps without a zone.
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC")
            for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSZZZZZ", "yyyy-MM-dd'T'HH:mm:ssZZZZZ", "yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd"] {
                f.dateFormat = format
                if let date = f.date(from: s) { return date }
            }
            throw DecodingError.dataCorruptedError(in: try dec.singleValueContainer(), debugDescription: "Bad date \(s)")
        }
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(iso.string(from: date))
        }
        return e
    }()

    init(url: URL, anonKey: String) {
        base = url
        self.anonKey = anonKey
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.waitsForConnectivity = false
        urlSession = URLSession(configuration: config)
        session = Keychain.load()
    }

    var userID: UUID? { session?.userID }

    // MARK: Auth

    func signInWithApple(idToken: String, nonce: String) async throws -> AuthSession {
        try await token(grant: "id_token", body: ["provider": "apple", "id_token": idToken, "nonce": nonce])
    }

    /// Emails a one-tap sign-in link that opens the app (postcard://auth).
    func sendEmailCode(to email: String) async throws {
        _ = try await raw("POST", "auth/v1/otp?redirect_to=postcard%3A%2F%2Fauth", json: ["email": AnyEncodable(email), "create_user": AnyEncodable(true)], authed: false)
    }

    /// Finishes signing in from the emailed link: postcard://auth#access_token=...&refresh_token=...
    func signIn(fromLink url: URL) async throws -> AuthSession {
        let fragment = url.fragment ?? url.query ?? ""
        var items: [String: String] = [:]
        for pair in fragment.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { items[kv[0]] = kv[1].removingPercentEncoding ?? kv[1] }
        }
        if let err = items["error_description"] { throw ServerError(status: 400, message: err.replacingOccurrences(of: "+", with: " ")) }
        guard let access = items["access_token"], let refresh = items["refresh_token"] else {
            throw ServerError(status: 400, message: "That sign-in link didn't work. Send a new one.")
        }
        // Ask the server who this token belongs to (never trust the link alone).
        var req = URLRequest(url: URL(string: "auth/v1/user", relativeTo: base)!)
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await urlSession.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ServerError(status: 401, message: "That sign-in link has expired. Send a new one.") }
        struct U: Decodable { let id: UUID; let email: String? }
        let u = try JSONDecoder().decode(U.self, from: data)
        let expires = Double(items["expires_at"] ?? "").map { Date(timeIntervalSince1970: $0) } ?? Date().addingTimeInterval(Double(items["expires_in"] ?? "") ?? 3600)
        let s = AuthSession(accessToken: access, refreshToken: refresh, expiresAt: expires, userID: u.id, email: u.email)
        session = s
        Keychain.save(s)
        return s
    }

    func verifyEmailCode(email: String, code: String) async throws -> AuthSession {
        let data = try await raw("POST", "auth/v1/verify", json: ["type": "email", "email": email, "token": code], authed: false)
        return try store(data)
    }

    /// Only for automated tests against test accounts (never shown in the app's interface).
    func signInWithPassword(email: String, password: String) async throws -> AuthSession {
        try await token(grant: "password", body: ["email": email, "password": password])
    }

    func signOut() async {
        if session != nil { _ = try? await raw("POST", "auth/v1/logout", json: [:] as [String: String], authed: true) }
        session = nil
        Keychain.save(nil)
    }

    /// Forget the session on this phone (after the account was deleted on the server).
    func forget() {
        session = nil
        Keychain.save(nil)
    }

    private func token(grant: String, body: [String: String]) async throws -> AuthSession {
        let data = try await raw("POST", "auth/v1/token?grant_type=\(grant)", json: body, authed: false)
        return try store(data)
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String
        let expires_in: Double?
        let expires_at: Double?
        let user: User
        struct User: Decodable { let id: UUID; let email: String? }
    }

    private func store(_ data: Data) throws -> AuthSession {
        let r = try JSONDecoder().decode(TokenResponse.self, from: data)
        let expiry = r.expires_at.map { Date(timeIntervalSince1970: $0) } ?? Date().addingTimeInterval(r.expires_in ?? 3600)
        let s = AuthSession(accessToken: r.access_token, refreshToken: r.refresh_token, expiresAt: expiry,
                            userID: r.user.id, email: r.user.email)
        session = s
        Keychain.save(s)
        return s
    }

    /// A token that is valid for at least another minute, refreshed once if needed (callers that
    /// race share the same refresh).
    private func validToken() async throws -> String {
        guard let s = session else { throw ServerError.signedOut }
        if s.expiresAt.timeIntervalSinceNow > 60 { return s.accessToken }
        if let refreshing { return try await refreshing.value.accessToken }
        let task = Task { () throws -> AuthSession in
            let data = try await self.raw("POST", "auth/v1/token?grant_type=refresh_token",
                                          json: ["refresh_token": s.refreshToken], authed: false)
            return try self.store(data)
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            return try await task.value.accessToken
        } catch let e as ServerError where (400...499).contains(e.status) {
            // The refresh token was revoked or used up: sign out cleanly.
            forget()
            throw ServerError.signedOut
        }
    }

    // MARK: REST

    func select<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        let data = try await raw("GET", "rest/v1/\(path)", authed: true)
        return try Self.decoder.decode(T.self, from: data)
    }

    @discardableResult
    func insert<T: Decodable, B: Encodable>(_ table: String, _ body: B, as: T.Type = T.self) async throws -> T {
        let data = try await raw("POST", "rest/v1/\(table)", body: try Self.encoder.encode(body), authed: true,
                                 headers: ["Prefer": "return=representation"])
        return try Self.decoder.decode(T.self, from: data)
    }

    func update<B: Encodable>(_ path: String, _ body: B) async throws {
        _ = try await raw("PATCH", "rest/v1/\(path)", body: try Self.encoder.encode(body), authed: true,
                          headers: ["Prefer": "return=minimal"])
    }

    func delete(_ path: String) async throws {
        _ = try await raw("DELETE", "rest/v1/\(path)", authed: true, headers: ["Prefer": "return=minimal"])
    }

    func rpc<T: Decodable, B: Encodable>(_ name: String, _ body: B, as: T.Type = T.self) async throws -> T {
        let data = try await raw("POST", "rest/v1/rpc/\(name)", body: try Self.encoder.encode(body), authed: true)
        return try Self.decoder.decode(T.self, from: data)
    }

    func rpcVoid<B: Encodable>(_ name: String, _ body: B) async throws {
        _ = try await raw("POST", "rest/v1/rpc/\(name)", body: try Self.encoder.encode(body), authed: true)
    }

    // MARK: Storage

    func upload(bucket: String, path: String, data: Data, contentType: String = "image/jpeg") async throws {
        _ = try await raw("POST", "storage/v1/object/\(bucket)/\(path)", body: data, authed: true,
                          headers: ["Content-Type": contentType, "x-upsert": "false", "cache-control": "31536000"])
    }

    func removeObjects(bucket: String, paths: [String]) async throws {
        guard !paths.isEmpty else { return }
        _ = try await raw("DELETE", "storage/v1/object/\(bucket)", body: try JSONEncoder().encode(["prefixes": paths]), authed: true)
    }

    private struct Signed: Decodable { let path: String?; let signedURL: String?; let error: String? }

    /// Short-lived links (an hour) for photos this person is allowed to see.
    func signedURLs(bucket: String, paths: [String], expiresIn: Int = 3600) async throws -> [String: URL] {
        guard !paths.isEmpty else { return [:] }
        struct Body: Encodable { let expiresIn: Int; let paths: [String] }
        let data = try await raw("POST", "storage/v1/object/sign/\(bucket)",
                                 body: try JSONEncoder().encode(Body(expiresIn: expiresIn, paths: paths)), authed: true)
        let items = try JSONDecoder().decode([Signed].self, from: data)
        var out: [String: URL] = [:]
        for item in items {
            guard let path = item.path, let signed = item.signedURL else { continue }
            if let url = URL(string: "storage/v1" + (signed.hasPrefix("/") ? signed : "/" + signed), relativeTo: base)?.absoluteURL {
                out[path] = url
            }
        }
        return out
    }

    // MARK: Plumbing

    private func raw<B: Encodable>(_ method: String, _ path: String, json: B, authed: Bool) async throws -> Data {
        try await raw(method, path, body: try JSONEncoder().encode(json), authed: authed)
    }

    private func raw(_ method: String, _ path: String, body: Data? = nil, authed: Bool,
                     headers: [String: String] = [:]) async throws -> Data {
        guard let url = URL(string: path, relativeTo: base) else { throw ServerError(status: 0, message: "Bad address") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(anonKey, forHTTPHeaderField: "apikey")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if authed {
            req.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
        } else {
            req.setValue("Bearer \(anonKey)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = body
        let data: Data, response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: req)
        } catch let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost].contains(e.code) {
            throw ServerError.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if authed && status == 401 { forget(); throw ServerError.signedOut }
            throw ServerError(status: status, message: Self.message(from: data, status: status))
        }
        return data.isEmpty ? Data("null".utf8) : data
    }

    /// The server's own words for an error, made readable.
    static func message(from data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for key in ["msg", "message", "error_description", "error"] {
                if let m = obj[key] as? String, !m.isEmpty { return friendly(m) }
            }
        }
        if status == 429 { return "That's a lot at once. Wait a minute and try again." }
        return "Something went wrong (\(status)). Try again."
    }

    private static func friendly(_ m: String) -> String {
        let lower = m.lowercased()
        if lower.contains("token has expired") || lower.contains("invalid") && lower.contains("otp") { return "That code didn't work. Check it, or send a new one." }
        if lower.contains("rate limit") { return "Too many tries. Wait a minute and try again." }
        if lower.contains("duplicate key") && lower.contains("username") { return "That username is taken." }
        return m
    }
}

/// Lets a JSON body mix strings and booleans.
struct AnyEncodable: Encodable, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral {
    private let encodeFn: (Encoder) throws -> Void
    init<T: Encodable>(_ v: T) { encodeFn = v.encode }
    init(stringLiteral value: String) { self.init(value) }
    init(booleanLiteral value: Bool) { self.init(value) }
    func encode(to encoder: Encoder) throws { try encodeFn(encoder) }
}
