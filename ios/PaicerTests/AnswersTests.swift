import XCTest

@testable import Paicer

@MainActor
final class AnswersTests: XCTestCase {
    private final class Connected: Connection {
        var state = ConnectionState.connected
        var tokens = ["access-1", "access-2"]
        var problem: ChatGPTProblem?
        var renewals = 0
        func connect() async throws {}
        func access() async throws -> String {
            if let problem { throw problem }
            return tokens[0]
        }
        func renew(after refused: String) async throws -> String {
            renewals += 1
            tokens.removeFirst()
            return tokens[0]
        }
        func disconnect() async -> Bool { true }
        func reload() {}
        var refusals: [ChatGPTProblem] = []
        func refused(_ problem: ChatGPTProblem) { refusals.append(problem) }
    }

    private let responses = "https://api.openai.com/v1/responses"
    private let models = "https://api.openai.com/v1/models"
    private let question = Question(
        instructions: "Be Coach.",
        items: [Item(json: #"{"type":"message","role":"user","content":"Hi 🏃"}"#)],
        tools: #"[{"type":"namespace","name":"paicer","tools":[]}]"#)
    private var connection: Connected!
    private var openAI: OpenAI!
    private var pauses: [Double] = []

    override func setUp() async throws {
        let network = FakeOpenAI.start()
        connection = Connected()
        pauses = []
        openAI = OpenAI(connection: connection, network: network) { [unowned self] in
            pauses.append($0)
        }
        FakeOpenAI.answer(
            models,
            .json([
                "models": [
                    ["slug": "hidden", "visibility": "hide"], ["slug": "first", "visibility": "list"],
                    ["slug": "second", "visibility": "list"],
                ]
            ]))
    }

    private func answer(_ text: String, status: Int = 200) -> FakeOpenAI.Answer {
        .init(status: status, body: Data(text.utf8), headers: ["Content-Type": "text/event-stream"])
    }

    private func ask() async throws -> [AnswerEvent] {
        var events: [AnswerEvent] = []
        for try await event in openAI.ask(question) { events.append(event) }
        return events
    }

    private func object(_ json: String) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? NSDictionary)
    }

    /// Text that arrives in pieces, put together.
    private func text(_ events: [AnswerEvent]) -> String {
        events.map { if case .text(let piece) = $0 { piece } else { "" } }.joined()
    }

    // MARK: - Reading

    func testTextArrivesInPiecesAndThenItsItem() async throws {
        let said = "What do you want to train for? Café 🏃🏽‍♀️"
        FakeOpenAI.answer(responses, answer(MadeUpAnswer.stream([MadeUpAnswer.message(said)])))
        let events = try await ask()
        XCTAssertEqual(text(events), said)
        XCTAssertGreaterThan(events.count, 3)
        guard case .finished(let items, _) = events.last else { return XCTFail("not finished") }
        var want = MadeUpAnswer.message(said)
        want["status"] = nil
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(try object(items[0].json), want as NSDictionary)
    }

    func testAPlanArrivesWhileItIsWritten() async throws {
        let yaml = "phases:\n  - phase: 1\n    weeks:\n      - week: 1 # naïve “quote”\n"
        FakeOpenAI.answer(
            responses,
            answer(
                MadeUpAnswer.stream([
                    MadeUpAnswer.message("Writing."), MadeUpAnswer.writing("write_draft", yaml),
                ])))
        let events = try await ask()
        var written = ""
        for case .toolText(let name, let piece) in events {
            XCTAssertEqual(name, "write_draft")
            written += piece
        }
        XCTAssertEqual(written, yaml)
        XCTAssertEqual(text(events), "Writing.")
    }

    func testArgumentsOfOtherToolsAreNotText() async throws {
        let call = MadeUpAnswer.call("read_guide", ["name": "plan-authoring.md"])
        FakeOpenAI.answer(responses, answer(MadeUpAnswer.stream([call])))
        let events = try await ask()
        XCTAssertEqual(events.count, 1)
        guard case .finished = events[0] else { return XCTFail("not finished") }
    }

    func testAnyLineEndingAndAnySplitGiveTheSame() throws {
        let said = "Café 🏃🏽‍♀️ – läuft"
        let plain = MadeUpAnswer.stream([MadeUpAnswer.message(said)])
        func read(_ text: String) throws -> [AnswerEvent] {
            var lines = EventLines(), reader = AnswerReader(), out: [AnswerEvent] = []
            for byte in Array(text.utf8) {
                if let event = lines.add(byte), let found = try reader.read(event) { out.append(found) }
            }
            if let event = lines.end(), let found = try reader.read(event) { out.append(found) }
            return out
        }
        let want = try read(plain)
        XCTAssertEqual(text(want), said)
        XCTAssertEqual(try read(plain.replacingOccurrences(of: "\n", with: "\r\n")), want)
        XCTAssertEqual(try read(": keep-alive\n\n" + plain + "data: [DONE]\n\n"), want)
        XCTAssertEqual(try read(plain.replacingOccurrences(of: "data: ", with: "data:")), want)
        XCTAssertEqual(try read(String(plain.dropLast(2))), want)
    }

    // MARK: - Asking

    func testARequestHasExactlyWhatOpenAIAccepts() async throws {
        FakeOpenAI.answer(responses, answer(MadeUpAnswer.stream([MadeUpAnswer.message("Hi")])))
        _ = try await ask()
        _ = try await ask()
        XCTAssertEqual(FakeOpenAI.requests(models).count, 1)
        let request = FakeOpenAI.requests(responses)[0]
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["Authorization"], "Bearer access-1")
        let want: NSDictionary = [
            "model": "first", "instructions": "Be Coach.",
            "input": [["type": "message", "role": "user", "content": "Hi 🏃"]],
            "tools": [["type": "namespace", "name": "paicer", "tools": [Any]()] as [String: Any]],
            "store": false, "stream": true, "parallel_tool_calls": false,
            "include": ["reasoning.encrypted_content"],
        ]
        XCTAssertEqual(try object(String(decoding: request.body, as: UTF8.self)), want)
    }

    // MARK: - Problems

    private func failed(_ code: String, type: String = "response.failed") -> String {
        let error = ["code": code, "message": "Secret details"]
        return MadeUpAnswer.event(
            type == "error"
                ? ["type": type, "code": code, "message": "Secret details"]
                : ["type": type, "response": ["status": "failed", "error": error]])
    }

    func testProblemsBeforeTheAnswer() async throws {
        for (code, status, want) in [
            ("subscription_sharing_usage_limit_exceeded", 429, ChatGPTProblem.usageLimit),
            ("subscription_sharing_user_not_eligible", 403, .notEligible),
            ("chatpass_v2_scope_not_authorized", 403, .planNotAllowed),
            ("subscription_sharing_unsupported_capability", 400,
                .other("subscription_sharing_unsupported_capability")),
            ("Not a code!", 400, .other("status_400")),
        ] {
            FakeOpenAI.answer(
                responses, .json(["error": ["code": code, "message": "Secret"]], status: status))
            let before = FakeOpenAI.requests(responses).count
            await assertThrows(want) { try await ask() }
            XCTAssertEqual(FakeOpenAI.requests(responses).count, before + 1, code)
        }
        XCTAssertTrue(connection.refusals.contains(.planNotAllowed), "the sign-in has to know")
        FakeOpenAI.answer(responses, .json(["detail": "Forbidden"], status: 403))
        await assertThrows(ChatGPTProblem.other("status_403")) { try await ask() }
        XCTAssertEqual(pauses, [])
    }

    func testProblemsInTheMiddleOfAnAnswer() async throws {
        let start = MadeUpAnswer.stream([MadeUpAnswer.message("Hello there")], until: 9)
        for (end, want) in [
            (failed("subscription_sharing_usage_limit_exceeded"), ChatGPTProblem.usageLimit),
            (failed("subscription_sharing_usage_limit_exceeded", type: "error"), .usageLimit),
            (failed("subscription_sharing_usage_unavailable"), .busy),
            (failed("server_error"), .other("server_error")),
            (MadeUpAnswer.event(["type": "response.incomplete", "response": [:]]), .interrupted),
            ("", .interrupted),
        ] {
            FakeOpenAI.answer(responses, answer(start + end))
            var heard = ""
            await assertThrows(want) {
                for try await case .text(let piece) in openAI.ask(question) { heard += piece }
            }
            XCTAssertEqual(heard, "Hello the")
        }
        XCTAssertEqual(pauses, [], "what was already shown must not be asked again")
    }

    /// What OpenAI really sent on 24 December 2026. Its documentation shows the code outside `error`.
    func testTheRealAnswerWhenThePlansLimitIsReached() async throws {
        let events: [[String: Any]] = [
            ["type": "response.created", "sequence_number": 0, "response": ["status": "in_progress"]],
            ["type": "response.in_progress", "sequence_number": 1, "response": ["status": "in_progress"]],
            ["type": "response.metadata", "sequence_number": 2, "response_id": "x", "metadata": [:]],
            [
                "type": "error", "sequence_number": 3,
                "error": [
                    "message": "The ChatGPT user has reached their Subscription Sharing usage limit.",
                    "type": "invalid_request_error", "param": NSNull(),
                    "code": "subscription_sharing_usage_limit_exceeded",
                ],
            ],
        ]
        FakeOpenAI.answer(responses, answer(events.map(MadeUpAnswer.event).joined()))
        await assertThrows(ChatGPTProblem.usageLimit) { try await ask() }
    }

    func testALostConnection() async throws {
        var cut = answer(MadeUpAnswer.stream([MadeUpAnswer.message("Hello there")], until: 9))
        for code in [URLError.networkConnectionLost, .timedOut, .notConnectedToInternet] {
            cut.cutOff = URLError(code)
            FakeOpenAI.answer(responses, cut)
            await assertThrows(ChatGPTProblem.interrupted) { try await ask() }
        }
        FakeOpenAI.answer(responses, .failed(.notConnectedToInternet))
        await assertThrows(ChatGPTProblem.noInternet) { try await ask() }
    }

    func testABusyServiceIsAskedAgain() async throws {
        let good = answer(MadeUpAnswer.stream([MadeUpAnswer.message("Hi")]))
        FakeOpenAI.answer(
            responses, answer("", status: 503), answer("<html>", status: 520),
            answer(failed("subscription_sharing_user_unavailable")), good)
        let events = try await ask()
        XCTAssertEqual(text(events), "Hi")
        XCTAssertEqual(events.filter { $0 == .retrying }.count, 3)
        XCTAssertEqual(pauses, [2, 4, 8])

        FakeOpenAI.answer(responses, answer("", status: 503))
        await assertThrows(ChatGPTProblem.busy) { try await ask() }
        XCTAssertEqual(pauses, [2, 4, 8, 2, 4, 8])
    }

    func testARefusedAccessIsRenewedOnce() async throws {
        let good = answer(MadeUpAnswer.stream([MadeUpAnswer.message("Hi")]))
        FakeOpenAI.answer(responses, .json([:], status: 401), good)
        let events = try await ask()
        XCTAssertEqual(text(events), "Hi")
        XCTAssertEqual(FakeOpenAI.requests(responses)[1].headers["Authorization"], "Bearer access-2")

        connection.tokens = ["access-3", "access-4"]
        connection.renewals = 0
        FakeOpenAI.answer(responses, .json([:], status: 401))
        await assertThrows(ChatGPTProblem.notConnected) { try await ask() }
        XCTAssertEqual(connection.renewals, 1)
        XCTAssertEqual(connection.refusals, [.notConnected])
    }

    func testProblemsWithTheSignInAndTheModels() async throws {
        connection.problem = .planNotAllowed
        await assertThrows(ChatGPTProblem.planNotAllowed) { try await ask() }
        connection.problem = nil
        FakeOpenAI.answer(models, .json(["models": [["slug": "a", "visibility": "hide"]]]))
        await assertThrows(ChatGPTProblem.other("no_model")) { try await ask() }
        XCTAssertTrue(FakeOpenAI.requests(responses).isEmpty)
    }

    func testStoppingEndsTheRequest() async throws {
        FakeOpenAI.answer(responses, answer("", status: 503))
        let started = expectation(description: "waiting")
        openAI = OpenAI(connection: connection, network: FakeOpenAI.session()) { _ in
            started.fulfill()
            try await Task.sleep(for: .seconds(60))
        }
        let work = Task { try await ask() }
        await fulfillment(of: [started], timeout: 10)
        work.cancel()
        let result = await work.result
        if case .success(let events) = result { XCTAssertEqual(events, [.retrying]) }
        XCTAssertEqual(FakeOpenAI.requests(responses).count, 1)
    }

    func testAProblemWhileWritingAheadLeavesTheSignInAlone() async throws {
        let body = #"{"error":{"code":"chatpass_v2_scope_not_authorized"}}"#
        FakeOpenAI.answer(responses, answer(body, status: 403))
        var ahead = question
        ahead.isAhead = true
        await assertThrows(ChatGPTProblem.planNotAllowed) {
            for try await _ in openAI.ask(ahead) {}
        }
        XCTAssertEqual(connection.refusals, [], "another screen would show before the tap")
    }

    func testRecordedAnswersKeepAMessageForLater() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let items = [
            MadeUpAnswer.writing("write_draft", "plan"), MadeUpAnswer.message("Please tap."),
        ]
        for (index, item) in items.enumerated() {
            try Data(MadeUpAnswer.stream([item]).utf8).write(to: folder.appending(path: "\(index).sse"))
        }
        let recorded = RecordedAnswers(folder: folder)
        var ahead = question
        ahead.isAhead = true
        for try await _ in recorded.ask(ahead) {}
        await assertThrows(ChatGPTProblem.interrupted) { for try await _ in recorded.ask(ahead) {} }
        var events: [AnswerEvent] = []
        for try await event in recorded.ask(question) { events.append(event) }
        XCTAssertEqual(text(events), "Please tap.")
    }

    func testRecordedAnswersComeInOrder() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for (name, said) in [("01.sse", "One"), ("02.sse", "Two")] {
            try Data(MadeUpAnswer.stream([MadeUpAnswer.message(said)]).utf8)
                .write(to: folder.appending(path: name))
        }
        let recorded = RecordedAnswers(folder: folder)
        for want in ["One", "Two"] {
            var events: [AnswerEvent] = []
            for try await event in recorded.ask(question) { events.append(event) }
            XCTAssertEqual(text(events), want)
        }
        await assertThrows(ChatGPTProblem.interrupted) {
            for try await _ in recorded.ask(question) {}
        }
    }
}
