import XCTest

@testable import Paicer

@MainActor
final class BuildTimesTests: XCTestCase {
    private var time = Duration.zero

    private func times() -> BuildTimes { BuildTimes { [unowned self] in time } }

    func testABuildIsMeasuredFromTheTap() async {
        let times = times()
        time = .seconds(100)
        times.tapped()
        times.asks()
        times.retries()
        time += .seconds(2)
        times.receives(draft: false)
        time += .seconds(1)
        times.answered(.searchExercises, tokens: 20)

        times.asks()
        time += .seconds(3)
        times.receives(draft: true)
        time += .seconds(4)
        times.receives(draft: true)
        times.hasWeek()
        time += .seconds(5)
        times.hasWeek()
        times.answered(.writeDraft, tokens: 2800)
        await times.phone { time += .seconds(1) }
        times.checked(failed: true)

        times.asks()
        time += .seconds(2)
        times.answered(.editDraft, tokens: nil)
        times.checked(failed: false)
        times.isValid()
        time += .seconds(1)
        times.opens()

        XCTAssertEqual(
            times.requests,
            [
                .init(
                    tool: "search_exercises", firstAnswer: .seconds(2), end: .seconds(3),
                    outputTokens: 20, retries: 1),
                .init(
                    tool: "write_draft", firstAnswer: .seconds(3), end: .seconds(12),
                    outputTokens: 2800),
                .init(tool: "edit_draft", firstAnswer: .seconds(2), end: .seconds(2)),
            ])
        XCTAssertEqual(times.firstDraft, .seconds(6))
        XCTAssertEqual(times.firstWeek, .seconds(10))
        XCTAssertEqual(times.valid, .seconds(18))
        XCTAssertEqual(times.opened, .seconds(19))
        XCTAssertEqual(times.onPhone, .seconds(1))
        XCTAssertEqual(times.failedChecks, 1)
        XCTAssertEqual(times.corrections, 1)
        XCTAssertTrue(times.report.contains("output tokens 2820"), times.report)

        times.tapped()
        XCTAssertEqual(times.requests, [])
        XCTAssertNil(times.opened)
    }

    func testWritingAheadCountsButTheWaitStartsWithTheTap() {
        let times = times()
        times.startsAhead()
        times.asks()
        time = .seconds(4)
        times.receives(draft: true)
        time = .seconds(10)
        times.tapped()
        XCTAssertEqual(times.firstDraft, .seconds(-6))
        times.hasWeek()
        time = .seconds(30)
        times.answered(.writeDraft, tokens: 2000)
        times.isValid()
        XCTAssertEqual(times.firstWeek, .zero)
        XCTAssertEqual(times.valid, .seconds(20))
        XCTAssertEqual(times.requests.map(\.end), [.seconds(30)])
        XCTAssertTrue(times.report.contains("written ahead 10.00"), times.report)
    }

    func testADraftNobodyWantedIsNotLogged() {
        var reports: [String] = []
        let times = BuildTimes(now: { .zero }, log: { reports.append($0) })
        times.startsAhead()
        times.asks()
        times.ended()
        times.forget()
        XCTAssertEqual(reports, [])
        XCTAssertEqual(times.requests, [])
    }

    func testAFinishedBuildIsLoggedOnce() {
        var reports: [String] = []
        let times = BuildTimes(now: { .zero }, log: { reports.append($0) })
        times.tapped()
        times.ended()
        XCTAssertEqual(reports.count, 1, "a build that stopped")
        times.goesOn()
        times.isValid()
        times.ended()
        times.opens()
        times.opens()
        XCTAssertEqual(reports.count, 2)
        XCTAssertFalse(reports[1].contains("opened -"), reports[1])
    }

    func testNothingCountsOutsideABuild() async {
        let times = times()
        times.asks()
        times.answered(.searchExercises, tokens: 5)
        times.checked(failed: true)
        times.hasWeek()
        times.goesOn()
        await times.phone { time += .seconds(1) }
        XCTAssertEqual(times.requests, [])
        XCTAssertNil(times.firstWeek)
        XCTAssertEqual(times.failedChecks + times.continued, 0)
        XCTAssertEqual(times.onPhone, .zero)
    }
}
