import XCTest

@testable import Paicer

final class WeekChoiceTests: XCTestCase {
    private func week(selected: Int, from lastDay: String, to today: String) throws -> Int {
        let plan = try Example.all[1].load()  // week 2 is Mar 2 – 8
        return weekAfterReturning(
            selected: selected, lastDay: lastDay, today: today, lastPlan: plan.id, plan: plan)
    }

    /// A broken file was fixed, or another plan was put in its place.
    func testAPlanThatWasNotThereShowsTheCurrentWeek() throws {
        let plan = try Example.all[1].load()
        for lastPlan in [nil, "first-5k"] {
            XCTAssertEqual(
                weekAfterReturning(
                    selected: 0, lastDay: "2026-03-05", today: "2026-03-05", lastPlan: lastPlan,
                    plan: plan),
                1)
        }
    }

    func testOnTheSameDayTheChosenWeekStays() throws {
        XCTAssertEqual(try week(selected: 7, from: "2026-03-05", to: "2026-03-05"), 7)
    }

    func testANewDayShowsTheCurrentWeek() throws {
        XCTAssertEqual(try week(selected: 7, from: "2026-03-05", to: "2026-03-06"), 1)
    }

    func testMondayShowsTheNextWeek() throws {
        XCTAssertEqual(try week(selected: 1, from: "2026-03-08", to: "2026-03-09"), 2)
    }

    /// The file may have been swapped for a shorter plan.
    func testTheChosenWeekAlwaysExists() throws {
        XCTAssertEqual(try week(selected: 30, from: "2026-03-05", to: "2026-03-05"), 20)
    }
}
