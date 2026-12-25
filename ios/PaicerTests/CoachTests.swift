import PaicerCore
import XCTest

@testable import Paicer

/// Plays the other side of a conversation.
@MainActor
final class Script: Answering {
    enum Reply {
        case items([[String: Any]])
        /// Stops after so many characters of its text.
        case cutOff([String: Any], after: Int)
        case fails(ChatGPTProblem)
        /// Goes silent after so many characters, until it is stopped.
        case waits([String: Any], after: Int)
        /// Goes silent after so many characters, until the gate opens.
        case opens([String: Any], after: Int, Gate)

        static func says(_ text: String) -> Reply { .items([MadeUpAnswer.message(text)]) }
        static func calls(_ call: [String: Any]) -> Reply { .items([call]) }
    }

    var replies: [Reply]
    private(set) var questions: [Question] = []
    /// Comes when there are no more replies.
    var last: Reply?
    /// What comes while the athlete still reads the outline. Without any, writing ahead fails.
    var ahead: [Reply] = []
    private(set) var aheadQuestions: [Question] = []
    /// An answer was still open when nobody listened any more.
    private(set) var wasStopped = false

    init(_ replies: Reply...) { self.replies = replies }

    func ask(_ question: Question) -> AsyncThrowingStream<AnswerEvent, Error> {
        let reply: Reply
        if question.isAhead {
            aheadQuestions.append(question)
            reply = ahead.isEmpty ? .fails(.usageLimit) : ahead.removeFirst()
        } else {
            questions.append(question)
            reply = replies.isEmpty ? last ?? .fails(.other("no_reply")) : replies.removeFirst()
        }
        return AsyncThrowingStream { stream in
            do {
                let text: String
                var isOpen = false, rest: String?, gate: Gate?
                switch reply {
                case .items(let items): text = MadeUpAnswer.stream(items)
                case .cutOff(let item, let count): text = MadeUpAnswer.stream([item], until: count)
                case .waits(let item, let count):
                    text = MadeUpAnswer.stream([item], until: count)
                    isOpen = true
                case .opens(let item, let count, let closed):
                    text = MadeUpAnswer.stream([item], until: count)
                    // The pieces are the same, so the rest starts where this ended.
                    rest = String(MadeUpAnswer.stream([item]).dropFirst(text.count))
                    gate = closed
                    isOpen = true
                case .fails(let problem): throw problem
                }
                var lines = EventLines(), reader = AnswerReader()
                func play(_ text: String) throws -> Bool {
                    for byte in text.utf8 {
                        guard let event = lines.add(byte), let found = try reader.read(event) else {
                            continue
                        }
                        stream.yield(found)
                        if case .finished = found {
                            stream.finish()
                            return true
                        }
                    }
                    return false
                }
                if try play(text) { return }
                if isOpen {
                    stream.onTermination = { [weak self] reason in
                        guard case .cancelled = reason else { return }
                        // A cancelled answer can end on any thread.
                        Task { @MainActor in self?.wasStopped = true }
                    }
                }
                if let rest { gate?.then = { _ = try? play(rest) } }
                if !isOpen { throw ChatGPTProblem.interrupted }
            } catch { stream.finish(throwing: error) }
        }
    }

    /// The items of a question, as objects.
    func items(_ index: Int) throws -> [[String: Any]] { try items(of: questions[index]) }
    func items(of question: Question) throws -> [[String: Any]] {
        try question.items.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.json.utf8)) as? [String: Any])
        }
    }
    /// What the app answered to the last tool, or wrote itself, before a question.
    func lastItem(_ index: Int) throws -> String {
        let item = try XCTUnwrap(try items(index).last)
        return item["output"] as? String ?? item["content"] as? String ?? ""
    }
    func tools(_ index: Int) throws -> [String] { try tools(of: questions[index]) }
    func tools(of question: Question) throws -> [String] {
        let list = try JSONSerialization.jsonObject(with: Data(question.tools.utf8))
        let space = try XCTUnwrap((list as? [[String: Any]])?.first)
        XCTAssertEqual(space["type"] as? String, "namespace")
        return try XCTUnwrap(space["tools"] as? [[String: Any]]).map { $0["name"] as? String ?? "" }
    }
}

/// Holds back the rest of an answer.
@MainActor
final class Gate {
    var then: (() -> Void)?
    func open() { then?() }
}

@MainActor
final class CoachTests: XCTestCase {
    private var root: URL!
    private var plans: PlanStore!
    private var yaml = ""

    override func setUp() async throws {
        root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let documents = root.appending(path: "Documents")
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        plans = PlanStore(
            documents: documents, support: root.appending(path: "Support"),
            settings: UserDefaults(suiteName: root.lastPathComponent)!, today: { "2026-12-24" })
        yaml = try savedPlan("example first-5k")
    }

    override func tearDown() async throws { try FileManager.default.removeItem(at: root) }

    private var store: ConversationStore {
        ConversationStore(folder: root.appending(path: "Support/Coach"))
    }

    private func coach(_ script: Script) -> Coach {
        Coach(answers: script, conversations: store, plans: plans, today: { "2026-12-24" })
    }

    private func wait(_ coach: Coach, line: UInt = #line) async {
        for _ in 0..<2000 {
            if coach.activity == .waiting { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("still \(coach.activity)", line: line)
    }

    private func send(_ text: String, to coach: Coach) async {
        coach.send(text)
        await wait(coach)
    }

    /// Taps once writing ahead came to an end.
    private func build(_ coach: Coach) async {
        await coach.work?.value
        coach.build()
        await wait(coach)
    }

    private let outline = Outline(
        title: "First 5K", when: "8 weeks", days: ["Tue: run", "Sun: longer run"],
        progression: "From 1 to 12 minutes")
    private var showOutline: [String: Any] {
        MadeUpAnswer.call(
            "show_outline",
            [
                "title": "First 5K", "when": "8 weeks", "days": ["Tue: run", "Sun: longer run"],
                "progression": "From 1 to 12 minutes",
            ], id: "outline")
    }

    /// Characters up to and including `end`.
    private func until(_ end: String) -> Int {
        yaml.distance(from: yaml.startIndex, to: yaml.range(of: end)!.upperBound)
    }

    // MARK: - Asking and agreeing

    func testAPlanFromTheFirstQuestionToTheEnd() async throws {
        let old = yaml.replacingOccurrences(of: "First 5K", with: "Old one")
        let url = root.appending(path: "old.yaml")
        try Data(old.utf8).write(to: url)
        try plans.use(plans.candidate(at: url))

        let script = Script(
            .says("When?"),
            .calls(MadeUpAnswer.call("read_guide", ["name": "references/plan-authoring.md"], id: "a")),
            .calls(MadeUpAnswer.call("search_exercises", ["term": "goblet"], id: "b")),
            .items([MadeUpAnswer.message("Here it is."), showOutline]),
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "c")),
            .calls(MadeUpAnswer.call("finish_plan", id: "d")))
        let coach = coach(script)
        XCTAssertEqual(coach.messages, [])
        XCTAssertEqual(store.unfinished(), nil)

        await send("A first 5K", to: coach)
        XCTAssertEqual(coach.messages.map(\.text), ["A first 5K", "When?"])
        XCTAssertEqual(coach.messages.map(\.isCoach), [false, true])
        XCTAssertNil(coach.outline)

        await send("In spring", to: coach)
        XCTAssertEqual(coach.outline, outline)
        XCTAssertFalse(coach.isBuilding)
        XCTAssertEqual(coach.weeks, [])
        XCTAssertEqual(script.questions.count, 4)
        XCTAssertTrue(try script.lastItem(2).contains("# Plan Authoring"))
        XCTAssertTrue(try script.lastItem(3).contains("goblet_squat"))

        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertNil(coach.problem)
        XCTAssertEqual(coach.weeks.map(\.week), Array(1...8))
        XCTAssertEqual(coach.weeks[0].workouts, 3)
        XCTAssertEqual(script.questions.count, 6, "nothing is asked after the plan is saved")
        XCTAssertTrue(try script.lastItem(4).contains("tapped Build this plan"))
        XCTAssertTrue(try script.lastItem(5).contains(#""valid":true"#))

        XCTAssertEqual(plans.plan?.name, "First 5K")
        let folder = root.appending(path: "Documents")
        XCTAssertEqual(
            try String(contentsOf: folder.appending(path: "Plan.yaml"), encoding: .utf8), yaml)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(
                atPath: folder.appending(path: "Old plans").path), ["Old one 2026-12-24.yaml"])
        XCTAssertNil(store.unfinished())
    }

    /// ChatGPT's real answers from 24 December 2026, with a made-up athlete.
    private var recording: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Answers/10k")
    }

    func testARealConversation() async throws {
        let coach = Coach(
            answers: RecordedAnswers(folder: recording), conversations: store, plans: plans,
            today: { "2026-12-24" })
        await send("I want to run a 10K and get stronger", to: coach)
        XCTAssertTrue(coach.messages.last?.text.contains("race date") == true)
        await send("Sunday February 28 2027", to: coach)
        await send("Sub 60", to: coach)
        XCTAssertNil(coach.problem)
        XCTAssertEqual(coach.outline?.days.count, 4)
        XCTAssertNil(plans.plan)

        await build(coach)
        XCTAssertNil(coach.problem)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(coach.weeks.map(\.week), Array(1...9))
        XCTAssertEqual(plans.plan?.name, "Sub-60 10K and dumbbell strength")
        XCTAssertEqual(plans.plan?.weeks.count, 9)

        let times = coach.times
        XCTAssertEqual(times.requests.count, 12)
        XCTAssertEqual(times.corrections, 4)
        XCTAssertEqual(times.requests[6].tool, "write_draft")
        XCTAssertEqual(times.requests[6].outputTokens, 2821)
        let first = try XCTUnwrap(times.firstWeek), valid = try XCTUnwrap(times.valid)
        XCTAssertLessThan(try XCTUnwrap(times.firstDraft), first)
        XCTAssertLessThan(first, valid)
        XCTAssertFalse(times.report.contains("goblet"), "nothing anyone wrote")
    }

    func testTheWeeksOfARealPlanAppearOneByOne() async throws {
        var draft = "", seen: [Int] = []
        let file = recording.appending(path: "11.sse")
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            guard line.contains(#""type": "response.custom_tool_call_input.delta""#) else { continue }
            let event = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8))
            let piece = try XCTUnwrap((event as? [String: Any])?["delta"] as? String)
            draft += piece
            guard piece.contains("\n") else { continue }
            let count = try weeks(in: draft, complete: false)
            if count != seen.last { seen.append(count) }
        }
        XCTAssertEqual(seen, Array(0...8), "the ninth is finished when the writing ends")
        XCTAssertEqual(try weeks(in: draft, complete: true), 9)
    }

    private func weeks(in draft: String, complete: Bool) throws -> Int {
        let json = draftedPlan(yaml: draft, complete: complete)
        let answer = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        return (answer?["weeks"] as? [Any])?.count ?? 0
    }

    func testTheInstructionsHoldTheSkillAndNoCommands() async throws {
        let script = Script(.says("Hi"))
        await send("Hello", to: coach(script))
        let text = script.questions[0].instructions
        XCTAssertTrue(text.contains("You are Coach"))
        XCTAssertTrue(text.contains("# Create or edit a Paicer plan"))
        XCTAssertTrue(text.contains("# Working with plans"))
        XCTAssertTrue(text.contains("2026-12-24"))
        XCTAssertFalse(text.contains("compatibility:"))
    }

    /// What Coach is given after the tap.
    private func given(units: String?, strength: Bool?, readFirst: String? = nil) async throws -> String {
        var fields: [String: Any] = ["title": "10K", "days": ["Mon: strength"], "when": "", "progression": ""]
        fields["units"] = units
        fields["hasStrength"] = strength
        let script = Script(
            .calls(MadeUpAnswer.call("read_guide", ["name": readFirst ?? "none.md"], id: "a")),
            .calls(MadeUpAnswer.call("show_outline", fields, id: "b")), .says("Hm."))
        let coach = coach(script)
        await send("A 10K", to: coach)
        await build(coach)
        defer { coach.startOver() }
        return try script.lastItem(2)
    }

    func testTheTapBringsTheGuides() async throws {
        let strength = "<file name=\"strength-coaching.md\">", authoring = "# Plan Authoring"
        let short = "# The short form"
        var text = try await given(units: "imperial", strength: true)
        for part in [short, strength, authoring, "Units: imperial."] {
            XCTAssertTrue(text.contains(part), part)
        }
        text = try await given(units: "metric", strength: false)
        XCTAssertTrue(text.contains("Units: metric."))
        XCTAssertFalse(text.contains(strength))

        text = try await given(units: "metric", strength: true, readFirst: "strength-coaching.md")
        XCTAssertFalse(text.contains(strength), "Coach read it before")
        XCTAssertTrue(text.contains(authoring))

        text = try await given(units: nil, strength: nil)
        XCTAssertFalse(text.contains("Units:"), "an older card doesn't say which")
        XCTAssertTrue(text.contains(authoring))
        XCTAssertTrue(text.contains("read strength-coaching.md"))
    }

    func testAnotherTapDoesNotSendTheGuidesAgain() async throws {
        let script = Script(.calls(showOutline), .says("Hm."), .calls(showOutline), .says("Hm."))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        await send("Two days a week", to: coach)
        await build(coach)
        XCTAssertTrue(try script.lastItem(1).contains("# Plan Authoring"))
        XCTAssertTrue(try script.lastItem(3).contains("tapped Build this plan"))
        XCTAssertFalse(try script.lastItem(3).contains("# Plan Authoring"))
        XCTAssertFalse(try script.lastItem(3).contains("# The short form"))
    }

    func testAStrengthPlanTakesThreeRequests() async throws {
        let lifts = MadeUpAnswer.call(
            "search_exercises", ["terms": ["goblet_squat", "dumbbell_row"]], id: "a")
        let script = Script(
            .calls(showOutline), .calls(lifts),
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertTrue(try script.lastItem(2).contains("# dumbbell_row\ndumbbell_row"))
        XCTAssertEqual(coach.times.requests.map(\.tool), ["search_exercises", "write_draft", "finish_plan"])
    }

    func testNothingIsWrittenBeforeTheTap() async throws {
        let script = Script(
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a")),
            .calls(MadeUpAnswer.writing("add_to_draft", yaml, id: "b")),
            .calls(MadeUpAnswer.call("edit_draft", ["old": "a", "new": "b"], id: "c")),
            .calls(MadeUpAnswer.call("finish_plan", id: "d")),
            .says("Sorry."))
        let coach = coach(script)
        await send("Just write it", to: coach)
        for index in 1...4 { XCTAssertTrue(try script.lastItem(index).hasPrefix("Refused.")) }
        XCTAssertEqual(
            try script.tools(0), ["read_guide", "search_exercises", "show_outline"])
        XCTAssertEqual(coach.weeks, [])
        XCTAssertEqual(store.unfinished()?.draft, "")
        XCTAssertFalse(coach.isDone)
        XCTAssertNil(plans.plan)
        XCTAssertFalse(coach.isBuilding)
    }

    func testATypedYesBuildsNothing() async throws {
        let script = Script(.calls(showOutline), .says("Please tap the button."))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await send("yes, build it", to: coach)
        XCTAssertFalse(coach.isBuilding)
        XCTAssertEqual(coach.outline, outline, "the card is still there")
        XCTAssertFalse(try script.tools(1).contains("write_draft"))
        XCTAssertTrue(try script.lastItem(1).hasPrefix("Not accepted. The athlete wrote: yes, build it"))

        // The card can still be tapped, and says what was accepted.
        script.replies = [.says("Writing…")]
        await build(coach)
        XCTAssertTrue(coach.isBuilding)
        XCTAssertTrue(try script.tools(2).contains("write_draft"))
        XCTAssertTrue(try script.lastItem(2).contains("Sun: longer run"))
    }

    func testWorkStoppedBeforeItStartsAsksNothing() async {
        let script = Script(.says("When?"))
        let coach = coach(script)
        // Without a pause, so the first message's work is cancelled before it runs.
        coach.send("A first 5K")
        coach.stop()
        coach.send("A first 10K")
        await wait(coach)
        XCTAssertEqual(script.questions.count, 1)
        XCTAssertNil(coach.problem)
        XCTAssertEqual(coach.messages.last?.text, "When?")
    }

    func testWorkStoppedBeforeItStartsUsesNoTools() async throws {
        // The app was closed while a tool was running.
        let call = MadeUpAnswer.call("read_guide", ["name": "references/plan-authoring.md"], id: "a")
        var conversation = Conversation()
        conversation.messages = [Message(id: UUID(), isCoach: false, text: "A first 5K")]
        conversation.items = [.text("A first 5K", from: "user"), Item(call)]
        try store.save(conversation)
        let script = Script(.says("When?"))
        let coach = coach(script)
        coach.carryOn()
        coach.stop()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(coach.activity, .waiting)
        XCTAssertEqual(script.questions.count, 0)
    }

    func testTypingAfterTheTapNeedsANewTap() async throws {
        let script = Script(
            .calls(showOutline), .fails(.busy), .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a")),
            .says("All right."))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertTrue(coach.isBuilding)
        await send("Wait, three days a week", to: coach)
        XCTAssertFalse(coach.isBuilding)
        XCTAssertFalse(try script.tools(2).contains("write_draft"))
        XCTAssertTrue(try script.lastItem(3).hasPrefix("Refused."))
        XCTAssertEqual(coach.weeks, [])
    }

    func testWithoutACardThereIsNothingToBuild() async throws {
        let script = Script(.says("When?"))
        let coach = coach(script)
        coach.build()
        XCTAssertEqual(coach.activity, .waiting)
        await send("A first 5K", to: coach)
        coach.build()
        XCTAssertEqual(coach.activity, .waiting)
        XCTAssertFalse(coach.isBuilding)
        XCTAssertEqual(script.questions.count, 1)
    }

    func testEmptyTextIsNotSent() {
        let script = Script()
        let coach = coach(script)
        coach.send("  \n")
        XCTAssertEqual(coach.activity, .waiting)
        XCTAssertEqual(coach.messages, [])
    }

    func testAnOddOutlineIsRefused() async throws {
        let script = Script(
            .calls(MadeUpAnswer.call("show_outline", ["title": "Only this"])), .says("Sorry."))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        XCTAssertNil(coach.outline)
        XCTAssertTrue(try script.lastItem(1).hasPrefix("Not shown."))
    }

    // MARK: - Writing ahead, before the tap

    private var planFile: URL { root.appending(path: "Documents/Plan.yaml") }

    private func wholeDraft(_ id: String = "w") -> Script.Reply {
        .calls(MadeUpAnswer.writing("write_draft", yaml, id: id))
    }

    /// Shows the outline and waits until Coach asked so many times behind it.
    private func outline(_ script: Script, asks count: Int) async -> Coach {
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await until { script.aheadQuestions.count == count }
        // What came back is read and checked a moment later.
        try? await Task.sleep(for: .milliseconds(300))
        return coach
    }

    /// Nothing the athlete sees or the phone keeps says that Coach is writing.
    private func assertNothingShows(_ coach: Coach, line: UInt = #line) {
        XCTAssertEqual(coach.activity, .waiting, line: line)
        XCTAssertNil(coach.problem, line: line)
        XCTAssertFalse(coach.isBuilding, line: line)
        XCTAssertFalse(coach.isDone, line: line)
        XCTAssertFalse(coach.owesAnAnswer, line: line)
        XCTAssertEqual(coach.weeks, [], line: line)
        XCTAssertEqual(coach.messages.map(\.text), ["A first 5K"], line: line)
        XCTAssertEqual(coach.outline, outline, line: line)
        XCTAssertNil(plans.plan, line: line)
        XCTAssertFalse(FileManager.default.fileExists(atPath: planFile.path), line: line)
        let saved = store.unfinished()
        XCTAssertEqual(saved?.draft, "", line: line)
        XCTAssertEqual(saved?.mayBuild, false, line: line)
        XCTAssertEqual(saved?.items.last.flatMap(ToolCall.init)?.tool, .showOutline, line: line)
    }

    func testTheDraftStartsBehindTheOutline() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [wholeDraft(), .says("Ready.")]
        let coach = await outline(script, asks: 2)
        assertNothingShows(coach)
        let first = script.aheadQuestions[0]
        XCTAssertTrue(try script.tools(of: first).contains("write_draft"))
        XCTAssertFalse(try script.tools(of: first).contains("finish_plan"))
        let told = try XCTUnwrap(try script.items(of: first).last?["output"] as? String)
        XCTAssertTrue(told.contains("has not agreed"))
        XCTAssertTrue(told.contains("Sun: longer run"))
        XCTAssertTrue(told.contains("# The short form"))

        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(try saved(), yaml)
        XCTAssertEqual(script.questions.count, 1, "a complete draft needs no other request")
        XCTAssertEqual(coach.messages.map(\.text), ["A first 5K"], "nobody asked whether it is ready")
        XCTAssertNil(store.unfinished())
    }

    func testStoppingRightAfterTheTapLeavesCoachReady() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [wholeDraft(), .says("Ready.")]
        let coach = await outline(script, asks: 2)
        await coach.work?.value
        coach.build()
        coach.stop()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(coach.activity, .waiting)
        XCTAssertFalse(coach.isDone)
        XCTAssertNil(plans.plan)
    }

    func testAPlanCannotBeFinishedBeforeTheTap() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [wholeDraft(), .calls(MadeUpAnswer.call("finish_plan", id: "f")), .says("More.")]
        let coach = await outline(script, asks: 2)
        assertNothingShows(coach)
        XCTAssertEqual(script.ahead.count, 1, "there is nothing left to do")
        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(script.questions.count, 1)
    }

    func testTheTapGoesOnWithWhatIsBeingWritten() async throws {
        let script = Script(.calls(showOutline), .calls(MadeUpAnswer.call("finish_plan", id: "f")))
        let gate = Gate()
        script.ahead = [
            .opens(MadeUpAnswer.writing("write_draft", yaml, id: "w"), after: until("id: w4-thu"), gate)
        ]
        let coach = await outline(script, asks: 1)
        assertNothingShows(coach)

        coach.build()
        XCTAssertTrue(coach.isBuilding)
        XCTAssertEqual(coach.activity, .writing)
        XCTAssertEqual(coach.weeks.map(\.week), [1, 2, 3])
        XCTAssertGreaterThan(coach.progress.share, 0.3)
        XCTAssertEqual(store.unfinished()?.mayBuild, true)
        XCTAssertNil(plans.plan)
        gate.open()
        await wait(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(script.aheadQuestions.count, 1, "nothing is written twice")
        XCTAssertEqual(script.questions.count, 2)
        XCTAssertTrue(try script.tools(1).contains("finish_plan"))
        let items = try script.items(1)
        assertEveryCallIsAnswered(items)
        let tap = items.firstIndex { ($0["content"] as? String)?.contains("tapped Build this plan") == true }
        let writing = items.firstIndex { $0["type"] as? String == "custom_tool_call" }
        XCTAssertLessThan(try XCTUnwrap(tap), try XCTUnwrap(writing))
    }

    func testTheTapWhileCoachComparesOpensThePlan() async throws {
        let script = Script(.calls(showOutline)), gate = Gate()
        script.ahead = [wholeDraft(), .opens(MadeUpAnswer.message("Ready."), after: 2, gate)]
        let coach = await outline(script, asks: 2)
        coach.build()
        XCTAssertFalse(coach.isDone)
        gate.open()
        await wait(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(coach.messages.count, 1)
        XCTAssertEqual(script.questions.count, 1)
    }

    func testTypingAfterTheOutlineThrowsTheDraftAway() async throws {
        let script = Script(.calls(showOutline), .says("Please tap the button."))
        script.ahead = [wholeDraft(), .says("Ready.")]
        let coach = await outline(script, asks: 2)
        await send("yes, build it", to: coach)
        XCTAssertFalse(coach.isBuilding)
        XCTAssertFalse(coach.isDone)
        XCTAssertNil(plans.plan)
        XCTAssertEqual(store.unfinished()?.draft, "")
        XCTAssertFalse(try script.tools(1).contains("write_draft"))
        XCTAssertTrue(try script.lastItem(1).hasPrefix("Not accepted. The athlete wrote: yes, build it"))
        XCTAssertFalse(script.questions[1].items.contains { $0.json.contains("schema_version") })
        XCTAssertEqual(script.aheadQuestions.count, 2, "no new card, so nothing starts again")
    }

    func testTheFirstLetterOrLeavingStopsWriting() async throws {
        let script = Script(.calls(showOutline), wholeDraft("b"), .calls(MadeUpAnswer.call("finish_plan", id: "c")))
        script.ahead = [.waits(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w4-thu"))]
        let coach = await outline(script, asks: 1)
        coach.throwAwayEarlyDraft()
        await until { script.wasStopped }
        assertNothingShows(coach)

        // The card still works, and writing starts from nothing.
        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertTrue(try script.lastItem(1).contains("The draft is empty"))
        XCTAssertFalse(script.questions[1].items.contains { $0.json.contains("has not agreed") })
    }

    func testClosingTheScreenThrowsTheDraftAway() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [.waits(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w4-thu"))]
        let settings = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let creating = Creating(
            connection: PretendedConnection(isConnected: true), answers: script, plans: plans,
            conversations: store, settings: settings, today: { "2026-12-24" })
        creating.open()
        await send("A first 5K", to: creating.coach)
        await until { script.aheadQuestions.count == 1 }
        creating.close()
        await until { script.wasStopped }
        creating.open()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(script.aheadQuestions.count, 1)
        assertNothingShows(creating.coach)
    }

    func testAnotherOutlineNeverGetsTheOldDraft() async throws {
        let old = yaml.replacingOccurrences(of: "First 5K", with: "Old one")
        var second = showOutline
        second["call_id"] = "second"
        second["arguments"] = #"{"title":"Newer","when":"8 weeks","days":["Tue: run"],"progression":""}"#
        let script = Script(.calls(showOutline), .calls(second))
        script.ahead = [
            .calls(MadeUpAnswer.writing("write_draft", old, id: "a")), .says("Ready."),
            wholeDraft("b"), .says("Ready."),
        ]
        let coach = await outline(script, asks: 2)
        await send("Only Tuesdays", to: coach)
        XCTAssertEqual(coach.outline?.title, "Newer")
        await until { script.aheadQuestions.count == 4 }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertFalse(script.aheadQuestions[2].items.contains { $0.json.contains("Old one") })
        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(try saved(), yaml)
    }

    func testCoachCannotChangeTheOutlineBehindIt() async throws {
        var other = showOutline
        other["call_id"] = "other"
        other["arguments"] = #"{"title":"Other","when":"","days":["Mon: run"],"progression":""}"#
        let script = Script(.calls(showOutline))
        script.ahead = [.calls(other), wholeDraft(), .says("Ready.")]
        let coach = await outline(script, asks: 3)
        assertNothingShows(coach)
        await build(coach)
        XCTAssertTrue(coach.isDone)
    }

    func testAProblemBeforeTheTapStaysQuiet() async throws {
        let script = Script(.calls(showOutline), .fails(.usageLimit))
        let coach = await outline(script, asks: 1)
        assertNothingShows(coach)
        await build(coach)
        XCTAssertEqual(coach.problem, .chatGPT(.usageLimit))
        XCTAssertTrue(coach.isBuilding)
    }

    func testFinishedWeeksSurviveAnInterruptionBeforeTheTap() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [.cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w5-thu"))]
        let coach = await outline(script, asks: 1)
        assertNothingShows(coach)
        let start = String(yaml[..<yaml.range(of: "      - week: 5")!.lowerBound])
        script.replies = [
            .calls(MadeUpAnswer.writing("add_to_draft", String(yaml.dropFirst(start.count)), id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")),
        ]
        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertTrue(try script.lastItem(1).contains("Continue with add_to_draft"))
        XCTAssertEqual(try saved(), yaml)
    }

    func testValidPrefixCannotBecomeTheAcceptedPlan() async throws {
        let card = MadeUpAnswer.call("show_outline", [
            "title": "First 5K", "weeks": 8, "start": "2027-01-04",
            "weekdays": [2, 4, 7], "days": ["run", "run", "longer run"],
            "units": "metric", "hasStrength": false, "progression": "Build to 5K",
        ], id: "outline")
        let prefix = yaml.components(separatedBy: "      - week: 3")[0]
        let script = Script(.calls(card))
        script.ahead = [.calls(MadeUpAnswer.writing("write_draft", prefix, id: "a")), .fails(.usageLimit)]
        let coach = await outline(script, asks: 2)
        XCTAssertEqual(coach.outline?.when, "8 weeks · Jan 4 – Feb 28")
        XCTAssertEqual(coach.outline?.days.first, "Tue: run")
        script.replies = [.calls(MadeUpAnswer.call("finish_plan", id: "b")), .fails(.busy)]
        await build(coach)
        XCTAssertFalse(coach.isDone)
        XCTAssertNil(plans.plan)
        XCTAssertTrue(try script.lastItem(2).contains("Found 2"))
        script.replies = [wholeDraft(), .calls(MadeUpAnswer.call("finish_plan", id: "c"))]
        coach.carryOn()
        await wait(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(plans.plan?.weeks.count, 8)
    }

    func testAProblemAfterACompleteDraftDoesNotMatter() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [wholeDraft(), .fails(.usageLimit)]
        let coach = await outline(script, asks: 2)
        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(script.questions.count, 1)
    }

    func testNothingIsWrittenAheadAfterARestart() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [wholeDraft(), .says("Ready.")]
        _ = await outline(script, asks: 2)
        let later = Script(wholeDraft("b"), .calls(MadeUpAnswer.call("finish_plan", id: "c")))
        let again = coach(later)
        try await Task.sleep(for: .milliseconds(100))
        assertNothingShows(again)
        XCTAssertEqual(later.aheadQuestions.count, 0)
        await build(again)
        XCTAssertTrue(again.isDone)
    }

    func testStartingOverBeforeTheTapLeavesNothing() async throws {
        let script = Script(.calls(showOutline))
        script.ahead = [.waits(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w4-thu"))]
        let coach = await outline(script, asks: 1)
        coach.startOver()
        await until { script.wasStopped }
        XCTAssertNil(store.unfinished())
        XCTAssertFalse(coach.hasStarted)
        XCTAssertNil(coach.outline)
    }

    // MARK: - Stopping and going on

    func testAnInterruptedPlanContinuesAfterARestart() async throws {
        let script = Script(
            .calls(showOutline),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w5-thu")))
        let first = coach(script)
        await send("A first 5K", to: first)
        await build(first)
        XCTAssertEqual(first.problem, .chatGPT(.interrupted))
        XCTAssertEqual(first.weeks.map(\.week), [1, 2, 3, 4])

        let start = try XCTUnwrap(store.unfinished()).draft
        XCTAssertTrue(yaml.hasPrefix(start))
        let rest = String(yaml.dropFirst(start.count))
        XCTAssertTrue(rest.hasPrefix("      - week: 5"))
        let more = Script(
            .calls(MadeUpAnswer.writing("add_to_draft", rest, id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")))
        let second = coach(more)
        XCTAssertEqual(second.weeks.map(\.week), [1, 2, 3, 4])
        XCTAssertEqual(second.messages, first.messages)
        XCTAssertTrue(second.isBuilding)
        XCTAssertEqual(second.activity, .waiting, "building never goes on by itself")
        XCTAssertEqual(more.questions.count, 0)

        second.carryOn()
        await wait(second)
        let told = try more.lastItem(0)
        XCTAssertTrue(told.contains("Continue with add_to_draft"))
        XCTAssertTrue(told.contains(start))
        XCTAssertEqual(try more.items(0).last?["role"] as? String, "developer")
        XCTAssertTrue(second.isDone)
        XCTAssertEqual(plans.plan, try Plan.read(yaml))
    }

    func testAConversationThatCannotBeReadYetIsNotReplaced() async throws {
        // iOS may start the app before the phone is unlocked for the first time.
        let first = coach(Script(.says("When?")))
        await send("A first 5K", to: first)
        let file = root.appending(path: "Support/Coach/Creating.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        let settings = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let creating = Creating(
            connection: PretendedConnection(isConnected: true), answers: Script(.says("Hi")),
            plans: plans, conversations: store, settings: settings, today: { "2026-12-24" })
        XCTAssertFalse(creating.coach.hasStarted)
        await send("Another one", to: creating.coach)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file)
        XCTAssertEqual(store.unfinished()?.messages.map(\.text), ["A first 5K", "When?"])
        creating.reload()
        XCTAssertEqual(creating.coach.messages.map(\.text), ["A first 5K", "When?"])
        let same = creating.coach
        creating.reload()
        XCTAssertTrue(creating.coach === same)
    }

    func testGoingOnIsNotCalledChecking() async throws {
        let script = Script(
            .calls(showOutline),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w3-tue")),
            .waits(MadeUpAnswer.writing("add_to_draft", "      - week: 3", id: "b"), after: 8))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        coach.carryOn()
        for _ in 0..<2000 where coach.activity != .writing {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertEqual(coach.activity, .writing)
        XCTAssertNotEqual(coach.progress.line, "Checking everything")
        XCTAssertGreaterThan(coach.progress.share, 0.3, "the finished weeks still count")
        coach.stop()
    }

    func testManyProblemsStayReadable() async throws {
        // Not wrong names: finding a suggestion for each takes long on a slow Mac.
        let sets = (1...300).map { _ in "            - {exercise: goblet_squat, sets: 3, reps: 8, rpe: 99}" }
        let bad = """
            schema_version: 1
            plan: {id: x, name: X, units: metric, start_date: "2026-12-28", training_days: [1], overview: X}
            phases:
              - phase: 1
                name: One
                description: X
                weeks:
                  - week: 1
                    description: X
                    workouts:
                      - id: a
                        day: 1
                        type: strength
                        name: A
                        description: X
                        exercises:

            """ + sets.map { "        " + $0 }.joined(separator: "\n") + "\n"
        let script = Script(
            .calls(showOutline), .calls(MadeUpAnswer.writing("write_draft", bad, id: "a")), .says("Hm"))
        let coach = coach(script)
        await send("Strength", to: coach)
        await build(coach)
        let answer = try script.lastItem(2)
        let object = try JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any]
        let errors = try XCTUnwrap(object?["errors"] as? [[String: Any]])
        XCTAssertLessThan(answer.count, 13_000)
        XCTAssertGreaterThan(errors.count, 20)
        XCTAssertEqual(object?["more"] as? Int, 300 - errors.count)
    }

    func testFinishedWeeksAreSavedWhileWriting() async throws {
        // The app is closed in the middle: nothing after the last finished week counts.
        let script = Script(
            .calls(showOutline),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w3-tue")))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await coach.work?.value
        coach.build()
        for _ in 0..<2000 where coach.weeks.count < 2 {
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTAssertGreaterThanOrEqual(store.unfinished()?.draft.count ?? 0, 4000)
        coach.stop()
        XCTAssertEqual(coach.activity, .waiting)
        XCTAssertEqual(coach.weeks.map(\.week), [1, 2])
        XCTAssertTrue(coach.isBuilding)
    }

    func testAnotherTapStartsANewDraft() async throws {
        let script = Script(
            .calls(showOutline),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w5-thu")),
            .calls(showOutline),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "b"), after: until("id: w3-tue")))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertEqual(coach.weeks.count, 4)
        await send("Rather two days a week", to: coach)
        await build(coach)
        XCTAssertTrue(try script.lastItem(3).contains("The draft is empty"))
        XCTAssertEqual(coach.weeks.map(\.week), [1, 2], "the weeks of the new draft")
    }

    func testAnInterruptionBeforeTheFirstWeekAsksAgain() async throws {
        let script = Script(
            .calls(showOutline),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: 200),
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertEqual(coach.weeks, [])
        coach.carryOn()
        await wait(coach)
        XCTAssertEqual(script.questions[2].items, script.questions[1].items)
        XCTAssertTrue(coach.isDone)
    }

    func testARewriteThatIsCutOffLosesNoWeeks() async throws {
        let script = Script(
            .calls(showOutline),
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a")),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "b"), after: until("id: w3-tue")))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertEqual(coach.problem, .chatGPT(.interrupted))
        XCTAssertEqual(coach.weeks.count, 8)
        XCTAssertEqual(store.unfinished()?.draft, yaml)
    }

    func testAnExpiredSignInKeepsTheConversation() async throws {
        let script = Script(.says("When?"), .fails(.notConnected), .says("Great."))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await send("In spring", to: coach)
        XCTAssertEqual(coach.problem, .chatGPT(.notConnected))
        XCTAssertEqual(coach.messages.map(\.text), ["A first 5K", "When?", "In spring"])
        coach.carryOn()
        await wait(coach)
        XCTAssertNil(coach.problem)
        XCTAssertEqual(script.questions[2].items, script.questions[1].items)
        XCTAssertEqual(coach.messages.last?.text, "Great.")
    }

    func testTheAppWasClosedBeforeCoachAnswered() async throws {
        let first = coach(Script(.says("When?")))
        XCTAssertFalse(first.owesAnAnswer)
        first.send("A first 5K")
        first.stop()
        let script = Script(.says("When?"))
        let second = coach(script)
        XCTAssertTrue(second.owesAnAnswer)
        XCTAssertEqual(script.questions.count, 0)
        second.carryOn()
        await wait(second)
        XCTAssertFalse(second.owesAnAnswer)
        XCTAssertEqual(second.messages.map(\.text), ["A first 5K", "When?"])
    }

    func testHalfAnAnswerIsNotShownTwice() async throws {
        let script = Script(
            .cutOff(MadeUpAnswer.message("When is your race?"), after: 8), .says("When is your race?"))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        XCTAssertEqual(coach.problem, .chatGPT(.interrupted))
        XCTAssertEqual(coach.messages.count, 1)
        coach.carryOn()
        await wait(coach)
        XCTAssertEqual(coach.messages.map(\.text), ["A first 5K", "When is your race?"])
    }

    func testBuildingThatStopsByItselfCanContinue() async throws {
        let script = Script(
            .calls(showOutline), .says("I will write it now."),
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a")), .says("It is ready."),
            .calls(MadeUpAnswer.call("finish_plan", id: "b")))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertTrue(coach.isBuilding)
        XCTAssertNil(coach.problem)
        XCTAssertEqual(coach.saidWhileBuilding, "I will write it now.")
        coach.carryOn()
        XCTAssertNil(coach.saidWhileBuilding)
        await wait(coach)
        XCTAssertTrue(try script.lastItem(2).hasPrefix("Continue building"))
        XCTAssertFalse(coach.isDone)
        XCTAssertEqual(coach.saidWhileBuilding, "It is ready.")
        coach.carryOn()
        await wait(coach)
        XCTAssertTrue(coach.isDone)
    }

    /// Waits for what an answer that is still open has brought so far.
    private func until(_ line: UInt = #line, _ isTrue: () -> Bool) async {
        for _ in 0..<2000 where !isTrue() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(isTrue(), line: line)
    }

    func testStoppingAnOpenAnswer() async throws {
        let script = Script(
            .waits(MadeUpAnswer.message("When is your race?"), after: 8), .says("When?"),
            .calls(showOutline),
            .waits(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w4-thu")))
        let coach = coach(script)
        coach.send("A first 5K")
        await until { coach.messages.count == 2 }
        coach.send("Too early")
        coach.build()
        coach.stop()
        XCTAssertEqual(coach.messages.map(\.text), ["A first 5K"])
        XCTAssertNil(coach.problem)
        await send("In spring", to: coach)
        XCTAssertEqual(coach.messages.map(\.text), ["A first 5K", "In spring", "When?"])

        await send("Soon", to: coach)
        await coach.work?.value
        coach.build()
        await until { coach.weeks.count == 3 }
        coach.stop()
        let saved = try XCTUnwrap(store.unfinished())
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(store.unfinished(), saved)
        XCTAssertEqual(coach.activity, .waiting)
        XCTAssertEqual(coach.weeks.map(\.week), [1, 2, 3])
    }

    func testStartingOverWhileWritingLeavesNothing() async throws {
        for count in ["- week: 2", "- week: 3\n", "id: w5-thu"] {
            let script = Script(
                .calls(showOutline),
                .waits(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until(count)))
            let coach = coach(script)
            await send("A first 5K", to: coach)
            await coach.work?.value
            coach.build()
            await until { coach.activity == .writing }
            coach.startOver()
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertNil(store.unfinished(), count)
            XCTAssertEqual(coach.weeks, [], count)
            XCTAssertFalse(coach.hasStarted)
        }
    }

    func testChangingTheOutlineAfterTheTap() async throws {
        let script = Script(
            .calls(showOutline),
            .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until("id: w5-thu")),
            .calls(showOutline), .calls(MadeUpAnswer.writing("write_draft", yaml, id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")))
        let coach = coach(script)
        coach.changeOutline()
        XCTAssertFalse(coach.hasStarted)
        await send("A first 5K", to: coach)
        await build(coach)
        coach.changeOutline()
        XCTAssertFalse(coach.isBuilding)
        XCTAssertNil(coach.problem)
        XCTAssertFalse(coach.owesAnAnswer, "it is the athlete's turn")
        XCTAssertEqual(coach.outline, outline)
        XCTAssertEqual(script.questions.count, 2)
        await send("Two days a week", to: coach)
        XCTAssertFalse(try script.tools(2).contains("write_draft"))
        await build(coach)
        XCTAssertTrue(coach.isDone)
    }

    /// OpenAI wants exactly one answer for each call.
    private func assertEveryCallIsAnswered(_ items: [[String: Any]], line: UInt = #line) {
        let calls = items.filter { ($0["type"] as? String)?.hasSuffix("_call") == true }
        let answers = items.filter { ($0["type"] as? String)?.hasSuffix("_output") == true }
        XCTAssertEqual(
            calls.map { $0["call_id"] as? String }, answers.map { $0["call_id"] as? String }, line: line)
    }

    func testAnotherTapAfterAFailedSaveAnswersEveryCall() async throws {
        let script = Script(
            .calls(showOutline), .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a")),
            .calls(MadeUpAnswer.call("finish_plan", id: "b")), .says("All right."))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        let folder = root.appending(path: "Documents")
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        await build(coach)
        XCTAssertEqual(coach.problem, .notSaved)
        coach.changeOutline()
        await build(coach)
        assertEveryCallIsAnswered(try script.items(3))
        try FileManager.default.removeItem(at: folder)
    }

    func testConnectingAgainRemovesTheProblem() async throws {
        for problem in [ChatGPTProblem.notConnected, .planNotAllowed, .notEligible] {
            let script = Script(.fails(problem), .says("When?"))
            let coach = coach(script)
            await send("A first 5K", to: coach)
            coach.connected()
            XCTAssertNil(coach.problem)
            XCTAssertTrue(coach.owesAnAnswer)
            XCTAssertEqual(script.questions.count, 1, "nothing goes on by itself")
            coach.startOver()
        }
        let coach = coach(Script(.fails(.busy)))
        await send("A first 5K", to: coach)
        coach.connected()
        XCTAssertEqual(coach.problem, .chatGPT(.busy))
    }

    func testThoughtsOfAnotherAccountAreLeftOut() async throws {
        let thought: [String: Any] = ["type": "reasoning", "id": "rs_1", "encrypted_content": "secret"]
        let answer = Script.Reply.items([MadeUpAnswer.message("When?"), thought])
        func isClean(_ items: [[String: Any]]) -> Bool {
            items.allSatisfy { $0["type"] as? String != "reasoning" && $0["id"] == nil }
        }
        // After switching accounts.
        let script = Script(answer, .says("Great."))
        let one = coach(script)
        await send("A first 5K", to: one)
        XCTAssertFalse(isClean(try XCTUnwrap(store.unfinished()).items.map(\.object)))
        one.forgetThoughts()
        await send("In spring", to: one)
        XCTAssertTrue(isClean(try script.items(1)))
        XCTAssertEqual(try script.items(1).count, 3)
        one.startOver()

        // When OpenAI refuses them. Asked again once.
        let other = Script(
            answer, .fails(.other("invalid_encrypted_content")), .says("Great."),
            .fails(.other("invalid_encrypted_content")), .fails(.other("invalid_encrypted_content")))
        let two = coach(other)
        await send("A first 5K", to: two)
        await send("In spring", to: two)
        XCTAssertTrue(isClean(try other.items(2)))
        XCTAssertEqual(two.messages.last?.text, "Great.")
        await send("More", to: two)
        XCTAssertEqual(two.problem, .chatGPT(.other("invalid_encrypted_content")))
        XCTAssertEqual(other.questions.count, 5)
    }

    func testAnEmptyAnswerIsNotAskedForAgainAndAgain() async throws {
        let script = Script(.calls(MadeUpAnswer.call("search_exercises", ["term": "squat"])))
        script.last = .items([])
        let coach = coach(script)
        await send("A first 5K", to: coach)
        XCTAssertEqual(coach.problem, .chatGPT(.interrupted))
        XCTAssertEqual(script.questions.count, 2)
    }

    // MARK: - Checking

    func testAnInvalidDraftCannotBeFinished() async throws {
        let wrong = yaml.replacingOccurrences(of: "day: 1", with: "day: 9")
        let script = Script(
            .calls(showOutline), .calls(MadeUpAnswer.writing("write_draft", wrong, id: "a")),
            .calls(MadeUpAnswer.call("finish_plan", id: "b")),
            .calls(MadeUpAnswer.call("edit_draft", ["old": "day: 9", "new": "day: 1"], id: "c")),
            .calls(MadeUpAnswer.call("edit_draft", ["old": "id: w1-thu", "new": "id: w1-mid"], id: "d")),
            .says("Hm."))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertTrue(try script.lastItem(2).contains(#""valid":false"#))
        XCTAssertTrue(try script.lastItem(2).contains("$.phases[0].weeks[0]"))
        XCTAssertTrue(try script.lastItem(3).hasPrefix("Not saved."))
        XCTAssertTrue(try script.lastItem(4).hasPrefix("Not changed. The old text occurs 8 times."))
        XCTAssertTrue(try script.lastItem(5).contains("valid"))
        XCTAssertTrue(try XCTUnwrap(store.unfinished()).draft.contains("w1-mid"))
        XCTAssertFalse(coach.isDone)
        XCTAssertNil(plans.plan)
        XCTAssertEqual(coach.weeks.count, 8, "mistakes do not hide weeks")
    }

    func testFiveFailedChecksStopCoach() async throws {
        let wrong = yaml.replacingOccurrences(of: "day: 1", with: "day: 9")
        let script = Script(.calls(showOutline))
        script.last = .calls(MadeUpAnswer.writing("write_draft", wrong, id: "a"))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertEqual(coach.problem, .stuck)
        XCTAssertEqual(script.questions.count, 6)
        XCTAssertEqual(store.unfinished()?.draft, wrong)
        script.replies = [
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")),
        ]
        coach.carryOn()
        await wait(coach)
        XCTAssertTrue(coach.isDone)
    }

    func testFixingOneProblemAtATimeIsFine() async throws {
        var drafts = [yaml.replacingOccurrences(of: "day: 1", with: "day: 9")]
        for _ in 1...7 {
            let last = drafts.last!
            drafts.append(last.replacingCharacters(in: last.range(of: "day: 9")!, with: "day: 1"))
        }
        let script = Script(.calls(showOutline))
        script.replies += drafts.map { .calls(MadeUpAnswer.writing("write_draft", $0, id: "a")) }
        script.replies += [
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")),
        ]
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertTrue(coach.isDone)
    }

    func testFortyRequestsStopCoach() async throws {
        let script = Script()
        script.last = .calls(MadeUpAnswer.call("search_exercises", ["term": "squat"]))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        XCTAssertEqual(coach.problem, .stuck)
        XCTAssertEqual(script.questions.count, 40)
    }

    func testAPlanThatCannotBeSavedIsKept() async throws {
        let script = Script(
            .calls(showOutline), .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a")),
            .calls(MadeUpAnswer.call("finish_plan", id: "b")))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        let folder = root.appending(path: "Documents")
        try FileManager.default.removeItem(at: folder)
        try Data().write(to: folder)
        await build(coach)
        XCTAssertEqual(coach.problem, .notSaved)
        XCTAssertFalse(coach.isDone)
        XCTAssertEqual(store.unfinished()?.draft, yaml)

        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        coach.carryOn()
        await wait(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(script.questions.count, 3, "saving again needs no ChatGPT")
    }

    // MARK: - The short form

    /// The 10K of the recording, as Coach could have written it.
    private func short() throws -> String {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = folder.appending(path: "core/tests/recipes/10k.yaml")
        return try String(contentsOf: file, encoding: .utf8)
    }

    private func saved() throws -> String {
        try String(contentsOf: root.appending(path: "Documents/Plan.yaml"), encoding: .utf8)
    }

    func testAShortDraftIsSavedAsAnOrdinaryPlan() async throws {
        yaml = try short()
        let script = Script(
            .calls(showOutline), .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a")),
            .calls(MadeUpAnswer.call("finish_plan", id: "b")))
        let coach = coach(script)
        await send("A 10K", to: coach)
        await build(coach)
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(coach.weeks.map(\.week), Array(1...9))
        XCTAssertEqual(coach.weeks.map(\.workouts), [5, 5, 5, 5, 5, 5, 4, 4, 3])
        XCTAssertTrue(try script.lastItem(2).contains(#""valid":true"#))

        let plan = try saved()
        XCTAssertTrue(plan.hasPrefix("schema_version: 1\n"))
        for word in ["recipe", "templates", "params", "$"] { XCTAssertFalse(plan.contains(word), word) }
        XCTAssertEqual(checkPlan(yaml: plan), "[]")
        XCTAssertEqual(plans.plan, try Plan.read(plan))
        // Coach only ever sees what it wrote itself.
        let told = script.questions.flatMap(\.items).map(\.json).joined()
        XCTAssertFalse(told.contains("id: w1-mon"))
    }

    func testADraftThatOnlyDiffersFromTheOutlineKeepsTheShortForm() async throws {
        yaml = try short()
        // The plan has nine weeks.
        let card = MadeUpAnswer.call("show_outline", [
            "title": "10K", "weeks": 8, "start": "2026-12-28", "weekdays": [1, 3, 5, 7],
            "days": ["strength", "run", "run", "long run"],
            "units": "metric", "hasStrength": true, "progression": "Build to 10K",
        ], id: "outline")
        let script = Script(.calls(card))
        script.last = .calls(MadeUpAnswer.writing("write_draft", yaml, id: "a"))
        let coach = coach(script)
        await send("A 10K", to: coach)
        await build(coach)
        XCTAssertEqual(coach.problem, .stuck)
        let told = script.questions.flatMap(\.items).map(\.json).joined()
        XCTAssertTrue(told.contains("Found 9"))
        XCTAssertFalse(told.contains("The short form doesn't work here"))
    }

    func testAShortDraftContinuesAfterARestart() async throws {
        yaml = try short()
        // In a template of the first week, in a week, and between two phases.
        for (end, weeks) in [("name: \"Easy $km", 0), ("Long $km", 0), ("5 km with 3 x 800", 2), ("name: \"Peak", 6)] {
            guard yaml.contains(end) else { continue }
            let script = Script(
                .calls(showOutline),
                .cutOff(MadeUpAnswer.writing("write_draft", yaml, id: "a"), after: until(end)))
            let first = coach(script)
            await send("A 10K", to: first)
            await build(first)
            XCTAssertEqual(first.weeks.count, weeks, end)
            let start = try XCTUnwrap(store.unfinished()).draft
            XCTAssertTrue(yaml.hasPrefix(start), end)
            guard weeks > 0 else {
                first.startOver()
                continue
            }
            let more = Script(
                .calls(MadeUpAnswer.writing("add_to_draft", String(yaml.dropFirst(start.count)), id: "b")),
                .calls(MadeUpAnswer.call("finish_plan", id: "c")))
            let second = coach(more)
            XCTAssertEqual(second.weeks.count, weeks, end)
            second.carryOn()
            await wait(second)
            let told = try more.lastItem(0)
            XCTAssertTrue(told.contains(start), "what Coach wrote, not the plan it stands for")
            XCTAssertTrue(second.isDone, end)
            XCTAssertEqual(plans.plan?.weeks.count, 9, end)
        }
    }

    func testAMistakeInAShortDraftIsCorrected() async throws {
        yaml = try short()
        let wrong = yaml.replacingOccurrences(of: #"["fri",5],["lift","Friday full body 2x8""#, with: #"["fry",5],["lift","Friday full body 2x8""#)
        XCTAssertNotEqual(wrong, yaml)
        let script = Script(
            .calls(showOutline), .calls(MadeUpAnswer.writing("write_draft", wrong, id: "a")),
            .calls(MadeUpAnswer.call("finish_plan", id: "b")),
            .calls(MadeUpAnswer.call("edit_draft", ["old": "\"fry\"", "new": "\"fri\""], id: "c")),
            .calls(MadeUpAnswer.call("finish_plan", id: "d")))
        let coach = coach(script)
        await send("A 10K", to: coach)
        await build(coach)
        XCTAssertTrue(try script.lastItem(2).contains("no template fry"))
        XCTAssertTrue(try script.lastItem(3).hasPrefix("Not saved."))
        XCTAssertTrue(try script.lastItem(3).contains("no template fry"))
        XCTAssertTrue(try script.lastItem(4).contains(#""valid":true"#))
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(coach.weeks.count, 9)
    }

    func testAShortDraftThatKeepsFailingIsWrittenOut() async throws {
        let wrong = try short().replacingOccurrences(of: "[\"fri\"", with: "[\"fry\"")
        let script = Script(.calls(showOutline))
        script.replies += (1...3).map { _ in .calls(MadeUpAnswer.writing("write_draft", wrong, id: "a")) }
        script.replies += [
            .calls(MadeUpAnswer.writing("write_draft", yaml, id: "b")),
            .calls(MadeUpAnswer.call("finish_plan", id: "c")),
        ]
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        XCTAssertFalse(try script.lastItem(3).contains("schema_version: 1"))
        XCTAssertTrue(try script.lastItem(4).contains("schema_version: 1"))
        XCTAssertTrue(coach.isDone)
        XCTAssertEqual(try saved(), yaml)
    }

    func testTheExampleOfTheShortFormWorks() throws {
        let text = try XCTUnwrap(Skill.short)
        let parts = text.components(separatedBy: "```yaml\n").dropFirst()
        let example = try XCTUnwrap(parts.first?.components(separatedBy: "```").first)
        struct Answer: Decodable {
            struct Problem: Decodable { let path, message: String }
            let yaml: String
            let errors: [Problem]
        }
        let answer = try JSONDecoder().decode(
            Answer.self, from: Data(expandDraft(text: example, complete: true).utf8))
        XCTAssertEqual(answer.errors.map { $0.path + $0.message }, [])
        XCTAssertGreaterThan(try Plan.read(answer.yaml).weeks.count, 1)
    }

    // MARK: - Starting over

    func testStartingOverForgetsOnlyThisConversation() async throws {
        let kept = root.appending(path: "Support/Coach/Conversation.json")
        try FileManager.default.createDirectory(
            at: kept.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("earlier".utf8).write(to: kept)
        let script = Script(.calls(showOutline), .fails(.busy))
        let coach = coach(script)
        await send("A first 5K", to: coach)
        await build(coach)
        coach.startOver()
        XCTAssertEqual(coach.messages, [])
        XCTAssertNil(coach.outline)
        XCTAssertNil(coach.problem)
        XCTAssertFalse(coach.isBuilding)
        XCTAssertNil(store.unfinished())
        XCTAssertEqual(try Data(contentsOf: kept), Data("earlier".utf8))
    }
}
