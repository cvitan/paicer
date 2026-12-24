import Foundation

/// One part of a conversation, as JSON exactly as OpenAI wrote it.
struct Item: Codable, Equatable {
    let json: String
}

struct Question {
    let instructions: String
    let items: [Item]
    /// A JSON list.
    let tools: String
    /// The athlete doesn't know about it, so a problem must not show anywhere.
    var isAhead = false
}

enum AnswerEvent: Equatable {
    case text(String)
    /// A piece of what goes into a tool that takes plain text.
    case toolText(name: String, String)
    /// OpenAI did not answer, so the same question goes out again.
    case retrying
    /// Comes last, and only when the answer is complete.
    case finished([Item], outputTokens: Int?)
}

@MainActor
protocol Answering: AnyObject {
    func ask(_ question: Question) -> AsyncThrowingStream<AnswerEvent, Error>
}

/// Asks with the athlete's own ChatGPT plan:
/// https://developers.openai.com/siwc/token-sharing-open-source/models-and-inference
@MainActor
final class OpenAI: Answering {
    private static let address = "https://api.openai.com/v1"

    private let connection: Connection
    private let web: Web
    private let pause: (Double) async throws -> Void
    private var model: String?

    init(
        connection: Connection, network: URLSession,
        pause: @escaping (Double) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.connection = connection
        self.web = Web(session: network)
        self.pause = pause
    }

    func ask(_ question: Question) -> AsyncThrowingStream<AnswerEvent, Error> {
        AsyncThrowingStream { stream in
            let work = Task {
                do {
                    try await answer(question, into: stream)
                    stream.finish()
                } catch {
                    // The next question looks for a model again, in case that was it.
                    model = nil
                    if let problem = error as? ChatGPTProblem, !question.isAhead {
                        connection.refused(problem)
                    }
                    stream.finish(throwing: error)
                }
            }
            stream.onTermination = { _ in work.cancel() }
        }
    }

    private typealias Stream = AsyncThrowingStream<AnswerEvent, Error>.Continuation

    private func answer(_ question: Question, into stream: Stream) async throws {
        var access = try await connection.access()
        var pauses = [2.0, 4, 8], mayRenew = true
        while true {
            do {
                return try await once(question, access, into: stream)
            } catch Refused.access {
                guard mayRenew else { throw ChatGPTProblem.notConnected }
                mayRenew = false
                stream.yield(.retrying)
                access = try await connection.renew(after: access)
            } catch Refused.busyBeforeAnswering {
                guard !pauses.isEmpty else { throw ChatGPTProblem.busy }
                stream.yield(.retrying)
                try await pause(pauses.removeFirst())
                access = try await connection.access()
            }
        }
    }

    /// What is worth another try.
    private enum Refused: Error { case access, busyBeforeAnswering }

    private func once(_ question: Question, _ access: String, into stream: Stream) async throws {
        let model = try await chosenModel(access)
        var request = URLRequest(url: URL(string: "\(Self.address)/responses")!)
        request.httpMethod = "POST"
        // Counts from the last thing that arrived.
        request.timeoutInterval = 300
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try Self.body(question, model: model)
        try await Self.read(request, web.session, into: stream)
    }

    private static func body(_ question: Question, model: String) throws -> Data {
        let object = { (json: String) in try JSONSerialization.jsonObject(with: Data(json.utf8)) }
        // OpenAI refuses many other settings here.
        return try JSONSerialization.data(withJSONObject: [
            "model": model, "instructions": question.instructions,
            "input": question.items.map { try object($0.json) }, "tools": object(question.tools),
            "parallel_tool_calls": false, "include": ["reasoning.encrypted_content"],
            "store": false, "stream": true,
        ])
    }

    /// The first one OpenAI lists for this account.
    private func chosenModel(_ access: String) async throws -> String {
        if let model { return model }
        struct List: Decodable {
            struct Model: Decodable { let slug: String; let visibility: String? }
            let models: [Model]
        }
        var request = URLRequest(url: URL(string: "\(Self.address)/models")!, timeoutInterval: 30)
        request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
        let answer = try await web.send(request)
        guard answer.status == 200 else { throw Self.refusal(answer.status, answer.body) }
        let list = try? JSONDecoder().decode(List.self, from: answer.body)
        guard let first = list?.models.first(where: { $0.visibility == "list" }) else {
            throw ChatGPTProblem.other("no_model")
        }
        model = first.slug
        return first.slug
    }

    // MARK: - Reading, away from the main thread

    private nonisolated static func read(
        _ request: URLRequest, _ session: URLSession, into stream: Stream
    ) async throws {
        let bytes: URLSession.AsyncBytes, response: URLResponse
        do { (bytes, response) = try await session.bytes(for: request) } catch {
            throw Web.problem(error)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        var lines = EventLines(), reader = AnswerReader(), body = Data(), hasAnswered = false
        do {
            for try await byte in bytes {
                guard status == 200 else {
                    body.append(byte)
                    if body.count > 100_000 { break }
                    continue
                }
                guard let event = lines.add(byte), let found = try reader.read(event) else { continue }
                stream.yield(found)
                hasAnswered = true
                if case .finished = found { return }
            }
            guard status == 200 else { throw refusal(status, body) }
            if let event = lines.end(), let found = try reader.read(event) {
                stream.yield(found)
                if case .finished = found { return }
            }
            throw ChatGPTProblem.interrupted
        } catch ChatGPTProblem.busy where !hasAnswered {
            throw Refused.busyBeforeAnswering
        } catch let error as URLError {
            throw error.code == .cancelled ? CancellationError() : ChatGPTProblem.interrupted
        }
    }

    private nonisolated static func refusal(_ status: Int, _ body: Data) -> Error {
        if status == 401 { return Refused.access }
        let found = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        let code = (found?["error"] as? [String: Any])?["code"] as? String
        let problem = code.map(ChatGPTProblem.init) ?? .other("unknown")
        if problem == .other("unknown") {
            return status >= 500 ? Refused.busyBeforeAnswering : ChatGPTProblem.other("status_\(status)")
        }
        return problem == .busy ? Refused.busyBeforeAnswering : problem
    }
}

/// Puts the bytes of a stream together to events. Text can be cut anywhere, so
/// it is only read when a line is complete.
struct EventLines {
    private var line: [UInt8] = []
    private var event: [UInt8] = []

    /// The data of an event, once the empty line after it arrives.
    mutating func add(_ byte: UInt8) -> Data? {
        guard byte == UInt8(ascii: "\n") else {
            line.append(byte)
            return nil
        }
        if line.last == UInt8(ascii: "\r") { line.removeLast() }
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty { return take() }
        let start = Array("data:".utf8)
        if line.starts(with: start) {
            if !event.isEmpty { event.append(UInt8(ascii: "\n")) }
            event += line.dropFirst(start.count)
        }
        return nil
    }

    /// What is left when the stream ends without an empty line.
    mutating func end() -> Data? {
        _ = add(UInt8(ascii: "\n"))
        return take()
    }

    private mutating func take() -> Data? {
        defer { event.removeAll(keepingCapacity: true) }
        return event.isEmpty ? nil : Data(event)
    }
}

/// Turns the events of one answer into what the app needs from them.
struct AnswerReader {
    private var items: [Item] = []
    /// The tools that are being written to, by their place in the answer.
    private var tools: [Int: String] = [:]

    mutating func read(_ event: Data) throws -> AnswerEvent? {
        guard let event = try? JSONSerialization.jsonObject(with: event) as? [String: Any],
            let type = event["type"] as? String
        else { return nil }
        let place = event["output_index"] as? Int ?? 0
        let item = event["item"] as? [String: Any]
        switch type {
        case "response.output_text.delta":
            return (event["delta"] as? String).map { .text($0) }
        case "response.output_item.added":
            if item?["type"] as? String == "custom_tool_call" {
                tools[place] = item?["name"] as? String
            }
        case "response.custom_tool_call_input.delta":
            guard let name = tools[place], let text = event["delta"] as? String else { return nil }
            return .toolText(name: name, text)
        case "response.output_item.done":
            guard var item else { return nil }
            // OpenAI does not take this back.
            item["status"] = nil
            let json = try JSONSerialization.data(withJSONObject: item, options: .sortedKeys)
            items.append(Item(json: String(decoding: json, as: UTF8.self)))
        case "response.completed":
            let usage = (event["response"] as? [String: Any])?["usage"] as? [String: Any]
            return .finished(items, outputTokens: usage?["output_tokens"] as? Int)
        case "response.incomplete":
            throw ChatGPTProblem.interrupted
        case "response.failed", "error":
            let holder = event["response"] as? [String: Any] ?? event
            let error = holder["error"] as? [String: Any] ?? holder
            throw ChatGPTProblem(code: error["code"] as? String ?? "")
        default: break
        }
        return nil
    }
}

#if DEBUG
    /// Connects at once, without OpenAI.
    @MainActor @Observable
    final class PretendedConnection: Connection {
        private(set) var state: ConnectionState
        init(isConnected: Bool) { state = isConnected ? .connected : .none }
        func connect() async throws { state = .connected }
        func access() async throws -> String { "" }
        func renew(after refused: String) async throws -> String { "" }
        func disconnect() async -> Bool {
            state = .none
            return true
        }
        func refused(_ problem: ChatGPTProblem) {}
        func reload() {}
    }

    /// Plays answers from files, for tests and for trying the app without ChatGPT.
    @MainActor
    final class RecordedAnswers: Answering {
        private var files: [URL]
        private let isSlow: Bool

        init(folder: URL, isSlow: Bool = false) {
            self.isSlow = isSlow
            let all = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: nil)
            files = (all ?? []).filter { $0.pathExtension == "sse" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }

        /// Everything else is recorded for what the athlete does next.
        private static func isWriting(_ file: URL) -> Bool {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            return text.contains("_call_") && !text.contains("show_outline")
        }

        func ask(_ question: Question) -> AsyncThrowingStream<AnswerEvent, Error> {
            var file = files.first
            if question.isAhead, let next = file, !Self.isWriting(next) { file = nil }
            if file != nil { files.removeFirst() }
            let isSlow = isSlow
            return AsyncThrowingStream { stream in
                Task.detached {
                    do {
                        guard let file else { throw ChatGPTProblem.interrupted }
                        var lines = EventLines(), reader = AnswerReader()
                        for byte in try Data(contentsOf: file) {
                            guard let event = lines.add(byte), let found = try reader.read(event)
                            else { continue }
                            stream.yield(found)
                            if case .finished = found { return stream.finish() }
                            if isSlow { try await Task.sleep(for: .milliseconds(100)) }
                        }
                        throw ChatGPTProblem.interrupted
                    } catch { stream.finish(throwing: error) }
                }
            }
        }
    }
#endif
