import XCTest

@testable import Paicer

final class BuildProgressTests: XCTestCase {
    private func progress(_ when: String = "9 weeks · Dec 28 – Feb 28", strength: Bool? = true) -> BuildProgress {
        BuildProgress(
            for: Outline(title: "10K", when: when, days: ["Mon: run"], progression: "", hasStrength: strength))
    }

    func testTheLinesFollowWhatHappens() {
        var progress = progress()
        XCTAssertEqual(progress.line, "Choosing your exercises")
        progress.writes(100, weeks: 0, phase: "Base")
        XCTAssertEqual(progress.line, "Designing your workouts")
        progress.writes(20, weeks: 1, phase: "Base")
        XCTAssertEqual(progress.line, "Building your base")
        progress.writes(20, weeks: 4, phase: "Race pace")
        XCTAssertEqual(progress.line, "Adding race pace")
        progress.writes(20, weeks: 8, phase: "Taper")
        XCTAssertEqual(progress.line, "Planning your taper")
        progress.checks()
        XCTAssertEqual(progress.line, "Checking everything")
    }

    func testWithoutStrengthThereAreNoExercises() {
        XCTAssertEqual(progress(strength: false).line, "Designing your workouts")
        XCTAssertEqual(progress(strength: nil).line, "Getting ready")
        var searching = progress(strength: nil)
        searching.searches()
        XCTAssertEqual(searching.line, "Choosing your exercises")
    }

    func testPhasesHaveTheirOwnNames() {
        let lines = [
            "Base building": "Building your base", "Foundation": "Building your base",
            "Taper and race": "Planning your taper", "Race week": "Planning your race week",
            "Race preparation": "Preparing for your race",
            "Peak": "Planning your peak", "Race-specific build": "Adding race pace", "Deload": "Planning your recovery",
            "Hills & strength": "Planning “Hills & strength”",
            "A very long name that would never fit on one line": "Planning the next weeks",
        ]
        for (name, line) in lines { XCTAssertEqual(BuildProgress.line(for: name), line) }
    }

    func testTheFirstWeekTakesAboutHalfAndItNeverGoesBack() {
        var progress = progress(), last = 0.0
        for length in stride(from: 0, through: 4000, by: 100) {
            progress.writes(length, weeks: 0, phase: "Base")
            XCTAssertGreaterThanOrEqual(progress.share, last)
            last = progress.share
        }
        XCTAssertLessThan(last, 0.5)
        progress.writes(0, weeks: 1, phase: "Base")
        XCTAssertEqual(progress.share, 0.48, accuracy: 0.05)
        progress.writes(0, weeks: 8, phase: "Taper")
        XCTAssertEqual(progress.share, 0.87, accuracy: 0.05)
        progress.checks()
        XCTAssertEqual(progress.share, 0.93, accuracy: 0.01)
        // Written again after the check.
        progress.writes(0, weeks: 1, phase: "Base")
        XCTAssertEqual(progress.share, 0.93, accuracy: 0.01)
        XCTAssertEqual(progress.line, "Checking everything")
        progress.finishes()
        XCTAssertEqual(progress.share, 1)
    }

    func testTheLengthComesFromTheOutline() {
        func share(_ when: String) -> Double {
            var progress = progress(when)
            progress.writes(0, weeks: 4, phase: nil)
            return progress.share
        }
        XCTAssertEqual(share("Dec 28 – Feb 28 · 9 weeks"), share("9 weeks"))
        XCTAssertEqual(share("9-week plan"), share("9 weeks"))
        XCTAssertGreaterThan(share("5 weeks"), share("20 weeks"))
        // Unknown or wrong lengths still leave room for the check.
        for when in ["", "2 weeks", "until spring", "900 weeks"] { XCTAssertLessThan(share(when), 0.94) }
    }

    func testTheBlocksMoveSteadily() {
        var pace = Pace()
        for _ in 1...6 { pace.tick(toward: 0) }
        XCTAssertGreaterThan(pace.shown, 0.02, "something moves before the first answer")
        for _ in 1...500 { pace.tick(toward: 0) }
        XCTAssertLessThan(pace.shown, 0.1, "but it waits for real progress")

        // A draft that was already half written.
        for _ in 1...6 { pace.tick(toward: 0.6) }
        XCTAssertGreaterThan(pace.shown, 0.45)
        XCTAssertLessThan(pace.shown, 0.6)
        for _ in 1...500 { pace.tick(toward: 0.99) }
        XCTAssertLessThan(pace.shown, 1, "only a finished plan is complete")
        pace.tick(toward: 1)
        XCTAssertEqual(pace.shown, 1)
    }

    func testAnInterruptedPlanShowsWhatIsThere() {
        var pace = Pace()
        pace.rest(at: 0.6)
        XCTAssertEqual(pace.shown, 0.6, "also when it is opened again")
        pace.rest(at: 0.4)
        XCTAssertEqual(pace.shown, 0.6)
    }
}
