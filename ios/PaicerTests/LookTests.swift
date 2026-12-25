import SwiftUI
import XCTest

@testable import Paicer

final class LookTests: XCTestCase {
    func testOptionalWorkoutsCountWithoutChangingTheGoal() throws {
        let workouts = try Example.all[1].load().weeks[1].workouts
        let ride = try XCTUnwrap(workouts.first(where: \.optional))
        let required = workouts.filter { !$0.optional }
        var ticks = [ride.id: Date()]
        func progress() -> WeekProgress { WeekProgress(workouts: workouts, ticks: ticks) }

        XCTAssertEqual(progress().label, "1 workout complete")
        XCTAssertEqual(progress().required, 4)
        XCTAssertEqual(progress().requiredDone, 0)
        XCTAssertEqual(WeekProgress(workouts: [ride], ticks: ticks).required, 0)
        for workout in required { ticks[workout.id] = Date() }
        XCTAssertEqual(progress().label, "5 workouts complete")
        XCTAssertEqual(progress().requiredDone, 4)
        ticks[ride.id] = nil
        XCTAssertEqual(progress().label, "4 workouts complete")
        XCTAssertEqual(progress().requiredDone, 4)
        XCTAssertEqual(WeekProgress(workouts: required, ticks: ticks).label, "4 of 4 workouts complete")
    }

    private func one(_ name: String, _ sets: Int, _ text: String) -> ExerciseBlock {
        ExerciseBlock(sets: sets, exercises: [Exercise(name: name, text: text)])
    }

    func testSetsOfOneExerciseShareACard() {
        let press = [one("Press", 1, "5 @ 30"), one("Press", 1, "5 @ 35"), one("Press", 2, "5 @ 40")]
        let superset = ExerciseBlock(sets: 2, exercises: [Exercise(name: "Row", text: "8"), Exercise(name: "Press", text: "8")])
        let blocks = press + [one("Row", 3, "8 reps"), superset, one("Press", 1, "10")]
        XCTAssertEqual(
            exerciseCards(blocks),
            [press, [one("Row", 3, "8 reps")], [superset], [one("Press", 1, "10")]])
        XCTAssertEqual(exerciseCards([]), [])
    }

    /// 4.5 is what small text needs. The pairs come from docs/brand.
    @MainActor
    func testTextCanBeReadInLightAndDark() {
        let pairs: [(String, Color, Color)] = [
            ("ink on page", .ink, .page), ("ink on card", .ink, .card),
            ("ink on raised", .ink, .raised), ("muted on page", .muted, .page),
            ("muted on card", .muted, .card), ("muted on raised", .muted, .raised),
            ("accent on page", .accent, .page), ("accent on card", .accent, .card),
            ("accent on raised", .accent, .raised), ("data on raised", .data, .raised),
            ("data on card", .data, .card), ("main button", .onMainButton, .mainButton),
        ]
        for style in [UIUserInterfaceStyle.light, .dark] {
            for (name, text, background) in pairs {
                let ratio = contrast(text, background, style)
                XCTAssertGreaterThan(ratio, 4.5, "\(name), \(style == .dark ? "dark" : "light")")
            }
        }
    }

    private func contrast(_ one: Color, _ other: Color, _ style: UIUserInterfaceStyle) -> Double {
        let light = [one, other].map { color -> Double in
            var red = 0.0 as CGFloat, green = red, blue = red
            UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
                .getRed(&red, green: &green, blue: &blue, alpha: nil)
            let linear = [red, green, blue].map { part -> Double in
                let part = Double(part)
                return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }.sorted()
        return (light[1] + 0.05) / (light[0] + 0.05)
    }
}
