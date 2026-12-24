import Network
import XCTest

@testable import Paicer

final class CallbackServerTests: XCTestCase {
    /// Sends plain text to the server and returns the first line of its answer.
    private func ask(_ port: UInt16, _ request: String) async throws -> String {
        let connection = NWConnection(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        connection.start(queue: .global())
        defer { connection.cancel() }
        connection.send(content: Data(request.utf8), completion: .idempotent)
        return try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
                if let error { return done.resume(throwing: error) }
                let text = String(decoding: data ?? Data(), as: UTF8.self)
                done.resume(returning: text.components(separatedBy: "\r\n").first ?? "")
            }
        }
    }

    private func get(_ path: String, _ port: UInt16, host: String? = nil) -> String {
        "GET \(path) HTTP/1.1\r\nHost: \(host ?? "127.0.0.1:\(port)")\r\n\r\n"
    }

    func testOnlyTheRightRequestEndsTheSignIn() async throws {
        let server = CallbackServer(state: "right")
        let port = try await server.start()
        defer { server.stop() }
        let good = "/auth/callback?code=abc%2B1&state=right"
        for bad in [
            get("/other?code=abc&state=right", port),
            get("/auth/callback?code=abc&state=wrong", port),
            get("/auth/callback?code=abc", port),
            get("/auth/callback?code=abc&state=right&state=right", port),
            get("/auth/callback?code=abc&code=def&state=right", port),
            get(good, port, host: "example.com"),
            get(good, port, host: "localhost:\(port)"),
            get(good, port).replacingOccurrences(of: "GET", with: "POST"),
            "nonsense\r\n\r\n",
        ] {
            let answer = try await ask(port, bad)
            XCTAssertTrue(answer.hasPrefix("HTTP/1.1 40"), "\(answer) for \(bad)")
        }
        // The first part alone, as a slow connection sends it.
        let answer = try await ask(port, get(good, port))
        XCTAssertEqual(answer, "HTTP/1.1 302 Found")
        let values = try await server.wait()
        XCTAssertEqual(values, ["code": "abc+1", "state": "right"])
    }

    func testATakenPortMovesOn() async throws {
        let one = CallbackServer(state: "a"), two = CallbackServer(state: "b")
        let first = try await one.start()
        defer { one.stop() }
        let second = try await two.start()
        defer { two.stop() }
        XCTAssertNotEqual(first, second)
    }

    func testClosingThePageEndsTheWait() async throws {
        let server = CallbackServer(state: "a")
        _ = try await server.start()
        defer { server.stop() }
        server.finish(.failure(CancellationError()))
        do {
            _ = try await server.wait()
            XCTFail("nothing was thrown")
        } catch { XCTAssertTrue(error is CancellationError) }
    }
}
