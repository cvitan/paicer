import Foundation
import Security
import XCTest

@testable import Paicer

/// Answers requests in place of OpenAI. Any address without an answer fails the
/// request, so a test can never reach the network.
final class FakeOpenAI: URLProtocol {
    struct Answer {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
        /// Comes instead of an answer.
        var error: URLError?
        /// The connection ends with this after the body.
        var cutOff: URLError?

        static func json(_ object: Any, status: Int = 200) -> Answer {
            Answer(status: status, body: try! JSONSerialization.data(withJSONObject: object))
        }
        static func failed(_ code: URLError.Code) -> Answer { Answer(error: URLError(code)) }
    }
    struct Request {
        let method, address: String
        let headers: [String: String]
        let body: Data
        var form: [String: String] {
            let text = "http://a/?" + String(decoding: body, as: UTF8.self)
            let items = URLComponents(string: text)?.queryItems ?? []
            return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        }
    }

    private static let lock = NSLock()
    private static var answers: [String: [Answer]] = [:]
    private static var seen: [Request] = []

    static func start() -> URLSession {
        lock.withLock { answers = [:]; seen = [] }
        return session()
    }
    static func session() -> URLSession { Web.session(protocols: [FakeOpenAI.self]) }
    /// The answers to one address, in order. The last one repeats.
    static func answer(_ address: String, _ new: Answer...) {
        lock.withLock { answers[address] = new }
    }
    static func requests(_ address: String) -> [Request] {
        lock.withLock { seen.filter { $0.address == address } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let address = request.url!.absoluteString
        let answer: Answer = Self.lock.withLock {
            Self.seen.append(
                Request(
                    method: request.httpMethod ?? "", address: address,
                    headers: request.allHTTPHeaderFields ?? [:], body: Self.body(of: request)))
            guard let list = Self.answers[address], let first = list.first else {
                return .failed(.unsupportedURL)
            }
            if list.count > 1 { Self.answers[address]!.removeFirst() }
            return first
        }
        if let error = answer.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1",
            headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        if let cutOff = answer.cutOff {
            client?.urlProtocol(self, didFailWithError: cutOff)
        } else {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    /// A body arrives here as a stream.
    private static func body(of request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return data
    }
}

final class MemoryStore: SecretStore {
    var values: [String: Data] = [:]
    /// As on a phone that was not unlocked yet.
    var isLocked = false
    func read(_ name: String) throws -> Data? {
        if isLocked { throw ChatGPTProblem.other("keychain_locked") }
        return values[name]
    }
    func write(_ data: Data, _ name: String) throws { values[name] = data }
    func delete(_ name: String) { values[name] = nil }
}

/// Signs ID tokens like OpenAI does.
struct TokenMaker {
    let id: String
    private let secret: SecKey

    init(id: String = "key-1") {
        self.id = id
        let kind: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048,
        ]
        secret = SecKeyCreateRandomKey(kind as CFDictionary, nil)!
    }

    /// What OpenAI publishes. iOS writes a 2048 bit key as a fixed frame around
    /// 256 bytes of modulus and the exponent 65537.
    var published: [String: String] {
        let key = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(secret)!, nil)! as Data
        precondition(key.count == 270)
        return [
            "kid": id, "kty": "RSA", "alg": "RS256", "use": "sig",
            "n": Self.text(key.dropFirst(9).prefix(256)), "e": "AQAB",
        ]
    }

    func token(_ claims: [String: Any], alg: String = "RS256") -> String {
        let header = Self.text(["alg": alg, "kid": id, "typ": "JWT"])
        let signed = header + "." + Self.text(claims)
        let signature =
            SecKeyCreateSignature(
                secret, .rsaSignatureMessagePKCS1v15SHA256, Data(signed.utf8) as CFData, nil)! as Data
        return signed + "." + Self.text(signature)
    }

    static func text(_ object: [String: Any]) -> String {
        text(try! JSONSerialization.data(withJSONObject: object, options: .sortedKeys))
    }
    static func text(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

func assertThrows<T, E: Error & Equatable>(
    _ want: E, line: UInt = #line, _ work: () async throws -> T
) async {
    do {
        _ = try await work()
        XCTFail("nothing was thrown", line: line)
    } catch {
        XCTAssertEqual(error as? E, want, "\(error)", line: line)
    }
}
