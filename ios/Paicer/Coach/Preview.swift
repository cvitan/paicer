import Foundation
import PaicerCore

/// Everything that determines whether the proposed changes are still safe.
struct Baseline: Equatable {
    let instance: UUID
    let bytes: Data
    let ticks: [String: Date]
    let today: String

    var yaml: String { String(decoding: bytes, as: UTF8.self) }
}

struct Change: Decodable {
    let week: Int
    let title: String
    let current, proposed: String?
}

struct Replacement: Decodable {
    let old, new: String
}

/// Only the result of a successful comparison can be offered for saving.
struct Preview: Identifiable {
    let id = UUID()
    let base: Baseline
    let candidate: Candidate
    let changes: [Change]
    let replacements: [Replacement]

    init(base: Baseline, replacements: [Replacement]) throws {
        var yaml = base.yaml
        for edit in replacements {
            guard !edit.old.isEmpty, let range = yaml.range(of: edit.old, options: .literal),
                yaml[range.upperBound...].range(of: edit.old, options: .literal) == nil
            else {
                throw FileProblem(errorDescription: "Each passage to change must occur exactly once.")
            }
            yaml.replaceSubrange(range, with: edit.new)
            guard yaml.utf8.count <= 1_000_000 else {
                throw FileProblem(errorDescription: "That plan would be too large.")
            }
        }
        struct Comparison: Decodable {
            let changes: [Change]
            let errors: [Problem]
        }
        let json = comparePlans(current: base.yaml, proposed: yaml, today: base.today,
            ticks: base.ticks.keys.sorted())
        let result = try JSONDecoder().decode(Comparison.self, from: Data(json.utf8))
        guard result.errors.isEmpty, !result.changes.isEmpty else {
            throw PlanProblems(problems: result.errors)
        }
        self.base = base
        self.replacements = replacements
        changes = result.changes
        candidate = Candidate(yaml: yaml, plan: try Plan.read(yaml))
    }
}
