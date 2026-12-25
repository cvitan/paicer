import XCTest

@testable import Paicer

final class DayTests: XCTestCase {
    func testLabels() {
        XCTAssertEqual(Day.label("2026-03-05", dated: true), "Thu 5")
        XCTAssertEqual(Day.label("2026-03-05", dated: false), "Thu")
        XCTAssertEqual(Day.label("2027-01-31", dated: true), "Sun 31")
        XCTAssertEqual(Day.label(nil, dated: true), "Any day")
    }

    /// Run with `-testLanguage th -testRegion TH` or `ar` and `SA` as well: those
    /// phones count years or write digits differently.
    func testTheDayChangesAtLocalMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        // The clocks go forward on this day, so midnight is at UTC-5, then UTC-4.
        let midnight = Date(timeIntervalSince1970: 1_773_028_800)
        XCTAssertEqual(Day.iso(midnight.addingTimeInterval(-60), in: zone), "2026-03-08")
        XCTAssertEqual(Day.iso(midnight, in: zone), "2026-03-09")
    }

    func testTheCurrentWeek() throws {
        let plan = try Plan.read(savedPlan("example hm-tri-combo"))
        for (day, week) in [
            ("2026-02-22", 0), ("2026-02-23", 0), ("2026-03-02", 1), ("2026-03-08", 1),
            ("2026-03-09", 2), ("2026-07-19", 20), ("2026-07-20", 20), ("2030-01-01", 20),
        ] {
            XCTAssertEqual(plan.currentWeek(on: day), week, day)
        }
    }

    func testWorkoutsInDayOrder() {
        let workouts = [("a", nil), ("b", "2026-03-07"), ("c", "2026-03-03"), ("d", "2026-03-07"), ("e", nil)]
            .map { id, date in
                Workout(
                    id: id, name: id, description: "", sport: "Run", keyFact: nil, optional: false,
                    date: date, content: .none, strategy: nil
                )
            }
        let week = Week(
            number: 1, description: "", start: "2026-03-02", end: "2026-03-08", dates: "",
            workouts: workouts
        )
        XCTAssertEqual(week.inDayOrder.map(\.id), ["c", "b", "d", "a", "e"])
        // Two for any day are not for the same day.
        XCTAssertEqual(week.days.map { $0.map(\.id) }, [["c"], ["b", "d"], ["a"], ["e"]])
    }
}
