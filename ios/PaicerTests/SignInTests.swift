import XCTest

@testable import Paicer

@MainActor
final class SignInTests: XCTestCase {
    private static let maker = TokenMaker()
    private let token = "https://auth.openai.com/api/accounts/oauth/token"
    private let keys = "https://auth.openai.com/.well-known/jwks.json"
    private let revoke = "https://auth.openai.com/api/accounts/oauth/revoke"
    private let allScopes =
        "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"

    private var network: URLSession!
    private var store: MemoryStore!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    /// The addresses of the pages that were opened, as their fields.
    private var pages: [[String: String]] = []
    /// What comes back from the page. Without it, the athlete closes the page.
    private var comesBack: [String: String]? = ["code": "abc", "client_id": "oaiapp_1"]
    private var subject = "athlete"

    override func setUp() async throws {
        network = FakeOpenAI.start()
        store = MemoryStore()
        pages = []
        FakeOpenAI.answer(keys, .json(["keys": [Self.maker.published]]))
    }

    private func signIn() -> SignIn {
        SignIn(store: store, network: network, now: { [unowned self] in now }) {
            [unowned self] page, state in
            let redirect = "http://127.0.0.1:1455/auth/callback"
            let address = URLComponents(url: page(redirect), resolvingAgainstBaseURL: false)!
            XCTAssertEqual(address.path, "/api/accounts/authorize")
            let fields = Dictionary(
                uniqueKeysWithValues: address.queryItems!.map { ($0.name, $0.value!) })
            XCTAssertEqual(fields["state"], state)
            pages.append(fields)
            guard var values = comesBack else { throw CancellationError() }
            values["state"] = state
            // The page is where OpenAI learns the nonce.
            if givesTokens { prepareTokens(fields["nonce"]!) }
            return (values, redirect)
        }
    }
    private var givesTokens = true

    private func prepareTokens(_ nonce: String) {
        let id = Self.maker.token([
            "iss": "https://auth.openai.com", "aud": client, "sub": subject, "nonce": nonce,
            "iat": now.timeIntervalSince1970, "exp": now.timeIntervalSince1970 + 3600,
        ])
        FakeOpenAI.answer(
            token,
            .json([
                "access_token": "access-1", "refresh_token": "refresh-1", "id_token": id,
                "token_type": "Bearer", "expires_in": 3600, "scope": grantedScopes,
            ]))
    }
    private var client = "oaiapp_1"
    private lazy var grantedScopes = allScopes

    private func renewed(_ number: Int) -> FakeOpenAI.Answer {
        .json([
            "access_token": "access-\(number)", "refresh_token": "refresh-\(number)",
            "token_type": "Bearer", "expires_in": 3600,
        ])
    }

    // MARK: - Signing in

    func testTheFirstSignInRegistersPaicer() async throws {
        let signIn = signIn()
        XCTAssertEqual(signIn.state, .none)
        try await signIn.connect()
        XCTAssertEqual(signIn.state, .connected)
        let access = try await signIn.access()
        XCTAssertEqual(access, "access-1")

        let page = pages[0]
        XCTAssertEqual(page["client_id"], "dynamic_agent_client")
        XCTAssertEqual(page["agent_name_hint"], "Paicer")
        XCTAssertTrue(page["ext_agent_host_id"]!.hasPrefix("urn:uuid:"))
        XCTAssertEqual(page["scope"], allScopes)
        XCTAssertEqual(page["resource"], "https://api.openai.com/v1")
        XCTAssertEqual(page["response_type"], "code")
        XCTAssertEqual(page["code_challenge_method"], "S256")
        XCTAssertEqual(page["redirect_uri"], "http://127.0.0.1:1455/auth/callback")
        XCTAssertNil(page["id_token_hint"])
        XCTAssertNil(page["prompt"])

        let form = FakeOpenAI.requests(token)[0].form
        XCTAssertEqual(form["grant_type"], "authorization_code")
        XCTAssertEqual(form["client_id"], "oaiapp_1")
        XCTAssertEqual(form["code"], "abc")
        XCTAssertEqual(form["redirect_uri"], page["redirect_uri"])
        XCTAssertEqual(form["resource"], "https://api.openai.com/v1")
        XCTAssertNotNil(form["code_verifier"])
        XCTAssertNotEqual(form["code_verifier"], page["code_challenge"])
    }

    func testTheSignInIsKept() async throws {
        try await signIn().connect()
        let again = signIn()
        XCTAssertEqual(again.state, .connected)
        let access = try await again.access()
        XCTAssertEqual(access, "access-1")
    }

    func testAFailedExchangeDoesNotRegisterTwice() async throws {
        let signIn = signIn()
        givesTokens = false
        FakeOpenAI.answer(token, .failed(.notConnectedToInternet))
        await assertThrows(ChatGPTProblem.noInternet) { try await signIn.connect() }
        XCTAssertEqual(signIn.state, .none)

        givesTokens = true
        comesBack = ["code": "def"]
        try await signIn.connect()
        XCTAssertEqual(signIn.state, .connected)
        XCTAssertEqual(pages[1]["client_id"], "oaiapp_1")
        XCTAssertNil(pages[1]["agent_name_hint"])
        XCTAssertEqual(pages[1]["ext_agent_host_id"], pages[0]["ext_agent_host_id"])
        XCTAssertNotEqual(pages[1]["nonce"], pages[0]["nonce"])
        XCTAssertNotEqual(pages[1]["code_challenge"], pages[0]["code_challenge"])
    }

    func testAnIncompleteRegistrationIsNotKept() async throws {
        let signIn = signIn()
        for client in [nil, "dynamic_agent_client", "", "a b"] {
            comesBack = ["code": "abc", "client_id": client].compactMapValues { $0 }
            await assertThrows(ChatGPTProblem.other("registration_incomplete")) {
                try await signIn.connect()
            }
        }
        XCTAssertTrue(pages.allSatisfy { $0["client_id"] == "dynamic_agent_client" })
        XCTAssertTrue(FakeOpenAI.requests(token).isEmpty)
    }

    func testClosingThePageChangesNothing() async throws {
        let signIn = signIn()
        try await signIn.connect()
        let before = store.values
        comesBack = nil
        do {
            try await signIn.connect()
            XCTFail("nothing was thrown")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(signIn.state, .connected)
        XCTAssertEqual(store.values, before)
    }

    func testAnUnsignedIdentityIsRefused() async throws {
        FakeOpenAI.answer(keys, .json(["keys": [TokenMaker().published]]))
        let signIn = signIn()
        await assertThrows(ChatGPTProblem.other("invalid_id_token")) { try await signIn.connect() }
        XCTAssertEqual(signIn.state, .none)
    }

    func testANewKeyIsFetchedOnce() async throws {
        FakeOpenAI.answer(
            keys, .json(["keys": [TokenMaker(id: "old").published]]),
            .json(["keys": [Self.maker.published]]))
        let signIn = signIn()
        try await signIn.connect()
        XCTAssertEqual(signIn.state, .connected)
        XCTAssertEqual(FakeOpenAI.requests(keys).count, 2)

        FakeOpenAI.answer(keys, .json(["keys": [TokenMaker(id: "old").published]]))
        store = MemoryStore()
        let other = self.signIn()
        await assertThrows(ChatGPTProblem.other("invalid_id_token")) { try await other.connect() }
    }

    func testAnotherIssuerIsRefused() async throws {
        comesBack = ["code": "abc", "client_id": "oaiapp_1", "iss": "https://example.com"]
        let signIn = signIn()
        await assertThrows(ChatGPTProblem.other("wrong_issuer")) { try await signIn.connect() }
        XCTAssertTrue(FakeOpenAI.requests(token).isEmpty)
    }

    func testAnotherAccountNeverMixesWithTheSavedOne() async throws {
        let signIn = signIn()
        try await signIn.connect()
        let before = store.values
        subject = "someone else"
        comesBack = ["code": "abc"]
        await assertThrows(ChatGPTProblem.otherAccount) { try await signIn.connect() }
        subject = "athlete"
        comesBack = ["code": "abc", "client_id": "oaiapp_2"]
        await assertThrows(ChatGPTProblem.otherAccount) { try await signIn.connect() }
        XCTAssertEqual(store.values, before)
        let access = try await signIn.access()
        XCTAssertEqual(access, "access-1")
    }

    func testAnotherAccountMayHaveAnotherRegistration() async throws {
        let signIn = signIn()
        try await signIn.connect()
        _ = await signIn.disconnect()
        comesBack = ["code": "abc", "client_id": "oaiapp_2"]
        // It gets past the registration. The made-up identity is for the first one.
        await assertThrows(ChatGPTProblem.other("invalid_id_token")) { try await signIn.connect() }
    }

    func testDecliningTheUseOfThePlan() async throws {
        grantedScopes = "openid profile email offline_access"
        let signIn = signIn()
        try await signIn.connect()
        XCTAssertEqual(signIn.state, .planNotAllowed)
        await assertThrows(ChatGPTProblem.planNotAllowed) { try await signIn.access() }

        grantedScopes = allScopes
        comesBack = ["code": "abc"]
        try await signIn.connect()
        XCTAssertEqual(pages[1]["prompt"], "consent")
        XCTAssertNotNil(pages[1]["id_token_hint"])
        XCTAssertEqual(signIn.state, .connected)
    }

    func testDecliningTheWholeSignIn() async throws {
        comesBack = ["error": "access_denied"]
        let signIn = signIn()
        await assertThrows(ChatGPTProblem.planNotAllowed) { try await signIn.connect() }
        XCTAssertEqual(signIn.state, .none)
        XCTAssertTrue(FakeOpenAI.requests(token).isEmpty)
    }

    func testAnotherKindOfKeyDoesNotMatter() async throws {
        FakeOpenAI.answer(
            keys, .json(["keys": [["kid": "ec", "kty": "EC", "crv": "P-256"], Self.maker.published]]))
        let signIn = signIn()
        try await signIn.connect()
        XCTAssertEqual(signIn.state, .connected)
    }

    func testALockedPhoneDoesNotLookLikeANewOne() async throws {
        try await signIn().connect()
        let before = store.values
        store.isLocked = true
        let early = signIn()
        await assertThrows(ChatGPTProblem.other("keychain_locked")) { try await early.connect() }
        XCTAssertEqual(store.values, before)
        XCTAssertEqual(pages.count, 1)
        store.isLocked = false
        early.reload()
        XCTAssertEqual(early.state, .connected)
        let access = try await early.access()
        XCTAssertEqual(access, "access-1")
    }

    func testWhatOpenAIRefusesChangesTheState() async throws {
        let signIn = signIn()
        try await signIn.connect()
        signIn.refused(.planNotAllowed)
        XCTAssertEqual(signIn.state, .planNotAllowed)
        comesBack = ["code": "abc"]
        try await signIn.connect()
        XCTAssertEqual(pages[1]["prompt"], "consent")
        signIn.refused(.notConnected)
        XCTAssertEqual(signIn.state, .expired)
        XCTAssertEqual(self.signIn().state, .expired)
        signIn.refused(.usageLimit)
        XCTAssertEqual(signIn.state, .expired)
    }

    // MARK: - Renewing

    func testAccessIsRenewedOnceForSeveralRequests() async throws {
        let signIn = signIn()
        try await signIn.connect()
        FakeOpenAI.answer(token, renewed(2), renewed(3))
        now += 3400
        async let one = signIn.access()
        async let two = signIn.access()
        let both = try await [one, two]
        XCTAssertEqual(both, ["access-2", "access-2"])
        let form = FakeOpenAI.requests(token).last!.form
        XCTAssertEqual(form["grant_type"], "refresh_token")
        XCTAssertEqual(form["refresh_token"], "refresh-1")
        XCTAssertEqual(form["client_id"], "oaiapp_1")
        XCTAssertEqual(FakeOpenAI.requests(token).count, 2)

        // The newest one is kept, and used the next time.
        now += 3400
        _ = try await self.signIn().access()
        XCTAssertEqual(FakeOpenAI.requests(token).last!.form["refresh_token"], "refresh-2")
    }

    func testAccessIsNotRenewedTooEarly() async throws {
        let signIn = signIn()
        try await signIn.connect()
        now += 3200
        let access = try await signIn.access()
        XCTAssertEqual(access, "access-1")
        XCTAssertEqual(FakeOpenAI.requests(token).count, 1)
    }

    func testOpenAISaysWhenAccessMayBeRenewed() async throws {
        let signIn = signIn()
        try await signIn.connect()
        now += 3400
        let start = now
        for (number, moment) in [
            (2, "2027-01-15T09:55:20.123Z" as Any), (4, 1_800_006_920 as Any),
        ] {
            // Both name the moment 80 seconds before the new access ends.
            now = start
            FakeOpenAI.answer(
                token,
                .json([
                    "access_token": "access-\(number)", "refresh_token": "refresh",
                    "expires_in": 3600, "earliest_refresh_at": moment,
                ]), renewed(number + 1))
            _ = try await signIn.renew(after: "access-\(number - 1)")
            now += 3400
            let early = try await signIn.access()
            XCTAssertEqual(early, "access-\(number)", "\(moment)")
            now += 150
            let later = try await signIn.access()
            XCTAssertEqual(later, "access-\(number + 1)", "\(moment)")
        }
    }

    func testARefusedAccessIsRenewedOnce() async throws {
        let signIn = signIn()
        try await signIn.connect()
        FakeOpenAI.answer(token, renewed(2), renewed(3))
        let new = try await signIn.renew(after: "access-1")
        XCTAssertEqual(new, "access-2")
        // Someone else renewed it already.
        let same = try await signIn.renew(after: "access-1")
        XCTAssertEqual(same, "access-2")
    }

    func testAnUnusableRenewalAsksToConnectAgain() async throws {
        for (error, reason) in [
            ("invalid_grant", "refresh_token_invalidated"), ("refresh_token_reused", ""),
        ] {
            store = MemoryStore()
            comesBack = ["code": "abc", "client_id": "oaiapp_1"]
            now = Date(timeIntervalSince1970: 1_800_000_000)
            let signIn = signIn()
            try await signIn.connect()
            FakeOpenAI.answer(token, .json(["error": error, "error_reason": reason], status: 400))
            now += 90_000
            await assertThrows(ChatGPTProblem.notConnected) { try await signIn.access() }
            XCTAssertEqual(signIn.state, .expired)
            let again = self.signIn()
            XCTAssertEqual(again.state, .expired)
            let asked = FakeOpenAI.requests(token).count
            await assertThrows(ChatGPTProblem.notConnected) { try await again.access() }
            XCTAssertEqual(FakeOpenAI.requests(token).count, asked)

            comesBack = ["code": "abc"]
            try await again.connect()
            XCTAssertEqual(pages.last!["client_id"], "oaiapp_1")
            XCTAssertNotNil(pages.last!["id_token_hint"])
            XCTAssertEqual(again.state, .connected)
        }
    }

    func testTroubleWhileRenewingKeepsTheSignIn() async throws {
        let signIn = signIn()
        try await signIn.connect()
        let before = store.values
        now += 7200
        FakeOpenAI.answer(token, .json([:], status: 503))
        await assertThrows(ChatGPTProblem.busy) { try await signIn.access() }
        FakeOpenAI.answer(token, .failed(.notConnectedToInternet))
        await assertThrows(ChatGPTProblem.noInternet) { try await signIn.access() }
        XCTAssertEqual(signIn.state, .connected)
        XCTAssertEqual(store.values, before)
        FakeOpenAI.answer(token, renewed(2))
        let access = try await signIn.access()
        XCTAssertEqual(access, "access-2")
    }

    // MARK: - Disconnecting

    func testDisconnectingRevokesAndForgets() async throws {
        let signIn = signIn()
        try await signIn.connect()
        FakeOpenAI.answer(revoke, .json([:], status: 503), Self.empty)
        let confirmed = await signIn.disconnect()
        XCTAssertTrue(confirmed)
        XCTAssertEqual(signIn.state, .none)
        let form = FakeOpenAI.requests(revoke).last!.form
        XCTAssertEqual(form["token"], "refresh-1")
        XCTAssertEqual(form["token_type_hint"], "refresh_token")
        XCTAssertEqual(form["client_id"], "oaiapp_1")
        await assertThrows(ChatGPTProblem.notConnected) { try await signIn.access() }
        XCTAssertFalse(store.values.values.contains { String(decoding: $0, as: UTF8.self).contains("refresh-1") })
    }
    private static let empty = FakeOpenAI.Answer()

    func testDisconnectingWithoutInternet() async throws {
        let signIn = signIn()
        try await signIn.connect()
        FakeOpenAI.answer(revoke, .failed(.notConnectedToInternet))
        let confirmed = await signIn.disconnect()
        XCTAssertFalse(confirmed)
        XCTAssertEqual(signIn.state, .none)
        XCTAssertEqual(FakeOpenAI.requests(revoke).count, 2)
    }

    func testAnotherAccountCanSignInAfterDisconnecting() async throws {
        let signIn = signIn()
        try await signIn.connect()
        FakeOpenAI.answer(revoke, Self.empty)
        _ = await signIn.disconnect()
        subject = "someone else"
        comesBack = ["code": "abc"]
        try await signIn.connect()
        XCTAssertEqual(signIn.state, .connected)
        XCTAssertEqual(pages[1]["client_id"], "oaiapp_1")
        XCTAssertNil(pages[1]["id_token_hint"])
    }

    func testARefusedRegistrationIsMadeAgain() async throws {
        let signIn = signIn()
        try await signIn.connect()
        FakeOpenAI.answer(revoke, Self.empty)
        _ = await signIn.disconnect()
        comesBack = ["error": "unauthorized_client"]
        await assertThrows(ChatGPTProblem.other("unauthorized_client")) { try await signIn.connect() }
        comesBack = ["code": "abc", "client_id": "oaiapp_2"]
        client = "oaiapp_2"
        try await signIn.connect()
        XCTAssertEqual(pages[2]["client_id"], "dynamic_agent_client")
        XCTAssertEqual(signIn.state, .connected)
    }

    func testClosingThePageAfterDisconnectingStartsAfresh() async throws {
        let signIn = signIn()
        try await signIn.connect()
        FakeOpenAI.answer(revoke, Self.empty)
        _ = await signIn.disconnect()
        comesBack = nil
        do { try await signIn.connect() } catch { XCTAssertTrue(error is CancellationError) }
        comesBack = ["code": "abc", "client_id": "oaiapp_1"]
        try await signIn.connect()
        XCTAssertEqual(pages[2]["client_id"], "dynamic_agent_client")
    }
}
