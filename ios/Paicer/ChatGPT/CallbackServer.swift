import Foundation
import Network

/// Waits on this phone for OpenAI's page to return, and hands over what it says.
/// Only the request that belongs to this sign-in ends the wait.
final class CallbackServer: @unchecked Sendable {
    /// Closes the page. Nothing is passed along with it.
    static let scheme = "paicer-chatgpt"
    static let path = "/auth/callback"

    private let state: String
    // Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "ChatGPT callback")
    private var listener: NWListener?
    private var address = ""
    private var ready: CheckedContinuation<Void, Error>?
    private var waiter: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    init(state: String) { self.state = state }

    /// Tries a few ports, because another app may use the first one.
    func start() async throws -> UInt16 {
        for port in UInt16(1455)...1459 where (try? await listen(on: port)) != nil { return port }
        throw ChatGPTProblem.other("no_free_port")
    }

    func wait() async throws -> [String: String] {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let result = self.result {
                    continuation.resume(with: result)
                } else {
                    self.waiter = continuation
                }
            }
        }
    }

    /// The first result counts.
    func finish(_ result: Result<[String: String], Error>) {
        queue.async {
            guard self.result == nil else { return }
            self.result = result
            self.waiter?.resume(with: result)
            self.waiter = nil
        }
    }

    func stop() {
        queue.async {
            self.listener?.stateUpdateHandler = nil
            self.listener?.cancel()
        }
    }

    private func listen(on port: UInt16) async throws {
        let settings = NWParameters.tcp
        settings.requiredLocalEndpoint = .hostPort(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let listener = try NWListener(using: settings)
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: queue)
            read(connection, Data())
        }
        try await withCheckedThrowingContinuation { (ready: CheckedContinuation<Void, Error>) in
            queue.async {
                self.ready = ready
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        self.listener = listener
                        self.address = "127.0.0.1:\(port)"
                        self.ready?.resume()
                        self.ready = nil
                    case .failed(let error), .waiting(let error):
                        listener.cancel()
                        if self.ready == nil {
                            // iOS may close it while the app is in the background.
                            self.finish(.failure(ChatGPTProblem.other("sign_in_interrupted")))
                        }
                        self.ready?.resume(throwing: error)
                        self.ready = nil
                    default: break
                    }
                }
                listener.start(queue: self.queue)
            }
        }
    }

    private func read(_ connection: NWConnection, _ before: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) {
            [weak self] data, _, isDone, error in
            guard let self else { return connection.cancel() }
            let all = before + (data ?? Data())
            if all.range(of: Data("\r\n\r\n".utf8)) != nil {
                answer(connection, String(decoding: all, as: UTF8.self))
            } else if isDone || error != nil || all.count > 65536 {
                connection.cancel()
            } else {
                read(connection, all)
            }
        }
    }

    private func answer(_ connection: NWConnection, _ request: String) {
        guard result == nil, let values = values(request) else {
            return send(connection, "HTTP/1.1 404 Not Found")
        }
        guard values["state"] == state else { return send(connection, "HTTP/1.1 400 Bad Request") }
        send(connection, "HTTP/1.1 302 Found\r\nLocation: \(Self.scheme)://done")
        finish(.success(values))
    }

    /// The fields of a request to the right place, unless one is there twice.
    private func values(_ request: String) -> [String: String]? {
        let lines = request.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        let host = lines.first { $0.lowercased().hasPrefix("host:") }
        guard first.count == 3, first[0] == "GET", first[1].hasPrefix("/"),
            host?.dropFirst(5).trimmingCharacters(in: .whitespaces) == address,
            let url = URLComponents(string: "http://\(address)\(first[1])"), url.path == Self.path
        else { return nil }
        var values: [String: String] = [:]
        for item in url.queryItems ?? [] {
            guard values.updateValue(item.value ?? "", forKey: item.name) == nil else { return nil }
        }
        return values
    }

    private func send(_ connection: NWConnection, _ head: String) {
        let text =
            head + "\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer"
            + "\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(
            content: Data(text.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
