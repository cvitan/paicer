import XCTest

@testable import Paicer

final class IdentityTests: XCTestCase {
    private static let maker = TokenMaker()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func claims(_ changes: [String: Any] = [:], without: String = "") -> [String: Any] {
        let right: [String: Any] = [
            "iss": "https://auth.openai.com", "aud": "oaiapp_1", "sub": "athlete",
            "nonce": "once", "iat": 1_799_999_990, "exp": 1_800_003_600,
        ]
        return right.merging(changes) { $1 }.filter { $0.key != without }
    }

    private func subject(
        _ token: String, keys: [TokenMaker] = [maker], nonce: String? = "once"
    ) throws -> String {
        let keys = try keys.map {
            try JSONDecoder().decode(
                Identity.Key.self, from: JSONSerialization.data(withJSONObject: $0.published))
        }
        return try Identity.subject(of: token, keys: keys, client: "oaiapp_1", nonce: nonce, now: now)
    }

    private func refuses(
        _ changes: [String: Any] = [:], without: String = "", line: UInt = #line,
        file: StaticString = #filePath
    ) {
        let token = Self.maker.token(claims(changes, without: without))
        XCTAssertThrowsError(try subject(token), file: file, line: line) {
            XCTAssertEqual($0 as? Identity.Problem, .refused, file: file, line: line)
        }
    }

    func testARightTokenGivesItsSubject() throws {
        XCTAssertEqual(try subject(Self.maker.token(claims())), "athlete")
        XCTAssertEqual(
            try subject(Self.maker.token(claims(["aud": ["oaiapp_1"], "azp": "oaiapp_1"]))), "athlete")
        XCTAssertEqual(
            try subject(Self.maker.token(claims()), keys: [TokenMaker(id: "old"), Self.maker]), "athlete")
    }

    func testAChangedPayloadIsRefused() {
        var parts = Self.maker.token(claims()).split(separator: ".").map(String.init)
        parts[1] = TokenMaker.text(claims(["sub": "someone else"]))
        XCTAssertThrowsError(try subject(parts.joined(separator: "."))) {
            XCTAssertEqual($0 as? Identity.Problem, .refused)
        }
    }

    func testASignatureFromAnotherKeyIsRefused() {
        XCTAssertThrowsError(try subject(TokenMaker().token(claims()))) {
            XCTAssertEqual($0 as? Identity.Problem, .refused)
        }
    }

    func testAnUnknownKeyIsNamed() {
        XCTAssertThrowsError(try subject(TokenMaker(id: "new").token(claims()))) {
            XCTAssertEqual($0 as? Identity.Problem, .unknownKey)
        }
    }

    func testAnotherWayOfSigningIsRefused() {
        for alg in ["none", "HS256", "RS512", "rs256"] {
            XCTAssertThrowsError(try subject(Self.maker.token(claims(), alg: alg)), alg) {
                XCTAssertEqual($0 as? Identity.Problem, .refused, alg)
            }
        }
    }

    func testAnotherIssuerIsRefused() { refuses(["iss": "https://auth.openai.com.example"]) }
    func testAnotherAudienceIsRefused() { refuses(["aud": "oaiapp_2"]) }
    func testAnotherAuthorizedPartyIsRefused() { refuses(["azp": "oaiapp_2"]) }
    func testSeveralAudiencesNeedAnAuthorizedParty() { refuses(["aud": ["oaiapp_1", "oaiapp_2"]]) }
    func testAnotherNonceIsRefused() { refuses(["nonce": "twice"]) }
    func testAMissingNonceIsRefused() { refuses(without: "nonce") }
    func testAMissingSubjectIsRefused() { refuses(without: "sub") }
    func testAnEmptySubjectIsRefused() { refuses(["sub": ""]) }

    func testAnExpiredTokenIsRefused() throws {
        XCTAssertEqual(try subject(Self.maker.token(claims(["exp": 1_799_999_996]))), "athlete")
        refuses(["exp": 1_799_999_994])
        refuses(without: "exp")
    }

    func testOddTextIsRefused() {
        for token in ["", "a", "a.b.c", "..", "a.b.c.d", String(repeating: ".", count: 9)] {
            XCTAssertThrowsError(try subject(token), token)
        }
    }
}
