import CryptoKit
import Foundation
import Observation

/// Paicer's entry in the athlete's ChatGPT account. It stays after
/// disconnecting, because ChatGPT lists every new one as another app.
struct Registration: Codable, Equatable {
    /// This phone, by a random name.
    var host: String
    var client: String?
    /// The account it belongs to, until the athlete disconnects.
    var subject: String?
}

struct Tokens: Codable, Equatable {
    /// Empty when OpenAI no longer accepts the sign-in.
    var access: String
    var refresh: String?
    /// Saves choosing the account again at the next sign-in.
    var id: String
    var expires: Date
    var renewAfter: Date?
    var mayUsePlan: Bool
}

enum ConnectionState: Equatable { case none, connected, planNotAllowed, expired }

@MainActor
protocol Connection: AnyObject {
    var state: ConnectionState { get }
    /// Opens OpenAI's page. Throws `CancellationError` if the athlete closes it.
    func connect() async throws
    /// What a request needs, renewed when it is about to end.
    func access() async throws -> String
    /// A new one, after OpenAI refused this one.
    func renew(after refused: String) async throws -> String
    /// Forgets the sign-in. False if OpenAI could not confirm it.
    func disconnect() async -> Bool
    /// OpenAI refused a request because of the sign-in or its permissions.
    func refused(_ problem: ChatGPTProblem)
    /// Reads what is saved, if that was not possible before.
    func reload()
}

/// OpenAI's sign-in for open-source apps:
/// https://developers.openai.com/siwc/token-sharing-open-source/sign-in
@MainActor @Observable
final class SignIn: Connection {
    /// Shows a page and returns what came back to the address it was given.
    typealias Browse = (
        _ page: @escaping (_ redirect: String) -> URL, _ state: String
    ) async throws -> (values: [String: String], redirect: String)

    private enum Name { static let registration = "registration", tokens = "tokens" }
    private static let newClient = "dynamic_agent_client"
    private static let planScope = "chatgpt.tokens.use.direct"
    private static let scopes = "openid profile email offline_access resource.invoke \(planScope)"
    private static let resource = "https://api.openai.com/v1"
    private static let accounts = "\(Identity.issuer)/api/accounts"
    private static let tokenPage = URL(string: "\(accounts)/oauth/token")!
    /// After one of these, only a new sign-in helps.
    private static let ended: Set = [
        "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
        "refresh_token_invalidated", "refresh_token_reused",
    ]

    /// Nothing while the saved one can't be read, which must not look like a
    /// phone that never signed in.
    private var saved: Registration?
    private var tokens: Tokens?
    @ObservationIgnored private var renewal: Task<String, Error>?
    @ObservationIgnored private let store: SecretStore
    @ObservationIgnored private let web: Web
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let browse: Browse

    init(
        store: SecretStore, network: URLSession, now: @escaping () -> Date, browse: @escaping Browse
    ) {
        self.store = store
        self.web = Web(session: network)
        self.now = now
        self.browse = browse
        reload()
    }

    func reload() { try? load() }

    private func load() throws {
        guard saved == nil else { return }
        func read<T: Decodable>(_ name: String) throws -> T? {
            try store.read(name).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        let found: Registration? = try read(Name.registration)
        tokens = try read(Name.tokens)
        saved = found ?? Registration(host: "urn:uuid:\(UUID().uuidString.lowercased())")
    }

    private var registration: Registration {
        get { saved ?? Registration(host: "") }
        set { saved = newValue }
    }

    var state: ConnectionState {
        guard let tokens else { return .none }
        if tokens.access.isEmpty { return .expired }
        return tokens.mayUsePlan ? .connected : .planNotAllowed
    }

    // MARK: - Signing in

    func connect() async throws {
        try load()
        // Saved first, so this phone never gets a second name.
        try save(registration, Name.registration)
        let known = registration.client
        let state = Self.random(), nonce = Self.random(), verifier = Self.random()
        var fields = [
            "client_id": known ?? Self.newClient,
            "ext_agent_host_id": registration.host,
            "response_type": "code",
            "scope": Self.scopes,
            "resource": Self.resource,
            "state": state,
            "nonce": nonce,
            "code_challenge_method": "S256",
            "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL,
        ]
        if known == nil { fields["agent_name_hint"] = "Paicer" }
        if known != nil, let tokens { fields["id_token_hint"] = tokens.id }
        if self.state == .planNotAllowed { fields["prompt"] = "consent" }

        let values: [String: String], redirect: String
        do {
            (values, redirect) = try await browse(
                { redirect in
                    let query = Web.encoded(fields.merging(["redirect_uri": redirect]) { $1 })
                    return URL(string: "\(Self.accounts)/authorize?\(query)")!
                }, state)
        } catch let error as CancellationError {
            // OpenAI's page may have refused this registration without saying so
            // to the app. Nobody is connected, so a new one costs nothing.
            if registration.subject == nil, known != nil { forgetClient() }
            throw error
        }
        guard values["iss"] == nil || values["iss"] == Identity.issuer else {
            throw ChatGPTProblem.other("wrong_issuer")
        }
        if let error = values["error"] { throw refusal(error) }
        let client = values["client_id"] ?? known ?? ""
        // After disconnecting, another account may have another registration.
        guard known == nil || client == known || registration.subject == nil else {
            throw ChatGPTProblem.otherAccount
        }
        guard let code = values["code"], !code.isEmpty, client != Self.newClient,
            client.wholeMatch(of: /[A-Za-z0-9_-]{1,200}/) != nil
        else { throw ChatGPTProblem.other("registration_incomplete") }
        registration.client = client
        try save(registration, Name.registration)

        let reply = try await token([
            "grant_type": "authorization_code", "client_id": client, "code": code,
            "code_verifier": verifier, "redirect_uri": redirect, "resource": Self.resource,
        ])
        guard let id = reply.id_token else { throw ChatGPTProblem.other("invalid_id_token") }
        let subject = try await subject(of: id, client: client, nonce: nonce)
        guard registration.subject == nil || registration.subject == subject else {
            throw ChatGPTProblem.otherAccount
        }
        let granted = (reply.scope ?? values["scope"] ?? "").split(separator: " ")
        // A renewal of the earlier sign-in must not end after this one.
        renewal?.cancel()
        _ = await renewal?.result
        let new = newTokens(reply, id: id, mayUsePlan: granted.contains(Substring(Self.planScope)))
        try save(new, Name.tokens)
        tokens = new
        registration.subject = subject
        try save(registration, Name.registration)
    }

    private func refusal(_ error: String) -> ChatGPTProblem {
        if ["invalid_client", "unauthorized_client"].contains(error) { forgetClient() }
        return ChatGPTProblem(code: error)
    }

    private func forgetClient() {
        registration.client = nil
        try? save(registration, Name.registration)
    }

    private func subject(of token: String, client: String, nonce: String) async throws -> String {
        // Another kind of key must not hide the right one.
        struct MaybeKey: Decodable {
            let key: Identity.Key?
            init(from decoder: Decoder) throws { key = try? Identity.Key(from: decoder) }
        }
        struct Keys: Decodable { let keys: [MaybeKey] }
        // A second time, in case OpenAI just started to use another key.
        for _ in 1...2 {
            let page = try await web.get(URL(string: "\(Identity.issuer)/.well-known/jwks.json")!)
            guard page.status == 200, let keys = try? JSONDecoder().decode(Keys.self, from: page.body)
            else { throw ChatGPTProblem.busy }
            do {
                return try Identity.subject(
                    of: token, keys: keys.keys.compactMap(\.key), client: client, nonce: nonce, now: now())
            } catch Identity.Problem.unknownKey { continue } catch { break }
        }
        throw ChatGPTProblem.other("invalid_id_token")
    }

    // MARK: - Renewing

    func access() async throws -> String {
        try load()
        guard let tokens, !tokens.access.isEmpty else { throw ChatGPTProblem.notConnected }
        guard tokens.mayUsePlan else { throw ChatGPTProblem.planNotAllowed }
        let left = tokens.expires.timeIntervalSince(now())
        let mayRenew = tokens.renewAfter.map { $0 <= now() } ?? true
        if left > 300 || (left > 0 && !mayRenew) { return tokens.access }
        return try await renew(after: tokens.access)
    }

    func renew(after refused: String) async throws -> String {
        if let renewal { return try await renewal.value }
        guard let tokens, !tokens.access.isEmpty else { throw ChatGPTProblem.notConnected }
        guard tokens.access == refused else { return tokens.access }
        let task = Task { try await renew(tokens) }
        // Everyone who asks in the meantime gets the same answer, because
        // OpenAI accepts each refresh token only once.
        renewal = task
        defer { renewal = nil }
        return try await task.value
    }

    private func renew(_ old: Tokens) async throws -> String {
        guard let refresh = old.refresh, let client = registration.client else {
            end(old)
            throw ChatGPTProblem.notConnected
        }
        let reply: Reply
        do {
            reply = try await token([
                "grant_type": "refresh_token", "client_id": client, "refresh_token": refresh,
                "resource": Self.resource,
            ])
        } catch ChatGPTProblem.notConnected {
            end(old)
            throw ChatGPTProblem.notConnected
        }
        let mayUsePlan = reply.scope?.split(separator: " ").contains(Substring(Self.planScope))
        var new = newTokens(reply, id: old.id, mayUsePlan: mayUsePlan ?? old.mayUsePlan)
        new.refresh = reply.refresh_token ?? refresh
        // The old one is used up, so the new one counts even if it cannot be saved.
        tokens = new
        try? save(new, Name.tokens)
        return new.access
    }

    /// Keeps only what makes signing in again easier.
    private func end(_ old: Tokens) {
        var ended = old
        ended.access = ""
        ended.refresh = nil
        tokens = ended
        try? save(ended, Name.tokens)
    }

    func refused(_ problem: ChatGPTProblem) {
        guard var tokens, !tokens.access.isEmpty else { return }
        switch problem {
        case .notConnected: end(tokens)
        case .planNotAllowed:
            // So that the next sign-in asks for it.
            tokens.mayUsePlan = false
            self.tokens = tokens
            try? save(tokens, Name.tokens)
        default: break
        }
    }

    // MARK: - Disconnecting

    func disconnect() async -> Bool {
        guard (try? load()) != nil else { return false }
        renewal?.cancel()
        _ = await renewal?.result
        let refresh = tokens?.refresh, client = registration.client
        tokens = nil
        store.delete(Name.tokens)
        registration.subject = nil
        try? save(registration, Name.registration)

        // An expired sign-in has nothing left to revoke.
        guard let refresh, let client else { return true }
        let form = ["token": refresh, "token_type_hint": "refresh_token", "client_id": client]
        for _ in 1...2 {
            let page = URL(string: "\(Self.accounts)/oauth/revoke")!
            if let answer = try? await web.post(form, to: page), answer.status == 200 { return true }
        }
        return false
    }

    // MARK: - Talking to OpenAI

    private struct Reply: Decodable {
        let access_token: String
        let refresh_token, id_token, scope: String?
        let expires_in: Double
        let earliest_refresh_at: Moment?
    }

    /// OpenAI writes a time as a number or as text.
    private struct Moment: Decodable {
        let date: Date?
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer()
            if let seconds = try? value.decode(Double.self) {
                date = Date(timeIntervalSince1970: seconds)
            } else {
                let text = (try? value.decode(String.self)) ?? ""
                let whole = text.replacing(/\.\d+/, with: "")
                date = ISO8601DateFormatter().date(from: whole)
            }
        }
    }

    private func newTokens(_ reply: Reply, id: String, mayUsePlan: Bool) -> Tokens {
        Tokens(
            access: reply.access_token, refresh: reply.refresh_token, id: id,
            expires: now().addingTimeInterval(reply.expires_in),
            renewAfter: reply.earliest_refresh_at?.date, mayUsePlan: mayUsePlan)
    }

    private func token(_ form: [String: String]) async throws -> Reply {
        let answer = try await web.post(form, to: Self.tokenPage)
        if answer.status == 200 {
            guard let reply = try? JSONDecoder().decode(Reply.self, from: answer.body),
                !reply.access_token.isEmpty, reply.expires_in > 0
            else { throw ChatGPTProblem.other("invalid_token_response") }
            return reply
        }
        guard (400..<500).contains(answer.status) else { throw ChatGPTProblem.busy }
        let body = try? JSONSerialization.jsonObject(with: answer.body) as? [String: Any]
        let error = body?["error"] as? String ?? (body?["error"] as? [String: Any])?["code"] as? String
        if form["grant_type"] == "refresh_token", let error, Self.ended.contains(error) {
            throw ChatGPTProblem.notConnected
        }
        throw refusal(error ?? "status_\(answer.status)")
    }

    // MARK: - Helpers

    private func save(_ value: some Encodable, _ name: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try store.write(encoder.encode(value), name)
    }

    private static func random() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL
    }
}
