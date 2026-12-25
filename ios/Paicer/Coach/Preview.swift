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
    let kind: Kind
    let rows: [Row]

    enum Kind: String, Decodable { case added, removed, changed }

    struct Row: Decodable {
        let label: String
        let current, proposed: String?
        /// Only a description. It often repeats what another row says.
        let wording: Bool
    }
}

/// A line of the plan file near a change.
struct FileLine: Equatable {
    enum Kind { case same, removed, added, gap }
    let kind: Kind
    let text: String

    /// The lines that differ, with two around them.
    static func changes(from old: String, to new: String) -> [FileLine] {
        let before = old.components(separatedBy: "\n"), after = new.components(separatedBy: "\n")
        var removed = Set<Int>(), added = Set<Int>()
        for change in after.difference(from: before) {
            switch change {
            case .remove(let i, _, _): removed.insert(i)
            case .insert(let i, _, _): added.insert(i)
            }
        }
        var all: [FileLine] = []
        var i = 0, j = 0
        while i < before.count || j < after.count {
            if removed.contains(i) {
                all.append(FileLine(kind: .removed, text: before[i]))
                i += 1
            } else if added.contains(j) {
                all.append(FileLine(kind: .added, text: after[j]))
                j += 1
            } else {
                all.append(FileLine(kind: .same, text: before[i]))
                i += 1
                j += 1
            }
        }
        var near = Set<Int>()
        for (i, line) in all.enumerated() where line.kind != .same { near.formUnion(i - 2...i + 2) }
        let kept = all.indices.filter(near.contains)
        // Without the spaces that all of them start with.
        let indents = kept.map { all[$0].text }.filter { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.prefix { $0 == " " }.count }
        var lines: [FileLine] = []
        for (position, i) in kept.enumerated() {
            if position > 0, kept[position - 1] != i - 1 { lines.append(FileLine(kind: .gap, text: "⋯")) }
            lines.append(FileLine(kind: all[i].kind, text: String(all[i].text.dropFirst(indents.min() ?? 0))))
        }
        return lines
    }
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
    let lines: [FileLine]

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
        lines = FileLine.changes(from: base.yaml, to: yaml)
        changes = result.changes
        candidate = Candidate(yaml: yaml, plan: try Plan.read(yaml))
    }
}
