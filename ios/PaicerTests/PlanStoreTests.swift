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

    func testInvitationCarriesOverUntilTheNextWeekIsDone() throws {
        let first = store()
        try use("Spring", in: first)
        XCTAssertNil(first.invitation(on: "2027-01-09"))
        XCTAssertEqual(first.invitation(on: "2027-01-10"), 1)
        XCTAssertEqual(store().invitation(on: "2027-01-11"), 1)
        XCTAssertEqual(first.invitation(on: "2027-01-17"), 2)
        for id in ["w2-tue", "w2-thu", "w2-sun"] { try first.toggle(id) }
        XCTAssertEqual(store().invitation(on: "2027-01-12"), 2)
    }

    func testCheckInIsLocalUntilAnAnswerAndKnowsThePlan() async throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-tue")
        let script = Script(.says("What changed?"))
        let review = Review(plans: first, answers: script)
        review.begin(1)
        XCTAssertTrue(script.questions.isEmpty)
        XCTAssertEqual(first.invitation(on: "2027-01-10"), 1, "opening it is not an answer")
        review.send("It felt easy.")
        XCTAssertNil(store().invitation(on: "2027-01-10"))
        await review.work?.value
        let request = try XCTUnwrap(script.questions.first)
        XCTAssertTrue(request.instructions.contains("Unticked means unknown"))
        XCTAssertTrue(request.instructions.contains("never ask whether a completed workout was done"))
        XCTAssertTrue(request.instructions.contains("# Review training progress"))
        let context = try XCTUnwrap(request.items.first?.object["content"] as? String)
        XCTAssertTrue(context.contains("Completed workout IDs: [\"w1-tue\"]"))
        XCTAssertTrue(context.contains("Spring"))
        XCTAssertEqual(store().history.messages?.last?.text, "What changed?")
        XCTAssertEqual(review.news?.text, "What changed?")
        try use("Summer", in: first)
        XCTAssertTrue(review.messages.isEmpty)
    }

    private var edit: Replacement {
        Replacement(old: "6 x 1 min run again", new: "Relaxed Thursday")
    }

    func testOnlyTheVisiblePreviewCanBeSaved() async throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-tue")
        let call = MadeUpAnswer.call("propose_change", [
            "edits": [["old": edit.old, "new": edit.new]]
        ])
        let script = Script(.calls(call), .items([MadeUpAnswer.message("A calmer name."), call]))
        let review = Review(plans: first, answers: script)
        review.send("Rename Thursday")
        await review.work?.value
        let rejected = try XCTUnwrap(review.preview)
        XCTAssertEqual(review.news?.text, "Proposed changes are ready to review.")
        XCTAssertFalse(script.questions[0].tools.contains("finish_plan"))
        XCTAssertEqual(rejected.changes.count, 1)
        review.send("yes")
        XCTAssertEqual(try text(current), try yaml("Spring"))
        review.keep()
        XCTAssertNil(review.preview)
        review.send("Show me again")
        await review.work?.value
        let shown = try XCTUnwrap(review.preview)
        XCTAssertEqual(review.news?.text, "A calmer name. Proposed changes are ready to review.")
        review.save(rejected)
        XCTAssertEqual(oldNames(), [])
        review.save(shown)
        XCTAssertNil(review.preview, "\(review.problem ?? "")")
        XCTAssertEqual(try Data(contentsOf: current), Data(shown.candidate.yaml.utf8))
        XCTAssertEqual(try text(old.appendingPathComponent(oldNames()[0])), try yaml("Spring"))
        let resumed = store()
        XCTAssertEqual(first.history.ticks, resumed.history.ticks)
        XCTAssertTrue(resumed.canUndo)
        try resumed.undo()
        XCTAssertFalse(store().canUndo)
        XCTAssertEqual(try text(current), try yaml("Spring"))
        XCTAssertEqual(oldNames().count, 2)
        XCTAssertEqual(first.history.ticks, store().history.ticks)
    }

    func testChangingTicksOrFileOrDayInvalidatesPreview() throws {
        var day = "2027-01-05"
        let first = PlanStore(documents: documents, support: root.appendingPathComponent("Support"),
            today: { day })
        try use("Spring", in: first)
        let preview = try Preview(base: first.baseline, replacements: [edit])
        day = "2027-01-06"
        XCTAssertThrowsError(try first.save(preview))
        day = "2027-01-05"
        try first.toggle("w1-thu")
        XCTAssertThrowsError(try first.save(preview))
        XCTAssertThrowsError(try Preview(base: first.baseline, replacements: [edit]))
        try first.toggle("w1-thu")
        let outside = try yaml("Spring") + "\n# Edited elsewhere\n"
        try Data(outside.utf8).write(to: current)
        XCTAssertThrowsError(try first.save(preview))
        XCTAssertEqual(try text(current), outside)
        XCTAssertTrue(oldNames().isEmpty)
    }

    func testUndoProtectsNewTicksAndFailedArchiveStopsSaving() throws {
        let first = store()
        try use("Spring", in: first)
        let preview = try Preview(base: first.baseline, replacements: [edit])
        try Data().write(to: old)
        XCTAssertThrowsError(try first.save(preview))
        XCTAssertEqual(try text(current), try yaml("Spring"))
        try FileManager.default.removeItem(at: old)
        try first.save(preview)
        try first.toggle("w1-thu")
        XCTAssertThrowsError(try first.undo())
        XCTAssertEqual(try text(current), preview.candidate.yaml)
    }

    func testDoubleSessionsAreIndependentAndOptionalOnesDoNotDelayCheckIn() throws {
        let first = store()
        let source = try yaml("Spring")
            .replacingOccurrences(of: "w1-thu\n            day: 2", with: "w1-thu\n            day: 1")
            .replacingOccurrences(of: "w1-sun\n", with: "w1-sun\n            optional: true\n")
        try first.use(first.candidate(at: file(Data(source.utf8))))
        let week = try XCTUnwrap(first.plan?.weeks.first)
        XCTAssertEqual(week.workouts[0].date, week.workouts[1].date)
        try first.toggle("w1-tue")
        XCTAssertNil(first.invitation(on: "2027-01-05"))
        try first.toggle("w1-thu")
        XCTAssertEqual(first.invitation(on: "2027-01-05"), 1)
        XCTAssertNil(first.history.ticks["w1-sun"])
    }

    func testLongPlanAndReviewNotesPreserveTheOriginalSource() throws {
        let first = store()
        let original = try Example.all.first { $0.id == "hm-tri-combo" }!.yaml()
        try first.use(first.candidate(at: file(Data(original.utf8))))
        let next = original + "\n  - week: 21\n    date: \"2026-12-23\"\n    notes: Easy\n"
        let preview = try Preview(base: first.baseline, replacements: [Replacement(old: original, new: next)])
        XCTAssertEqual(preview.changes.count, 1)
        XCTAssertEqual(preview.changes.first?.title, "Review")
        try first.save(preview)
        XCTAssertEqual(try Data(contentsOf: current), Data(next.utf8))
        try first.undo()
        XCTAssertEqual(try Data(contentsOf: current), Data(original.utf8))
    }

    func testThePlanFileShowsOnlyTheLinesAroundAChange() {
        let old = "a:\n  b:\n    c: 1\n    d: 2\n    e: 3\n    f: 4\n    g: 5\n    h: 6\n    i: 7\n    j: 8"
        let new = old.replacingOccurrences(of: "d: 2", with: "d: 3").replacingOccurrences(of: "\n    j: 8", with: "")
        let lines = FileLine.changes(from: old, to: new)
        XCTAssertEqual(lines.map(\.text), ["b:", "  c: 1", "  d: 2", "  d: 3", "  e: 3", "  f: 4", "⋯", "  h: 6", "  i: 7", "  j: 8"])
        XCTAssertEqual(lines.filter { $0.kind == .removed }.map(\.text), ["  d: 2", "  j: 8"])
        XCTAssertEqual(lines.filter { $0.kind == .added }.map(\.text), ["  d: 3"])
    }

    func testNoCoachToolCanFinishAPlanFromReview() async throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-thu")
        let script = Script(.calls(MadeUpAnswer.call("finish_plan")), .calls(MadeUpAnswer.call(
            "propose_change", ["edits": [["old": edit.old, "new": edit.new]]])))
        let review = Review(plans: first, answers: script)
        review.send("Change Thursday")
        await review.work?.value
        XCTAssertNil(review.preview)
        XCTAssertTrue(review.messages.last?.text.contains("history") == true)
        XCTAssertTrue(oldNames().isEmpty)
        XCTAssertEqual(try text(current), try yaml("Spring"))
    }

    func testCheckInsAreForStartedWeeksWithoutOne() async throws {
        let first = store()
        try use("Spring", in: first)
        XCTAssertEqual(first.checkIns(on: "2027-01-03").map(\.number), [])
        XCTAssertEqual(first.checkIns(on: "2027-01-04").map(\.number), [1])
        XCTAssertEqual(first.checkIns(on: "2027-01-20").map(\.number), [3, 2, 1])

        let review = Review(plans: first, answers: Script(.says("Good."), .says("Sure.")))
        // Opening one is not doing it, and only the last one opened gets the reply.
        review.begin(1)
        review.begin(2)
        XCTAssertEqual(first.checkIns(on: "2027-01-20").map(\.number), [3, 2, 1])
        review.send("Easy")
        await review.work?.value
        XCTAssertEqual(first.checkIns(on: "2027-01-20").map(\.number), [3, 1])
        review.send("Can I swap two days?")
        await review.work?.value
        XCTAssertEqual(store().checkIns(on: "2027-01-20").map(\.number), [3, 1])
    }

    func testAWeekOpensForTicksAndCheckInsWhenItStarts() throws {
        var day = "2027-01-03"
        let first = PlanStore(
            documents: documents, support: root.appendingPathComponent("Support"), today: { day })
        try use("Spring", in: first)
        XCTAssertFalse(first.canTick("w1-tue"))
        // Ticked by an earlier version of the app, so it can be unticked.
        for workout in first.plan!.weeks[0].workouts { try first.toggle(workout.id) }
        XCTAssertTrue(first.canTick("w1-tue"))
        XCTAssertNil(first.invitation(on: day))
        try first.toggle("w1-tue")
        XCTAssertFalse(first.canTick("w1-tue"))

        day = "2027-01-04"
        XCTAssertTrue(first.canTick("w1-tue"), "any day of the week")
        XCTAssertTrue(first.canTick("w1-sun"))
        XCTAssertFalse(first.canTick("w2-tue"))
        XCTAssertNil(first.invitation(on: day))
        try first.toggle("w1-tue")
        XCTAssertEqual(first.invitation(on: day), 1)
    }

    func testAnEarlyCheckInIsNotAskedForAgain() async throws {
        let first = store()
        try use("Spring", in: first)
        let review = Review(plans: first, answers: Script(.says("Good.")))
        review.begin(1)
        review.send("Easy so far")
        await review.work?.value
        XCTAssertNil(first.invitation(on: "2027-01-10"))
        XCTAssertEqual(first.invitation(on: "2027-01-17"), 2)
    }

    func testTheSameProblemIsNewsEachTime() async throws {
        let first = store()
        try use("Spring", in: first)
        let call = MadeUpAnswer.call("propose_change", ["edits": [["old": edit.old, "new": edit.new]]])
        let review = Review(plans: first, answers: Script(.fails(.usageLimit), .calls(call)))
        review.send("Rename Thursday")
        await review.work?.value
        XCTAssertNotNil(review.problem)
        XCTAssertEqual(review.news?.text, review.problem)
        review.retry()
        await review.work?.value
        let shown = try XCTUnwrap(review.preview)
        // A file in place of the folder for old plans, so nothing can be saved.
        try Data().write(to: old)
        review.save(shown)
        let problem = try XCTUnwrap(review.problem), heard = review.news
        XCTAssertEqual(heard?.text, problem)
        review.save(shown)
        XCTAssertEqual(review.problem, problem)
        XCTAssertNotEqual(review.news, heard)
    }

    func testAnAnswerForAnotherPlanIsNoNews() async throws {
        let first = store()
        try use("Spring", in: first)
        let gate = Gate()
        let review = Review(plans: first, answers: Script(.opens(MadeUpAnswer.message("Late."), after: 2, gate)))
        review.send("Easy")
        let work = review.work
        for _ in 0..<100 where gate.then == nil { await Task.yield() }
        try use("Summer", in: first)
        try first.remember(Message(id: UUID(), isCoach: true, text: "From before."))
        gate.open()
        await work?.value
        XCTAssertNil(review.news)
    }

    func testCheckInStoppedBeforeItStartsAsksNothing() async throws {
        let first = store()
        try use("Spring", in: first)
        let script = Script(.says("Good."))
        let review = Review(plans: first, answers: script)
        review.send("Easy")
        let work = review.work
        review.stop()
        XCTAssertNil(review.news)
        await work?.value
        XCTAssertEqual(script.questions.count, 0)
    }

    func testRestoreAfterRestartRecoversAndProtectsCompletedWorkouts() throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-thu")
        try Data("broken".utf8).write(to: current)
        let reopened = store()
        XCTAssertNil(reopened.plan)
        try reopened.restore()
        XCTAssertEqual(reopened.history.instance, first.history.instance)
        XCTAssertThrowsError(try Preview(base: reopened.baseline, replacements: [edit]))
        try reopened.toggle("w1-tue")
        XCTAssertEqual(Set(store().history.ticks.keys), ["w1-thu", "w1-tue"])
    }

    func testNewPlanOpensWithoutPrivateStorageAndDoesNotInheritOldTicks() throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-thu")
        let folder = root.appending(path: "Support/Coach")
        let saved = root.appending(path: "Saved")
        try FileManager.default.moveItem(at: folder, to: saved)
        try Data().write(to: folder)
        try use("Spring", in: first)
        XCTAssertTrue(first.historyUnavailable)
        XCTAssertEqual(first.plan?.name, "Spring")
        XCTAssertTrue(first.history.ticks.isEmpty)
        XCTAssertEqual(oldNames().count, 1)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: saved, to: folder)
        let reopened = store()
        XCTAssertFalse(reopened.historyUnavailable)
        XCTAssertTrue(reopened.history.ticks.isEmpty)
        try reopened.toggle("w1-tue")
        XCTAssertEqual(Set(store().history.ticks.keys), ["w1-tue"])
    }

    func testCoordinatedSaveAndUndoThroughDirectoryAlias() throws {
        let alias = root.appending(path: "Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: documents)
        let first = PlanStore(documents: alias, support: root.appending(path: "Support"),
            settings: UserDefaults(suiteName: root.lastPathComponent)!, today: { "2026-12-23" })
        try use("Spring", in: first)
        try first.save(Preview(base: first.baseline, replacements: [edit]))
        XCTAssertTrue(try text(current).contains(edit.new))
        try first.undo()
        XCTAssertEqual(try text(current), try yaml("Spring"))
    }

    func testHistoryCreationFailureCanBeRetriedWithoutRestoringThePlan() throws {
        try Data(yaml("Spring").utf8).write(to: current)
        let folder = root.appending(path: "Support")
        try Data().write(to: folder)
        let first = store()
        XCTAssertEqual(first.plan?.name, "Spring")
        XCTAssertTrue(first.historyUnavailable)
        first.reload()
        XCTAssertTrue(first.historyUnavailable)
        try FileManager.default.removeItem(at: folder)
        first.reload()
        XCTAssertFalse(first.historyUnavailable)
        try first.toggle("w1-thu")
        XCTAssertNotNil(store().history.ticks["w1-thu"])
        XCTAssertTrue(oldNames().isEmpty)
    }

    func testBrokenHistoryNeverBreaksOrReplacesAValidPlan() throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-thu")
        let file = root.appending(path: "Support/Coach/Training.json")
        let good = try Data(contentsOf: file)
        let damaged = Data(good.prefix(8))
        try damaged.write(to: file)
        let reopened = store()
        XCTAssertEqual(reopened.plan?.name, "Spring")
        XCTAssertTrue(reopened.historyUnavailable)
        XCTAssertThrowsError(try reopened.toggle("w1-thu"))
        XCTAssertFalse(reopened.isCurrent(reopened.baseline))
        XCTAssertEqual(try Data(contentsOf: file), damaged)
        try good.write(to: file)
        reopened.reload()
        XCTAssertFalse(reopened.historyUnavailable)
        XCTAssertNotNil(reopened.history.ticks["w1-thu"])
        XCTAssertTrue(oldNames().isEmpty)
    }

    func testUTF8MarkerSurvivesPreviewSaveAndUndo() throws {
        let source = "\u{feff}" + (try yaml("Spring"))
        try Data(source.utf8).write(to: current)
        let first = store()
        XCTAssertTrue(first.isCurrent(first.baseline))
        try first.save(Preview(base: first.baseline, replacements: [edit]))
        let changed = source.replacingOccurrences(of: edit.old, with: edit.new)
        XCTAssertEqual(try Data(contentsOf: current), Data(changed.utf8))
        let reopened = store()
        XCTAssertTrue(reopened.canUndo)
        try reopened.undo()
        XCTAssertEqual(try Data(contentsOf: current), Data(source.utf8))
    }

    func testTickDuringChatKeepsAnswer() async throws {
        let first = store()
        try use("Spring", in: first)
        let gate = Gate()
        let script = Script(.opens(MadeUpAnswer.message("What changed?"), after: 7, gate))
        let review = Review(plans: first, answers: script)
        review.send("Easy")
        for _ in 0..<100 where gate.then == nil { await Task.yield() }
        XCTAssertFalse(review.canBegin)
        guard gate.then != nil else { review.stop(); return XCTFail("Answer did not start") }
        try first.toggle("w1-thu")
        gate.open()
        await review.work?.value
        XCTAssertNil(review.problem)
        XCTAssertTrue(review.canBegin)
        XCTAssertEqual(review.messages.last?.text, "What changed?")
        XCTAssertEqual(script.questions.count, 1)
    }

    func testMixedCallsAskForOneProposal() async throws {
        let first = store()
        try use("Spring", in: first)
        let call = MadeUpAnswer.call("propose_change", ["edits": [["old": edit.old, "new": edit.new]]])
        let guide = MadeUpAnswer.call("read_guide", ["name": "plan-authoring.md"], id: "other")
        let script = Script(.items([guide, call]), .calls(call))
        let review = Review(plans: first, answers: script)
        review.send("Rename Thursday")
        await review.work?.value
        XCTAssertTrue(try script.lastItem(1).contains("propose_change on its own"))
        XCTAssertNotNil(review.preview)
        XCTAssertFalse(review.canBegin)
        review.keep()
        XCTAssertTrue(review.canBegin)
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

    func testExternalRescheduleCannotReuseTicksEvenAfterRestart() throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-tue")
        let moved = try yaml("Spring").replacingOccurrences(of: "2027-01-04", with: "2027-04-05")
        try Data(moved.utf8).write(to: current)
        for _ in 0..<2 {
            guard case .broken(let problems, true) = store().state else { return XCTFail() }
            XCTAssertEqual(problems.first?.code, "history_conflict")
            XCTAssertEqual(problems.dropFirst().map(\.path), ["Week 1 · Jan 5 · 6 x 1 min run"])
            XCTAssertEqual(try text(current), moved)
        }
        let again = store()
        try again.restore()
        XCTAssertEqual(again.history.ticks, first.history.ticks)
        XCTAssertEqual(try text(current), try yaml("Spring"))
        XCTAssertEqual(try text(old.appending(path: XCTUnwrap(oldNames().first))), moved)
    }

    func testUnavailableHistoryDoesNotAdvanceTheLastGoodPlan() throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-thu")
        let history = root.appending(path: "Support/Coach/Training.json")
        let saved = try Data(contentsOf: history)
        try Data().write(to: history)
        let edited = try yaml("Spring").replacingOccurrences(of: edit.old, with: edit.new)
        try Data(edited.utf8).write(to: current)
        let again = store()
        XCTAssertTrue(again.historyUnavailable)
        XCTAssertNotNil(again.plan)
        try saved.write(to: history)
        again.reload()
        guard case .broken(_, true) = again.state else { return XCTFail() }
        try again.restore()
        XCTAssertEqual(try text(current), try yaml("Spring"))
        XCTAssertEqual(again.history.ticks, first.history.ticks)
    }

    func testExternalFutureEditKeepsExistingHistory() throws {
        let first = store()
        try use("Spring", in: first)
        try first.toggle("w1-tue")
        let edited = try yaml("Spring").replacingOccurrences(of: edit.old, with: edit.new)
        try Data(edited.utf8).write(to: current)
        first.reload()
        XCTAssertEqual(first.yaml, edited)
        XCTAssertNotNil(first.plan)
        XCTAssertEqual(store().history.ticks, first.history.ticks)
    }

    func testFilesCanCorrectEarlierDaysThatAreNotTicked() throws {
        func later() -> PlanStore {
            PlanStore(documents: documents, support: root.appendingPathComponent("Support"),
                today: { "2027-01-20" })
        }
        let first = later()
        try use("Spring", in: first)
        try first.toggle("w1-tue")
        try first.ask(about: 1)
        try first.remember(Message(id: UUID(), isCoach: false, text: "I walked on Thursday."))
        let edited = try yaml("Spring").replacingOccurrences(of: "6 x 1 min run again", with: "Walked")
        try Data(edited.utf8).write(to: current)
        let again = later()
        XCTAssertEqual(again.yaml, edited)
        XCTAssertNotNil(again.plan)
        XCTAssertEqual(again.history.ticks, first.history.ticks)
        XCTAssertEqual(again.history.messages?.count, 1)
    }

    func testAUselessLastGoodCopyDoesNotBlockAnEdit() throws {
        let lastGood = root.appending(path: "Support/Last good plan.yaml")
        let edited = try yaml("Spring").replacingOccurrences(of: edit.old, with: edit.new)
        for isMissing in [true, false] {
            let first = store()
            try use("Spring", in: first)
            try first.toggle("w1-thu")
            // An older version of the app may have accepted what this one doesn't.
            try isMissing ? FileManager.default.removeItem(at: lastGood)
                : Data("schema_version: 1".utf8).write(to: lastGood)
            try Data(edited.utf8).write(to: current)
            let again = store()
            XCTAssertNotNil(again.plan)
            XCTAssertEqual(again.history.ticks, first.history.ticks)
            XCTAssertEqual(try text(lastGood), edited)
        }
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
