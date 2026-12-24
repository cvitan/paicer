import Foundation

/// Requests to OpenAI that send a form or fetch JSON.
struct Web {
    let session: URLSession

    /// Remembers nothing, and follows no redirect, because that could carry
    /// tokens to another place.
    static func session(protocols: [AnyClass] = []) -> URLSession {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.httpShouldSetCookies = false
        settings.urlCache = nil
        settings.urlCredentialStorage = nil
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.protocolClasses = protocols + (settings.protocolClasses ?? [])
        return URLSession(configuration: settings, delegate: NoRedirects(), delegateQueue: nil)
    }

    func get(_ url: URL) async throws -> (status: Int, body: Data) {
        try await send(URLRequest(url: url, timeoutInterval: 15))
    }

    func post(_ form: [String: String], to url: URL) async throws -> (status: Int, body: Data) {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(Self.encoded(form).utf8)
        return try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> (status: Int, body: Data) {
        do {
            let (body, response) = try await session.data(for: request)
            return ((response as? HTTPURLResponse)?.statusCode ?? 0, body)
        } catch { throw Self.problem(error) }
    }

    /// Trouble on the way to OpenAI.
    static func problem(_ error: Error) -> Error {
        guard let error = error as? URLError else { return error }
        switch error.code {
        case .cancelled: return CancellationError()
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost,
            .dnsLookupFailed, .networkConnectionLost:
            return ChatGPTProblem.noInternet
        default: return ChatGPTProblem.busy
        }
    }

    static func encoded(_ form: [String: String]) -> String {
        let safe = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encode = { (text: String) in text.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }
        return form.map { "\(encode($0))=\(encode($1))" }.sorted().joined(separator: "&")
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

extension Data {
    /// Base64 as tokens and addresses use it.
    init?(base64URL text: some StringProtocol) {
        let plain = text.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }

    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
