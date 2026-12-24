import Foundation
import XCTest

import PaicerCore

/// The answers every language must give. `scripts/save_cases.py` writes them.
/// A simulator can read them straight from the checkout. The app's tests carry
/// them along, because a phone cannot.
final class CasesTests: XCTestCase {
    private typealias Object = [String: Any]

    private func cases(_ name: String) throws -> [Object] {
        let root = (1...5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in
            url.deletingLastPathComponent()
        }
        let file = Bundle(for: CasesTests.self).url(forResource: name, withExtension: nil)
            ?? root.appendingPathComponent("core/tests/cases/\(name)")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [Object])
    }

    private func parsed(_ json: String) throws -> Any {
        try JSONSerialization.jsonObject(with: Data(json.utf8))
    }

    /// Compares as JSON text, because Swift calls `true` and `1` equal.
    private func same(_ one: Any?, _ other: Any?) -> Bool {
        let text = { (value: Any?) in
            try? JSONSerialization.data(withJSONObject: [value ?? NSNull()], options: .sortedKeys)
        }
        return text(one) != nil && text(one) == text(other)
    }

    /// Take every `computed` out of a plan, noting where it was.
    private func split(_ node: Any, _ path: String, _ found: inout Object) {
        if let rows = node as? Object {
            for (key, value) in rows {
                if key == "computed" { found[path] = value } else { split(value, "\(path).\(key)", &found) }
            }
        } else if let rows = node as? [Any] {
            for (index, value) in rows.enumerated() { split(value, "\(path)[\(index)]", &found) }
        }
    }

    func testEverySavedCheckMatches() throws {
        let cases = try cases("checks.json")
        XCTAssertGreaterThan(cases.count, 300)
        for row in cases {
            let yaml = try XCTUnwrap(row["yaml"] as? String)
            XCTAssertTrue(same(try parsed(checkPlan(yaml: yaml)), row["errors"]), "\(row["name"]!)")
        }
    }

    func testEverySavedPlanOpensTheSame() throws {
        let cases = try cases("opened.json")
        XCTAssertGreaterThan(cases.count, 50)
        for row in cases {
            let yaml = try XCTUnwrap(row["yaml"] as? String)
            let opened = try XCTUnwrap(parsed(openPlan(yaml: yaml)) as? Object)
            XCTAssertTrue(same(opened["errors"], []), "\(row["name"]!)")
            var computed: Object = [:]
            split(try XCTUnwrap(opened["plan"]), "$", &computed)
            XCTAssertTrue(same(computed, row["computed"]), "\(row["name"]!)")
        }
    }

    func testEverySavedWeekShowsTheSame() throws {
        for row in try cases("opened.json") {
            let yaml = try XCTUnwrap(row["yaml"] as? String)
            for (scope, want) in try XCTUnwrap(row["show"] as? Object) {
                let numbers = scope.dropFirst().split(separator: "d").compactMap { UInt64($0) }
                let day = numbers.count > 1 ? numbers[1] : nil
                let shown = try parsed(showPlan(yaml: yaml, week: numbers[0], day: day)) as? Object
                XCTAssertTrue(same(shown?["errors"], []), "\(row["name"]!) \(scope)")
                XCTAssertTrue(same(shown?["result"], want), "\(row["name"]!) \(scope)")
            }
        }
    }

    func testEverySavedDraftHasTheSameWeeks() throws {
        let plans = try cases("opened.json")
        let drafts = try cases("drafted.json")
        XCTAssertGreaterThan(drafts.count, 5)
        for row in drafts {
            let plan = try XCTUnwrap(plans.first { $0["name"] as? String == row["plan"] as? String })
            let yaml = try XCTUnwrap(plan["yaml"] as? String)
            let start = { (count: Any?) in
                String(String.UnicodeScalarView(yaml.unicodeScalars.prefix(count as? Int ?? 0)))
            }
            let found = try parsed(
                draftedPlan(yaml: start(row["cut"]), complete: row["complete"] as? Bool ?? false))
            let want: Object = ["text": start(row["text"]), "weeks": row["weeks"] ?? []]
            XCTAssertTrue(same(found, want), "\(row["plan"]!) \(row["cut"]!)")
        }
    }

    func testOddTextGivesAProblem() throws {
        for text in ["", "\0", "&a [*a]", String(repeating: "[", count: 5000), "\"%\u{a0}\n--- .2"] {
            let problems = try XCTUnwrap(parsed(checkPlan(yaml: text)) as? [Object])
            XCTAssertFalse(problems.isEmpty)
            XCTAssertFalse(problems.contains { $0["code"] as? String == "internal_error" })
        }
    }

    /// Apps check plans away from the main thread, where the stack is small.
    func testTheDeepestPlanFitsABackgroundThread() throws {
        let repeats = String(repeating: "{repeat: 2, steps: [", count: 44)
            + "{type: work, manual: true}" + String(repeating: "]}", count: 44)
        let yaml = """
            schema_version: 1
            plan: {id: a, name: A, start_date: "2026-01-05", training_days: [1], units: metric, overview: O}
            phases: [{phase: 1, name: A, description: A, weeks: [{week: 1, description: A, workouts: \
            [{id: a, day: 1, type: swim, name: A, description: A, steps: [\(repeats)]}]}]}]
            """
        let done = expectation(description: "checked")
        var problems = ""
        let thread = Thread {
            problems = checkPlan(yaml: yaml)
            done.fulfill()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        wait(for: [done], timeout: 10)
        XCTAssertEqual(problems, "[]")
    }

    func testTheComparisonTellsTrueFromOne() {
        XCTAssertFalse(same(["a": true], ["a": 1]))
        XCTAssertTrue(same(["a": 1, "b": NSNull()], ["b": NSNull(), "a": 1]))
    }

    func testExercisesAndUnits() {
        XCTAssertEqual(searchExercises(term: "").count, 1846)
        XCTAssertEqual(exerciseCategories().map(\.count).reduce(0, +), 1846)
        XCTAssertTrue(exercisesIn(category: "Squat").contains("air_squat"))
        XCTAssertEqual(suggest(value: "air_squats", options: searchExercises(term: "")), "air_squat")
        XCTAssertNil(suggest(value: "zzzz", options: searchExercises(term: "")))
        XCTAssertEqual(convert(value: 1, from: "mi", to: "m"), 1609.344)
        XCTAssertNil(convert(value: 1, from: "kg", to: "m"))
    }
}
