import XCTest

@testable import Paicer

@MainActor
final class PlanStoreTests: XCTestCase {
    private var root: URL!
    private var documents: URL { root.appendingPathComponent("Documents") }
    private var current: URL { documents.appendingPathComponent("Plan.yaml") }
    private var old: URL { documents.appendingPathComponent("Old plans") }

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: root)
    }

    private func store() -> PlanStore {
        PlanStore(
            documents: documents, support: root.appendingPathComponent("Support"),
            today: { "2026-12-23" }
        )
    }

    /// The first example with another name, so each test plan has its own text.
    private func yaml(_ name: String) throws -> String {
        try savedPlan("example first-5k")
            .replacingOccurrences(of: "name: \"First 5K\"", with: "name: \"\(name)\"")
    }

    private func file(_ data: Data, name: String = "picked.yaml") throws -> URL {
        let url = root.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func use(_ name: String, in store: PlanStore) throws {
        try store.use(store.candidate(at: file(Data(yaml(name).utf8))))
    }

    private func text(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    private func oldNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: old.path)) ?? []).sorted()
    }

    func testTicksSurviveRestartButNotStartingTheSamePlanAgain() throws {
        let first = store()
        try use("Spring", in: first)
        let workouts = try XCTUnwrap(first.plan?.weeks.last?.workouts)
        let time = Date(timeIntervalSince1970: 123)
        try first.toggle(workouts[0].id, at: time)
        let resumed = store()
        XCTAssertEqual(resumed.history.ticks, [workouts[0].id: time])
        try resumed.toggle(workouts[0].id)
        XCTAssertTrue(store().history.ticks.isEmpty)
        try resumed.toggle(workouts[1].id)
        XCTAssertEqual(try text(current), try yaml("Spring"))
        try use("Spring", in: resumed)
        XCTAssertNotEqual(first.history.instance, resumed.history.instance)
        XCTAssertTrue(store().history.ticks.isEmpty)
    }

    func testInvitationCarriesOverAndDismissalSurvivesRestart() throws {
        let first = store()
        try use("Spring", in: first)
        XCTAssertNil(first.invitation(on: "2027-01-09"))
        XCTAssertEqual(first.invitation(on: "2027-01-10"), 1)
        XCTAssertEqual(store().invitation(on: "2027-01-11"), 1)
        XCTAssertEqual(first.invitation(on: "2027-01-17"), 2)
        try first.dismiss(1)
        XCTAssertNil(store().invitation(on: "2027-01-11"))
        for id in ["w2-tue", "w2-thu", "w2-sun"] { try first.toggle(id) }
        XCTAssertEqual(store().invitation(on: "2027-01-12"), 2)
    }

    func testCheckInIsLocalUntilAnAnswerAndKnowsThePlan() async throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-tue")
        let script = Script(.says("What changed?"))
        let review = Review(plans: first, answers: script, today: { "2027-01-10" })
        review.begin(1)
        XCTAssertTrue(script.questions.isEmpty)
        XCTAssertNil(first.invitation(on: "2027-01-10"))
        review.send("It felt easy.")
        await review.work?.value
        let request = try XCTUnwrap(script.questions.first)
        XCTAssertTrue(request.instructions.contains("Unticked means unknown"))
        let context = try XCTUnwrap(request.items.first?.object["content"] as? String)
        XCTAssertTrue(context.contains("Completed workout IDs: [\"w1-tue\"]"))
        XCTAssertTrue(context.contains("Spring"))
        XCTAssertEqual(store().history.messages?.last?.text, "What changed?")
        try use("Summer", in: first)
        XCTAssertTrue(review.messages.isEmpty)
    }

    func testANewStoreHasNoPlan() {
        XCTAssertEqual(store().state, .none)
    }

    func testThePlanIsThereNextTime() throws {
        try use("Spring", in: store())
        guard case .plan(let plan) = store().state else { return XCTFail("no plan") }
        XCTAssertEqual(plan.name, "Spring")
        XCTAssertEqual(try text(current), try yaml("Spring"))
        XCTAssertEqual(oldNames(), [])
    }

    func testReadingAFileChangesNothing() throws {
        let store = store()
        let candidate = try store.candidate(at: file(Data(yaml("Spring").utf8)))
        XCTAssertEqual(candidate.plan.name, "Spring")
        XCTAssertEqual(store.state, .none)
        XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
    }

    func testTheReplacedPlanIsKeptWordForWord() throws {
        let store = store()
        try use("Spring", in: store)
        try use("Summer", in: store)
        XCTAssertEqual(oldNames(), ["Spring 2026-12-23.yaml"])
        XCTAssertEqual(
            try text(old.appendingPathComponent("Spring 2026-12-23.yaml")), try yaml("Spring"))
        XCTAssertEqual(try text(current), try yaml("Summer"))
    }

    func testOldPlansWithTheSameNameAreAllKept() throws {
        let store = store()
        for name in ["Spring", "Spring", "Spring", "Summer"] { try use(name, in: store) }
        XCTAssertEqual(
            oldNames(),
            ["Spring 2026-12-23 2.yaml", "Spring 2026-12-23 3.yaml", "Spring 2026-12-23.yaml"])
    }

    func testAnyPlanNameBecomesAFileName() throws {
        let store = store()
        let long = String(repeating: "🏃", count: 200)
        for name in ["Run/Bike: A", "one\\ntwo", ".hidden", long, "Last"] {
            try use(name, in: store)
        }
        let names = oldNames()
        XCTAssertEqual(names.count, 4)
        XCTAssertTrue(names.contains("Run-Bike- A 2026-12-23.yaml"), "\(names)")
        XCTAssertTrue(names.contains("one-two 2026-12-23.yaml"), "\(names)")
        XCTAssertFalse(names.contains { $0.hasPrefix(".") }, "\(names)")
    }

    func testABrokenPlanCanBeRestored() throws {
        try use("Spring", in: store())
        let broken = try yaml("Spring").replacingOccurrences(of: "units: metric", with: "units: x")
        try Data(broken.utf8).write(to: current)

        let store = store()
        guard case .broken(let problems, canRestore: true) = store.state else {
            return XCTFail("\(store.state)")
        }
        XCTAssertEqual(problems.map(\.path), ["$.plan.units"])
        XCTAssertEqual(try text(current), broken)

        try store.restore()
        guard case .plan = store.state else { return XCTFail("\(store.state)") }
        XCTAssertEqual(try text(current), try yaml("Spring"))
        XCTAssertEqual(oldNames(), ["Spring 2026-12-23.yaml"])
        XCTAssertEqual(try text(old.appendingPathComponent(oldNames()[0])), broken)
    }

    func testADeletedPlanCanBeRestored() throws {
        let store = store()
        try use("Spring", in: store)
        try FileManager.default.removeItem(at: current)
        store.reload()
        guard case .broken(let problems, canRestore: true) = store.state else {
            return XCTFail("\(store.state)")
        }
        XCTAssertEqual(problems.map(\.message), ["Your plan file is missing."])
        try store.restore()
        XCTAssertEqual(try text(current), try yaml("Spring"))
        XCTAssertEqual(oldNames(), [])
    }

    /// Opening another file is the other way out, and it must not cost the good version.
    func testReplacingABrokenOrDeletedPlanKeepsTheGoodOne() throws {
        let store = store()
        try use("Spring", in: store)
        try Data("broken".utf8).write(to: current)
        store.reload()
        try use("Summer", in: store)
        XCTAssertEqual(
            try Set(oldNames().map { try text(old.appendingPathComponent($0)) }),
            [try yaml("Spring"), "broken"])

        try FileManager.default.removeItem(at: current)
        store.reload()
        try use("Autumn", in: store)
        XCTAssertEqual(
            try text(old.appendingPathComponent("Summer 2026-12-23.yaml")), try yaml("Summer"))
    }

    func testAChangeFromOutsideIsReadAgain() throws {
        let store = store()
        try use("Spring", in: store)
        try Data(yaml("Edited").utf8).write(to: current)
        store.reload()
        guard case .plan(let plan) = store.state else { return XCTFail("\(store.state)") }
        XCTAssertEqual(plan.name, "Edited")
        try FileManager.default.removeItem(at: current)
        store.reload()
        try store.restore()
        XCTAssertEqual(try text(current), try yaml("Edited"))
    }

    func testAFileThatIsNoPlanChangesNothing() throws {
        let store = store()
        try use("Spring", in: store)
        let before = store.state
        for (data, message) in [
            (Data(), "That file is empty."),
            (Data(" \n\n".utf8), "That file is empty."),
            (Data(repeating: 97, count: 1_000_001), "That file is too large to be a plan."),
            (Data([0xff, 0xfe, 0x00, 0xd8]), "That file isn't text."),
        ] {
            XCTAssertThrowsError(try store.candidate(at: file(data))) { error in
                XCTAssertEqual((error as? FileProblem)?.errorDescription, message)
            }
        }
        XCTAssertThrowsError(try store.candidate(at: file(Data("a: 1".utf8)))) { error in
            XCTAssertFalse((error as? PlanProblems)?.problems.isEmpty ?? true)
        }
        XCTAssertThrowsError(try store.candidate(at: root.appendingPathComponent("gone.yaml"))) {
            XCTAssertEqual(($0 as? FileProblem)?.errorDescription, "Paicer couldn't open that file.")
        }
        XCTAssertEqual(store.state, before)
        XCTAssertEqual(try text(current), try yaml("Spring"))
    }

    func testNothingIsReplacedIfTheOldPlanCannotBeKept() throws {
        let store = store()
        try use("Spring", in: store)
        try Data().write(to: old)  // a file where the folder should be
        XCTAssertThrowsError(try use("Summer", in: store))
        XCTAssertEqual(try text(current), try yaml("Spring"))
        guard case .plan(let plan) = store.state else { return XCTFail("\(store.state)") }
        XCTAssertEqual(plan.name, "Spring")
    }
}
