import Foundation
import UIKit

/// An error to show: from the server (`status` ≥ 400, its own message in the app's language) or made here
/// (`status` 0: no connection, timeout…).
struct APIError: Error, LocalizedError {
    var status: Int
    var message: String
    var code: String?
    var errorDescription: String? { message }

    static func local(_ code: String, _ pt: String, _ en: String) -> APIError { APIError(status: 0, message: L(pt, en), code: code) }
    static let offline = local("offline", "Não foi possível contactar o servidor. Verifique a ligação à internet.", "Can’t reach the server. Check the internet connection.")
}

extension Notification.Name {
    /// The server ended this phone's session (owner signed it out, 30 days, phone removed).
    static let physioSignedOut = Notification.Name("physiopulse.signed-out")
    /// Something was written: screens reload what they show.
    static let physioChanged = Notification.Name("physiopulse.changed")
}

/// The only code that talks to the clinic server (the iPhone's version of `src-tauri/src/server.rs`).
/// - Requests go only to the configured server, only under /api/.
/// - The session token lives here in memory while the app is unlocked, and in the keychain behind Face ID.
///   Screens never see it.
/// - Every request carries the device key, the device kind (`phone`) and the app's language.
/// - Plain http only on the clinic's own network; internet addresses must be https.
/// - Nothing is cached on disk (ephemeral session): patient data stays in memory only.
final class API: @unchecked Sendable {
    static let shared = API()

    private let lock = NSLock()
    private var _base: String?
    private var _token: String?
    private var _ticket: String?
    private lazy var deviceKey: String = Keychain.deviceKey()

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 30
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    private init() {
        _base = UserDefaults.standard.string(forKey: "server")
        if Demo.on, let s = Demo.arg("-demoServer") { _base = s.isEmpty || s == "none" ? nil : "https://" + s }
    }

    var base: String? { lock.withLock { _base } }
    var hasToken: Bool { lock.withLock { _token != nil } }

    /// Drop the token from memory (the app left the screen). It stays in the keychain behind Face ID.
    func forgetTokenInMemory() { lock.withLock { _token = nil } }
    func setToken(_ t: String?) { lock.withLock { _token = t } }
    /// After sign-in: keep the token behind Face ID.
    func persistToken() throws {
        guard let t = lock.withLock({ _token }) else { return }
        try Keychain.saveToken(t)
    }

    // ───────── the server address ─────────

    /// "clinica.duckdns.org" → https://…, "192.168.1.64:8095" → http://… (same rules as the desktop).
    static func normalise(_ input: String) throws -> String {
        let bad = APIError.local("bad_address", "Use um endereço como clinica.duckdns.org ou 192.168.1.64:8095.", "Use an address like clinica.duckdns.org or 192.168.1.64:8095.")
        var u = input.trimmed
        while u.hasSuffix("/") { u.removeLast() }
        if u.isEmpty || u.count > 200 || u.contains(where: \.isWhitespace) { throw bad }
        var scheme: String?
        var rest = u
        if let r = u.range(of: "://") {
            let s = u[..<r.lowerBound].lowercased()
            guard s == "http" || s == "https" else { throw bad }
            scheme = s
            rest = String(u[r.upperBound...])
        }
        let hostPort = rest.split(separator: "/").first.map(String.init) ?? rest
        let host: String
        if hostPort.hasPrefix("[") { host = String(hostPort.split(separator: "]").first ?? "") + "]" }
        else if let i = hostPort.lastIndex(of: ":") { host = String(hostPort[..<i]) }
        else { host = hostPort }
        if host.isEmpty { throw bad }
        let local = isLocal(host)
        switch scheme {
        case "http" where !local:
            throw APIError.local("https_needed", "Os endereços na internet têm de começar por https://.", "Addresses on the internet must start with https://.")
        case .some(let s): return "\(s)://\(rest)"
        case .none: return "\(local ? "http" : "https")://\(rest)"
        }
    }

    /// The clinic's own network (or Tailscale): private, loopback and link-local addresses, names without dots, .local.
    static func isLocal(_ hostIn: String) -> Bool {
        let h = hostIn.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let parts = h.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4 && h.split(separator: ".").count == 4 {
            let (a, b) = (parts[0], parts[1])
            return a == 10 || a == 127 || (a == 172 && (16...31).contains(b)) || (a == 192 && b == 168)
                || (a == 169 && b == 254) || (a == 100 && (64..<128).contains(b))
        }
        if h.contains(":") { return h == "::1" || h.lowercased().hasPrefix("fc") || h.lowercased().hasPrefix("fd") }
        return !h.contains(".") || h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa")
    }

    /// Checks the address answers like a PhysioPulse server, then keeps it.
    func connect(_ input: String) async throws -> ServerStatus {
        let b = try API.normalise(input)
        guard let url = URL(string: "\(b)/api/status") else { throw APIError.offline }
        let data: Data
        do { (data, _) = try await session.data(from: url) } catch {
            throw APIError.local("offline_address", "Não foi possível contactar o servidor. Verifique a ligação à internet e se o endereço está certo.", "Can’t reach the server. Check the internet connection and that the address is right.")
        }
        guard let st = try? decoder.decode(ServerStatus.self, from: data) else {
            throw APIError.local("not_physiopulse", "Esse endereço não é um servidor PhysioPulse.", "That address isn’t a PhysioPulse server.")
        }
        lock.withLock { _base = b }
        UserDefaults.standard.set(b, forKey: "server")
        return st
    }

    // ───────── requests ─────────

    /// One call for every request. Returns the raw JSON; `get`/`send` decode it.
    @discardableResult
    func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, timeout: TimeInterval? = nil) async throws -> Data {
        guard path.hasPrefix("/"), !path.contains(".."), !path.contains("://") else {
            throw APIError.local("invalid", "Pedido inválido.", "Invalid request.")
        }
        if Demo.on { return Demo.data(method, path) }
        guard let b = base, let url = URL(string: "\(b)/api\(path)") else {
            throw APIError.local("no_server", "Ainda não há servidor configurado.", "No server set up yet.")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout ?? (method == "GET" ? 30 : 120)
        let deviceName = await MainActor.run { UIDevice.current.name }
        req.setValue(String(deviceName.prefix(80)), forHTTPHeaderField: "X-Device")
        req.setValue(deviceKey, forHTTPHeaderField: "X-Device-Key")
        // The server keeps phone sessions 30 days without idle timeout, only on a device the owner approved as a phone.
        req.setValue("phone", forHTTPHeaderField: "X-Device-Kind")
        req.setValue(Prefs.shared.lang.header, forHTTPHeaderField: "Accept-Language")
        if let t = lock.withLock({ _token }) { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }

        var body = body
        // Waiting for the owner's approval: the ticket goes in here (screens never have it).
        if path.hasPrefix("/auth/pending") {
            guard let ticket = lock.withLock({ _ticket }) else {
                throw APIError.local("no_pending", "Este passo expirou. Entre de novo.", "This step expired. Sign in again.")
            }
            var o = body ?? [:]
            o["ticket"] = ticket
            body = o
        }
        if path == "/auth/login" { lock.withLock { _ticket = nil } }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) } catch let e as URLError where e.code == .timedOut {
            throw APIError.local("timeout", "O servidor demorou demasiado a responder. Tente de novo.", "The server took too long to answer. Try again.")
        } catch {
            throw APIError.offline
        }
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status >= 400 {
            if status == 401 {
                lock.withLock { _token = nil }
                // The phone session is over: forget it on the phone too.
                if !path.hasPrefix("/auth/") {
                    Keychain.deleteToken()
                    await MainActor.run { NotificationCenter.default.post(name: .physioSignedOut, object: nil) }
                }
            }
            let code = obj?["error"] as? String
            if path.hasPrefix("/auth/pending") && (status == 401 || code == "device_revoked") { lock.withLock { _ticket = nil } }
            throw APIError(status: status, message: (obj?["message"] as? String) ?? L("Algo correu mal.", "Something went wrong."), code: code)
        }
        if let obj {
            if let t = obj["ticket"] as? String { lock.withLock { _ticket = t } }
            if let t = obj["token"] as? String { lock.withLock { _token = t; _ticket = nil } }
        }
        if path == "/auth/logout" { lock.withLock { _token = nil } }
        if method != "GET" { await MainActor.run { NotificationCenter.default.post(name: .physioChanged, object: nil) } }
        return data
    }

    func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
        try decode(try await call("GET", path))
    }

    func send<T: Decodable>(_ method: String, _ path: String, _ body: [String: Any]? = nil, as: T.Type = T.self, timeout: TimeInterval? = nil) async throws -> T {
        try decode(try await call(method, path, body, timeout: timeout))
    }

    func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try decoder.decode(T.self, from: data) } catch {
            #if DEBUG
            print("decode \(T.self): \(error)")
            #endif
            throw APIError.local("bad_answer", "O servidor respondeu de forma inesperada. Atualize o servidor ou a app.", "The server gave an unexpected answer. Update the server or the app.")
        }
    }

    /// "Sign Out": ends the session on the server (best effort, 5 s) and forgets it here.
    func signOut() async {
        if lock.withLock({ _token }) != nil { _ = try? await call("POST", "/auth/logout", timeout: 5) }
        lock.withLock { _token = nil; _ticket = nil }
        Keychain.deleteToken()
    }
}

struct OK: Decodable {}
