import Foundation
import Security

/// Checks an ID token, which says whose ChatGPT account this is.
enum Identity {
    enum Problem: Error, Equatable {
        /// OpenAI may have a new key, so its list is worth fetching again.
        case unknownKey
        case refused
    }

    /// A public key as OpenAI publishes it.
    struct Key: Decodable {
        let kid, kty, n, e: String
    }

    static let issuer = "https://auth.openai.com"
    /// Clocks are never exactly the same. In seconds.
    private static let tolerance = 5.0

    private struct Header: Decodable { let alg, kid: String }

    /// The account's ID, if everything about the token is right.
    static func subject(
        of token: String, keys: [Key], client: String, nonce: String?, now: Date
    ) throws -> String {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let head = Data(base64URL: parts[0]),
            let header = try? JSONDecoder().decode(Header.self, from: head), header.alg == "RS256",
            let signature = Data(base64URL: parts[2])
        else { throw Problem.refused }
        guard let key = keys.first(where: { $0.kid == header.kid }) else { throw Problem.unknownKey }
        guard let secKey = publicKey(key),
            SecKeyVerifySignature(
                secKey, .rsaSignatureMessagePKCS1v15SHA256,
                Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil)
        else { throw Problem.refused }

        guard let body = Data(base64URL: parts[1]),
            let claims = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
            claims["iss"] as? String == issuer,
            let audience = claims["aud"] as? [String] ?? (claims["aud"] as? String).map({ [$0] }),
            audience.contains(client),
            let expires = claims["exp"] as? Double,
            expires + tolerance > now.timeIntervalSince1970,
            nonce == nil || claims["nonce"] as? String == nonce,
            let subject = claims["sub"] as? String, !subject.isEmpty
        else { throw Problem.refused }
        let party = claims["azp"] as? String
        guard party == client || (claims["azp"] == nil && audience.count == 1) else {
            throw Problem.refused
        }
        return subject
    }

    /// iOS wants the two numbers of an RSA key in the frame of PKCS #1.
    private static func publicKey(_ key: Key) -> SecKey? {
        guard key.kty == "RSA", let modulus = Data(base64URL: key.n),
            let exponent = Data(base64URL: key.e), modulus.count >= 256
        else { return nil }
        let frame = block(0x30, number(modulus) + number(exponent))
        let kind: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        return SecKeyCreateWithData(frame as CFData, kind as CFDictionary, nil)
    }

    private static func number(_ bytes: Data) -> Data {
        // A leading zero keeps a large number from looking negative.
        block(0x02, (bytes.first ?? 0) < 0x80 ? bytes : [0] + bytes)
    }

    private static func block(_ kind: UInt8, _ content: Data) -> Data {
        var length = [UInt8](), rest = content.count
        while rest > 0 { length.insert(UInt8(rest & 0xFF), at: 0); rest >>= 8 }
        let size = content.count < 0x80 ? [UInt8(content.count)] : [0x80 | UInt8(length.count)] + length
        return Data([kind] + size) + content
    }
}
