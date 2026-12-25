import Foundation
import PaicerCore

/// Something wrong with a plan, in the core's words.
struct Problem: Decodable, Equatable {
    let code, path, message: String
}

struct PlanProblems: Error, Equatable {
    let problems: [Problem]
}

/// A plan as the core opened it. Every date and step text here was worked out
/// by the core, so this file only gives them Swift names.
struct Plan: Equatable {
    let id, name, overview: String
    let phases: [Phase]

    var weeks: [Week] { phases.flatMap(\.weeks) }

    /// Check a plan's YAML text and open it. Throws `PlanProblems`.
    static func read(_ yaml: String) throws -> Plan {
        let answer: Answer
        do {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            answer = try decoder.decode(Answer.self, from: Data(openPlan(yaml: yaml).utf8))
        } catch {
            throw cannotShow
        }
        guard answer.errors.isEmpty else { throw PlanProblems(problems: answer.errors) }
        guard let opened = answer.plan else { throw cannotShow }
        return Plan(
            id: opened.plan.id, name: opened.plan.name, overview: opened.plan.overview,
            phases: opened.phases.map(\.shown)
        )
    }

    private static let cannotShow = PlanProblems(problems: [
        Problem(code: "cannot_show", path: "$", message: "Paicer can't show this plan.")
    ])
}

struct Phase: Equatable {
    let number: Int
    let name, description, dates: String
    let weeks: [Week]
}

struct Week: Equatable {
    let number: Int
    /// `start` and `end` look like 2026-03-02, `dates` like Mar 2 – 8.
    let description, start, end, dates: String
    let workouts: [Workout]
}

struct Workout: Equatable, Identifiable {
    let id, name, description, sport: String
    /// Such as a pace. None when only the description says what it is about.
    let keyFact: String?
    let optional: Bool
    /// Like 2026-03-05. None when it can be done on any day.
    let date: String?
    let content: Content
    let strategy: RaceStrategy?

    enum Content: Equatable {
        case none, steps([Step]), legs([Leg]), exercises([ExerciseBlock])
    }

    /// Each sport once, so a brick has more than one.
    var sports: [String] {
        guard case .legs(let legs) = content, !legs.isEmpty else { return [sport] }
        return legs.map(\.sport).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Everything a row in Week shows, for VoiceOver.
    func spoken(day: String) -> String {
        [day, name, optional ? "Optional" : nil, sport, keyFact].compactMap { $0 }
            .joined(separator: ", ")
    }
}

indirect enum Step: Equatable {
    case one(label: String, text: String)
    case repeats(Int, [Step])
}

struct Leg: Equatable {
    let sport: String
    let steps: [Step]
}

/// One exercise, or several that alternate as a superset.
struct ExerciseBlock: Equatable {
    let sets: Int
    let exercises: [Exercise]
}

struct Exercise: Equatable {
    let name, text: String
}

struct RaceStrategy: Equatable {
    let rule, cap: String
    let target, notes: String?
}

// MARK: - The core's JSON

private struct Answer: Decodable {
    let errors: [Problem]
    let plan: OpenedPlan?
}

private struct OpenedPlan: Decodable {
    struct Details: Decodable { let id, name, overview: String }
    let plan: Details
    let phases: [OpenedPhase]
}

private struct OpenedPhase: Decodable {
    struct Computed: Decodable { let dates: String }
    let phase: Int
    let name, description: String
    let weeks: [OpenedWeek]
    let computed: Computed
}

private struct OpenedWeek: Decodable {
    struct Computed: Decodable { let start, end, dates: String }
    let week: Int
    let description: String
    let workouts: [OpenedWorkout]
    let computed: Computed
}

private struct OpenedWorkout: Decodable {
    struct Computed: Decodable {
        let date, keyFact: String?
        let sport: String
    }
    let id, name, description: String
    let optional: Bool?
    let steps: [OpenedStep]?
    let legs: [OpenedLeg]?
    let exercises: [OpenedBlock]?
    let raceStrategy: OpenedStrategy?
    let computed: Computed
}

private struct OpenedStep: Decodable {
    struct Computed: Decodable { let label, text: String }
    let `repeat`: Int?
    let steps: [OpenedStep]?
    let computed: Computed?
}

private struct OpenedLeg: Decodable {
    let sport: String
    let steps: [OpenedStep]
}

private struct OpenedBlock: Decodable {
    struct Computed: Decodable { let name, text: String }
    let sets: Int?
    let superset: [OpenedBlock]?
    let computed: Computed?
}

private struct OpenedStrategy: Decodable {
    struct Computed: Decodable { let capRelease: String }
    let hrCap: Double
    let oneLiner: String
    let targetTime, targetPace, notes: String?
    let computed: Computed
}

private extension OpenedPhase {
    var shown: Phase {
        Phase(
            number: phase, name: name, description: description, dates: computed.dates,
            weeks: weeks.map(\.shown)
        )
    }
}

private extension OpenedWeek {
    var shown: Week {
        Week(
            number: week, description: description, start: computed.start, end: computed.end,
            dates: computed.dates, workouts: workouts.map(\.shown)
        )
    }
}

private extension OpenedWorkout {
    var shown: Workout {
        let content: Workout.Content
        if let steps {
            content = .steps(steps.map(\.shown))
        } else if let legs {
            content = .legs(legs.map { leg in
                Leg(sport: leg.sport.capitalized, steps: leg.steps.map(\.shown))
            })
        } else if let exercises {
            content = .exercises(exercises.map(\.shown))
        } else {
            content = .none
        }
        return Workout(
            id: id, name: name, description: description, sport: computed.sport,
            keyFact: computed.keyFact, optional: optional ?? false, date: computed.date,
            content: content, strategy: raceStrategy?.shown
        )
    }
}

private extension OpenedStep {
    var shown: Step {
        if let count = `repeat` { return .repeats(count, (steps ?? []).map(\.shown)) }
        return .one(label: computed?.label ?? "", text: computed?.text ?? "")
    }
}

private extension OpenedBlock {
    var shown: ExerciseBlock {
        let exercises = (superset ?? [self]).compactMap(\.computed)
        return ExerciseBlock(
            sets: sets ?? 1, exercises: exercises.map { Exercise(name: $0.name, text: $0.text) }
        )
    }
}

private extension OpenedStrategy {
    var shown: RaceStrategy {
        let targets = [
            targetTime.map { "Target time: \($0)" }, targetPace.map { "Target pace: \($0)" },
        ].compactMap { $0 }
        let cap = String(format: "%g", hrCap)
        return RaceStrategy(
            rule: oneLiner, cap: "HR cap \(cap) until \(computed.capRelease), then lift and push.",
            target: targets.isEmpty ? nil : targets.joined(separator: " · "), notes: notes
        )
    }
}
