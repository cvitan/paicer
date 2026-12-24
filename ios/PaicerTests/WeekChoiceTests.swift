import XCTest

@testable import Paicer

final class WeekChoiceTests: XCTestCase {
    private func week(selected: Int, from lastDay: String, to today: String) throws -> Int {
        let plan = try Example.all[1].load()  // week 2 is Mar 2 – 8
        return weekAfterReturning(selected: selected, lastDay: lastDay, today: today, plan: plan)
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
