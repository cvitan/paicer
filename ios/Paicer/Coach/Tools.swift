import Foundation
import PaicerCore

/// The same coaching instructions as in the plugin.
enum Skill {
    private static let folder = Bundle.main.url(forResource: "create-plan", withExtension: nil)

    /// Without the lines at the top, which are for coding assistants.
    static let text = instructions(in: folder)
    static let review = instructions(in: Bundle.main.url(forResource: "review-progress", withExtension: nil))

    private static func instructions(in folder: URL?) -> String? {
        guard let file = folder?.appending(path: "SKILL.md"),
            let text = try? String(contentsOf: file, encoding: .utf8)
        else { return nil }
        let parts = text.components(separatedBy: "\n---\n")
        return (parts.count > 1 ? parts.dropFirst().joined(separator: "\n---\n") : text)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How to write a plan with less text. Only the app understands it.
    static let short: String? = {
        let file = Bundle.main.url(forResource: "Short", withExtension: "md")
        return file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }()

    /// One of the files next to the skill, and nothing else.
    static func guide(_ name: String) -> String? {
        let name = name.hasPrefix("references/") ? String(name.dropFirst(11)) : name
        guard name.wholeMatch(of: /[a-z-]+\.(md|yaml)/) != nil,
            let file = folder?.appending(path: "references/\(name)")
        else { return nil }
        return try? String(contentsOf: file, encoding: .utf8)
    }
}

/// Looks up several exercises at once, so that each doesn't take a request.
enum ExerciseSearch {
    private static let mostTerms = 30

    static func answer(_ terms: [String]) -> String {
        var seen = Set<String>()
        let terms = terms.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert(id($0)).inserted }
        guard !terms.isEmpty else { return "Nothing to look up. Send a part of each exercise's name." }
        var groups = terms.prefix(mostTerms).map { group($0, most: terms.count == 1 ? 100 : 30) }
        if terms.count > mostTerms {
            groups.append("Not looked up: " + terms.dropFirst(mostTerms).joined(separator: ", "))
        }
        return groups.joined(separator: "\n\n")
    }

    /// The way ids are written, which is also how the core searches.
    private static func id(_ term: String) -> String {
        term.lowercased().replacingOccurrences(of: " ", with: "_")
    }

    private static func group(_ term: String, most: Int) -> String {
        var ids = searchExercises(term: term), lines = ["# \(term)"]
        guard !ids.isEmpty else { return lines[0] + "\nNo exercise matches. Try a shorter word." }
        // Would otherwise be cut off when many others contain it.
        let exact = id(term)
        if let index = ids.firstIndex(of: exact) {
            ids.remove(at: index)
            ids.insert(exact, at: 0)
        }
        lines += ids.prefix(most)
        if ids.count > most { lines.append("And \(ids.count - most) more. A longer name finds fewer.") }
        return lines.joined(separator: "\n")
    }
}

/// What Coach may use. None of them reaches the network, other files or Garmin.
enum Tool: String, CaseIterable {
    case readGuide = "read_guide"
    case searchExercises = "search_exercises"
    case showOutline = "show_outline"
    case writeDraft = "write_draft"
    case addToDraft = "add_to_draft"
    case editDraft = "edit_draft"
    case finishPlan = "finish_plan"

    /// Only offered, and only carried out, for an outline the athlete sees.
    /// `finish_plan` also needs their tap.
    var writes: Bool {
        switch self {
        case .readGuide, .searchExercises, .showOutline: false
        case .writeDraft, .addToDraft, .editDraft, .finishPlan: true
        }
    }

    /// OpenAI accepts tools only inside a namespace here.
    static func list(mayWrite: Bool, mayFinish: Bool) -> String {
        let tools = allCases.filter { $0 == .finishPlan ? mayFinish : mayWrite || !$0.writes }
            .map(\.description)
        return namespace(tools)
    }

    static var reviewTools: String {
        let text = ["type": "string"]
        let replacement: [String: Any] = [
            "type": "object", "properties": ["old": text, "new": text],
            "required": ["old", "new"], "additionalProperties": false,
        ]
        let proposal: [String: Any] = [
            "type": "function", "name": "propose_change", "strict": true,
            "description": "Preview all changes together. For each exact, unique passage of YAML "
                + "give its old and new text. Applied in order to the current plan. Never saves.",
            "parameters": [
                "type": "object", "required": ["edits"], "additionalProperties": false,
                "properties": ["edits": ["type": "array", "items": replacement] as [String: Any]],
            ] as [String: Any],
        ]
        return namespace([readGuide.description, searchExercises.description, proposal])
    }

    private static func namespace(_ tools: [[String: Any]]) -> String {
        let space: [String: Any] = [
            "type": "namespace", "name": "paicer", "description": "Paicer's training plan tools",
            "tools": tools,
        ]
        return Item([space]).json
    }

    private var description: [String: Any] {
        let text = ["type": "string"]
        switch self {
        case .readGuide:
            return function(
                "Read one of the skill's reference files, such as plan-authoring.md", ["name": text])
        case .searchExercises:
            return function(
                "Find exact exercise ids by a part of their name. "
                    + "terms: every exercise you need, all in one call.",
                ["terms": ["type": "array", "items": text] as [String: Any]])
        case .showOutline:
            return function(
                "Show the proposed plan as a card with the button Build this plan. "
                    + "title: the goal, such as 10K under 60 minutes. "
                    + "weeks: total number of weeks. start: first Monday as YYYY-MM-DD. "
                    + "weekdays: training slots, Monday 1 through Sunday 7, in plan order. "
                    + "days: one short description per slot in the same order, without day names. "
                    + "progression: one short sentence, such as 15 km a week, building to 24 km. "
                    + "units and hasStrength: the units you agreed on, "
                    + "and whether the plan has any strength sessions.",
                [
                    "units": ["type": "string", "enum": ["metric", "imperial"]] as [String: Any],
                    "hasStrength": ["type": "boolean"],
                    "title": text, "start": text, "progression": text,
                    "weeks": ["type": "integer"],
                    "weekdays": ["type": "array", "items": ["type": "integer"]] as [String: Any],
                    "days": ["type": "array", "items": text] as [String: Any],
                ])
        case .writeDraft:
            return plainText(
                "Replace the draft with the complete plan and check it. "
                    + "The input is the plan in the short form and nothing else.")
        case .addToDraft:
            return plainText(
                "Add to the end of the draft and check it. "
                    + "The input is what follows, in the same form and with the right indentation, and nothing else.")
        case .editDraft:
            return function(
                "Replace text that occurs exactly once in the draft, and check it",
                ["old": text, "new": text])
        case .finishPlan:
            return function("Save the checked draft as the athlete's plan and open it", [:])
        }
    }

    private func function(_ about: String, _ fields: [String: Any]) -> [String: Any] {
        [
            "type": "function", "name": rawValue, "description": about, "strict": true,
            "parameters": [
                "type": "object", "properties": fields, "required": fields.keys.sorted(),
                "additionalProperties": false,
            ] as [String: Any],
        ]
    }

    private func plainText(_ about: String) -> [String: Any] {
        ["type": "custom", "name": rawValue, "description": about]
    }
}

/// A tool Coach wants to use.
struct ToolCall {
    let id: String
    let tool: Tool?
    let edits: [Replacement]?
    /// The input of a tool that takes plain text.
    let text: String
    private let fields: [String: Any]
    private let isPlainText: Bool

    /// Nothing if the item is something else.
    init?(_ item: Item) {
        let object = item.object
        let kind = object["type"] as? String
        guard kind == "function_call" || kind == "custom_tool_call" else { return nil }
        id = object["call_id"] as? String ?? ""
        tool = Tool(rawValue: object["name"] as? String ?? "")
        text = object["input"] as? String ?? ""
        isPlainText = kind == "custom_tool_call"
        let arguments = Data((object["arguments"] as? String ?? "").utf8)
        struct Proposal: Decodable { let edits: [Replacement] }
        edits = kind == "function_call" && object["name"] as? String == "propose_change"
            ? (try? JSONDecoder().decode(Proposal.self, from: arguments))?.edits : nil
        fields = (try? JSONSerialization.jsonObject(with: arguments) as? [String: Any]) ?? [:]
    }

    subscript(_ name: String) -> String { fields[name] as? String ?? "" }

    /// Older conversations looked up one at a time.
    var terms: [String] { fields["terms"] as? [String] ?? [self["term"]] }

    var outline: Outline? {
        let new = Outline(
            title: self["title"], when: self["when"], days: fields["days"] as? [String] ?? [],
            progression: self["progression"], units: fields["units"] as? String,
            hasStrength: fields["hasStrength"] as? Bool)
        guard !new.title.isEmpty, !new.days.isEmpty else { return nil }
        // A saved call from before schedules were structured.
        if fields["when"] != nil, fields["weeks"] == nil { return new }
        guard let schedule = try? JSONDecoder().decode(Outline.Schedule.self,
            from: JSONSerialization.data(withJSONObject: fields)),
            schedule.weeks > 0, schedule.weekdays.count == new.days.count,
            Set(schedule.weekdays).count == new.days.count,
            schedule.weekdays.allSatisfy({ (1...7).contains($0) }),
            let date = try? Date(schedule.start, strategy: .iso8601.year().month().day()),
            Day.iso(date, in: .gmt) == schedule.start,
            Day.label(schedule.start, dated: false) == "Mon"
        else { return nil }
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let rows = zip(schedule.weekdays, new.days).map { "\(names[Int($0) - 1]): \($1)" }
        let length = schedule.weeks == 1 ? "1 week" : "\(schedule.weeks) weeks"
        return Outline(title: new.title, when: "\(length) · \(schedule.start) · \(schedule.units)",
            days: rows, progression: new.progression, units: schedule.units,
            hasStrength: new.hasStrength, schedule: schedule)
    }

    func answer(_ text: String) -> Item {
        let kind = isPlainText ? "custom_tool_call_output" : "function_call_output"
        return Item(["type": kind, "call_id": id, "output": text])
    }
}

extension Item {
    init(_ object: Any) {
        let data = try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        self.init(json: String(decoding: data ?? Data(), as: UTF8.self))
    }

    /// Something the athlete wrote, or something the app tells Coach.
    static func text(_ text: String, from role: String) -> Item {
        Item(["type": "message", "role": role, "content": text])
    }

    var object: [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]) ?? [:]
    }

    /// The tool call this answers.
    var answers: String? {
        (object["type"] as? String)?.hasSuffix("_output") == true
            ? object["call_id"] as? String : nil
    }
}
