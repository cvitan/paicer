import Foundation

/// How far a plan is and what is happening to it, for the athlete who waits.
/// It only describes, so nothing depends on it.
struct BuildProgress: Equatable {
    private enum Stage: Equatable { case starting, exercises, workouts, phase(String), checking }

    private var stage: Stage
    /// From 0 to 1, by time. It never goes back.
    private(set) var share = 0.0
    private let weeks: Int
    private let hasStrength: Bool

    /// How much text the short form usually takes.
    private var firstWeekText: Double { hasStrength ? 2100 : 1200 }
    private static let weekText = 370.0
    /// How many ordinary weeks the first one takes, because the reusable workouts are written there.
    private var firstWeekShare: Double { hasStrength ? 7 : 4 }

    init(for outline: Outline?) {
        hasStrength = outline?.hasStrength ?? true
        stage =
            switch outline?.hasStrength {
            case nil: .starting
            case true?: .exercises
            case false?: .workouts
            }
        // The outline is Coach's own text, so this is only a guess.
        let when = outline?.when ?? ""
        let number = when.firstMatch(of: /(\d+)[\s-]*week/.ignoresCase())?.1 ?? when.firstMatch(of: /\d+/)?.0
        let count = number.flatMap { Int($0) } ?? 0
        weeks = (1...60).contains(count) ? count : 10
    }

    mutating func searches() {
        guard stage != .checking else { return }
        stage = .exercises
        reach(0.04)
    }

    /// Coach wrote so much text after so many finished weeks.
    mutating func writes(_ length: Int, weeks done: Int, phase: String?) {
        guard stage != .checking else { return }
        stage = done > 0 ? phase.map { .phase($0) } ?? .workouts : .workouts
        let text = done > 0 ? Self.weekText : firstWeekText
        let within = min(Double(length) / text, 0.95)
        let finished = done > 0 ? firstWeekShare + Double(done - 1) + within : firstWeekShare * within
        let all = firstWeekShare + Double(max(weeks, done + 1) - 1)
        reach(0.08 + 0.85 * finished / all)
    }

    /// Everything is written. What follows are corrections.
    mutating func checks() {
        stage = .checking
        reach(0.93)
    }

    mutating func finishes() {
        stage = .checking
        reach(1)
    }

    private mutating func reach(_ new: Double) { share = max(share, new) }

    var line: String {
        switch stage {
        case .starting: "Getting ready"
        case .exercises: "Choosing your exercises"
        case .workouts: "Designing your workouts"
        case .phase(let name): Self.line(for: name)
        case .checking: "Checking everything"
        }
    }

    static func line(for phase: String) -> String {
        let name = phase.lowercased()
        let has = { (words: String...) in words.contains { name.contains($0) } }
        if has("taper") { return "Planning your taper" }
        if has("race pace", "race-pace", "race-specific", "race specific") { return "Adding race pace" }
        if has("race week") { return "Planning your race week" }
        if has("race prep") { return "Preparing for your race" }
        if has("base", "foundation") { return "Building your base" }
        if has("peak") { return "Planning your peak" }
        if has("recover", "deload") { return "Planning your recovery" }
        return phase.count > 28 ? "Planning the next weeks" : "Planning “\(phase)”"
    }
}

/// Moves what the athlete sees steadily, twice a second, although the real
/// progress comes in jumps and pauses.
struct Pace {
    private(set) var shown = 0.0

    /// Nothing happens at the moment, for example after an interruption.
    mutating func rest(at share: Double) { shown = max(shown, share) }

    mutating func tick(toward share: Double) {
        if share >= 1 {
            shown = 1
        } else if shown < share {
            shown += max((share - shown) * 0.3, 0.004)
        } else if shown < share + 0.06 {
            shown += 0.006
        }
        if share < 1 { shown = min(shown, 0.98) }
    }
}
