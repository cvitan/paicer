import XCTest

@testable import Paicer

/// Plans from the core's saved cases, by name.
func savedPlans() throws -> [(name: String, yaml: String)] {
    struct Case: Decodable { let name, yaml: String }
    let file = Bundle(for: PlanTests.self).url(forResource: "opened.json", withExtension: nil)
    let data = try Data(contentsOf: XCTUnwrap(file))
    return try JSONDecoder().decode([Case].self, from: data).map { ($0.name, $0.yaml) }
}

func savedPlan(_ name: String) throws -> String {
    try XCTUnwrap(savedPlans().first { $0.name == name }).yaml
}

final class PlanTests: XCTestCase {
    private func workout(_ name: String, in plan: Plan) throws -> Workout {
        try XCTUnwrap(plan.weeks.flatMap(\.workouts).first { $0.name == name })
    }

    func testEverySavedPlanCanBeRead() throws {
        for (name, yaml) in try savedPlans() {
            XCTAssertNoThrow(try Plan.read(yaml), name)
        }
    }

    func testAPlanKeepsItsOutline() throws {
        let plan = try Plan.read(savedPlan("example hm-tri-combo"))
        XCTAssertEqual(plan.weeks.map(\.number), Array(1...21))
        XCTAssertEqual(plan.phases.first?.number, 1)
        XCTAssertEqual(plan.phases.first?.dates, "Feb 23 – Mar 29")
        XCTAssertEqual(plan.weeks[1].dates, "Mar 2 – 8")
        XCTAssertEqual(plan.weeks[1].start, "2026-03-02")
        XCTAssertEqual(plan.weeks[1].end, "2026-03-08")
        XCTAssertFalse(plan.overview.isEmpty)
    }

    func testAWorkoutHasItsSteps() throws {
        let week = try Plan.read(savedPlan("example hm-tri-combo")).weeks[1]
        let tempo = try XCTUnwrap(week.workouts.first { $0.name == "Tempo 2x15 min" })
        XCTAssertEqual(tempo.sport, "Run")
        XCTAssertEqual(tempo.date, "2026-03-05")
        XCTAssertEqual(tempo.keyFact, "5:10–5:40 per km")
        XCTAssertFalse(tempo.optional)
        XCTAssertEqual(tempo.content, .steps([
            .one(label: "Warm-up", text: "2 km · heart rate zone 2"),
            .repeats(2, [
                .one(label: "15 min", text: "5:10–5:40 per km"),
                .one(label: "Recovery", text: "3 min"),
            ]),
            .one(label: "Cool-down", text: "2 km · heart rate zone 2"),
        ]))
    }

    func testAWeekShowsWhichSportsAndOnlyKeyFacts() throws {
        let plan = try Plan.read(savedPlan("example hm-tri-combo"))
        let week = plan.weeks[14]
        XCTAssertEqual(week.days.map { $0.map(\.name) }, [
            ["Session #7 2500 m"], ["Bike TT 20 km"], ["Session #4 2000 m", "Best Effort 10 km"],
            ["Track Session #1"], ["Open Water 1000 m"], ["Brick 25 km Bike + 5 km Run"],
        ])
        XCTAssertEqual(
            week.days.flatMap { $0 }.map(\.sports),
            [["Swim"], ["Bike"], ["Swim"], ["Run"], ["Track"], ["Swim"], ["Bike", "Run"]])
        let swim = week.days[2][0]
        XCTAssertNil(swim.keyFact, "its description only repeats the distance")
        XCTAssertEqual(swim.spoken(day: "Today"), "Today, Session #4 2000 m, Swim")
        let brick = week.days[5][0]
        XCTAssertEqual(brick.spoken(day: "Sun 7"), "Sun 7, Brick 25 km Bike + 5 km Run, Brick, Bike + Run")
    }

    func testEverySportHasAnIcon() {
        for sport in ["Run", "Track", "Bike", "Swim", "Strength", "Brick", "Race"] {
            switch SportIcon.name(sport) {
            case .symbol(let name): XCTAssertNotNil(UIImage(systemName: name), sport)
            case .asset(let name): XCTAssertNotNil(UIImage(named: name), sport)
            }
        }
    }

    func testEveryOtherKindOfWorkout() throws {
        let plan = try Plan.read(savedPlan("many kinds of workout"))
        XCTAssertEqual(try workout("Extra", in: plan).content, .none)
        XCTAssertTrue(try workout("Extra", in: plan).optional)
        XCTAssertNil(try workout("Extra", in: plan).date)
        XCTAssertEqual(try workout("Brick", in: plan).content, .legs([
            Leg(sport: "Bike", steps: [.one(label: "1 h", text: "RPE 5")]),
            Leg(sport: "Run", steps: [.repeats(2, [.one(label: "1 km", text: "RPE 6")])]),
        ]))
        guard case .exercises(let blocks) = try workout("Lift", in: plan).content else {
            return XCTFail("no exercises")
        }
        XCTAssertEqual(blocks.map(\.sets), [3, 1, 2, 1])
        XCTAssertEqual(blocks.map(\.exercises.count), [1, 1, 2, 2])
        XCTAssertEqual(blocks[0].exercises[0].text, "8 reps @ RPE 7")
        XCTAssertEqual(
            try workout("Race", in: plan).strategy,
            RaceStrategy(
                rule: "Hold back", cap: "HR cap 165 until mile 10, then lift and push.",
                target: nil, notes: nil
            )
        )
    }

    func testAPlanWithAProblemSaysWhatIsWrong() throws {
        let yaml = try savedPlan("example first-5k")
            .replacingOccurrences(of: "  units: metric", with: "  units: metres")
        XCTAssertThrowsError(try Plan.read(yaml)) { error in
            let problems = (error as? PlanProblems)?.problems ?? []
            XCTAssertEqual(problems.map(\.path), ["$.plan.units"])
            XCTAssertNotEqual(problems.first?.code, "cannot_show")
        }
    }

    /// The core counts further than Swift does.
    func testAPlanSwiftCannotHoldGivesAProblem() throws {
        let yaml = try savedPlan("example first-5k")
            .replacingOccurrences(of: "repeat: 7", with: "repeat: 99999999999999999999")
        XCTAssertThrowsError(try Plan.read(yaml)) { error in
            let problems = (error as? PlanProblems)?.problems
            XCTAssertEqual(problems?.map(\.code), ["cannot_show"])
            XCTAssertEqual(problems?.map(\.message), ["Paicer can't show this plan."])
        }
    }
}
