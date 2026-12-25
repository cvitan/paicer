import Foundation
import Observation
import PaicerCore

/// A plan that was read and checked, but is not the current one yet.
struct Candidate {
    let yaml: String
    let plan: Plan
}

struct FileProblem: LocalizedError {
    let errorDescription: String?
}

/// Keeps one current plan as a YAML file the athlete can see in the Files app.
/// Every plan it replaces is kept, and so is the last version that was fine.
@MainActor @Observable
final class PlanStore {
    enum State: Equatable {
        case none, plan(Plan), broken([Problem], canRestore: Bool)
    }

    private(set) var state = State.none

    var plan: Plan? { if case .plan(let plan) = state { plan } else { nil } }

    struct Undo: Codable {
        let previous, saved: Data
    }

    struct History: Codable {
        var undo: Undo?
        let planID: String
        var instance = UUID()
        /// The week Coach asked about last, until the athlete replies.
        var asked: Int?
        /// Weeks with a check-in. Both are missing in older histories.
        var checkedIn: Set<Int>?
        var messages: [Message]?
        var ticks: [String: Date] = [:]
    }

    private(set) var historyUnavailable = false
    private(set) var history = History(planID: "")
    private var historyFolder: URL { support.appending(path: "Coach") }
    private var historyFile: URL { historyFolder.appending(path: "Training.json") }
    private(set) var yaml = ""

    func invitation(on day: String) -> Int? {
        let latest = plan?.weeks.last { $0.start <= day && ($0.end <= day || isComplete($0)) }
        guard let latest, !hasCheckIn(latest) else { return nil }
        return latest.number
    }

    /// Every required workout is ticked.
    private func isComplete(_ week: Week) -> Bool {
        let required = week.workouts.filter { !$0.optional }
        return !required.isEmpty && required.allSatisfy { history.ticks[$0.id] != nil }
    }

    /// Weeks that have started and have no check-in yet, the newest first.
    func checkIns(on day: String) -> [Week] {
        (plan?.weeks ?? []).filter { $0.start <= day && !hasCheckIn($0) }.reversed()
    }

    private func hasCheckIn(_ week: Week) -> Bool { history.checkedIn?.contains(week.number) == true }

    func ask(about week: Int) throws {
        var next = history
        next.asked = week
        try record(next)
    }

    func remember(_ message: Message) throws {
        var next = history
        next.messages = Array(((next.messages ?? []) + [message]).suffix(40))
        if !message.isCoach, let week = next.asked {
            next.checkedIn = (next.checkedIn ?? []).union([week])
            next.asked = nil
        }
        try record(next)
    }

    private func record(_ next: History) throws {
        guard !historyUnavailable || next.instance != history.instance else {
            throw FileProblem(errorDescription: "Your training history is unavailable.")
        }
        var folder = historyFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(next).write(to: historyFile, options: .atomic)
        history = next
        historyUnavailable = false
    }

    /// Any day of a week that has started. What is ticked already can always be unticked.
    func canTick(_ id: String) -> Bool {
        history.ticks[id] != nil
            || plan?.weeks.contains { $0.start <= today() && $0.workouts.contains { $0.id == id } } == true
    }

    func toggle(_ id: String, at time: Date = Date()) throws {
        guard plan?.weeks.contains(where: { $0.workouts.contains { $0.id == id } }) == true
        else { return }
        var next = history
        next.ticks[id] = next.ticks[id] == nil ? time : nil
        try record(next)
    }

    private let current, old, support, lastGood: URL
    private let today: () -> String
    private let settings: UserDefaults
    // Private storage can be temporarily unwritable when a new plan starts.
    // Never reuse its predecessor's ticks on the next launch, even for the same ID.
    private static let needsFreshHistory = "needsFreshTrainingHistory"

    init(documents: URL, support: URL, settings: UserDefaults = .standard,
        today: @escaping () -> String) {
        self.settings = settings
        current = documents.appendingPathComponent("Plan.yaml")
        old = documents.appendingPathComponent("Old plans")
        self.support = support
        lastGood = support.appendingPathComponent("Last good plan.yaml")
        self.today = today
        reload()
    }

    /// Read the plan file again, because other apps can change it.
    func reload() {
        guard exists(current) else {
            let missing = Problem(
                code: "missing_file", path: "$", message: "Your plan file is missing.")
            state = canRestore ? .broken([missing], canRestore: true) : .none
            return
        }
        do {
            let found = try Self.read(current)
            loadHistory(for: found.plan.id)
            if !historyUnavailable { try checkExternalEdit(found) }
            yaml = found.yaml
            state = .plan(found.plan)
            if !historyUnavailable { keepAsLastGood(found.yaml) }
        } catch let error as PlanProblems {
            state = .broken(error.problems, canRestore: canRestore)
        } catch {
            let problem = Problem(
                code: "unreadable_file", path: "$", message: error.localizedDescription)
            state = .broken([problem], canRestore: canRestore)
        }
    }

    /// Files can replace a plan while the app is closed. Check before advancing
    /// the last good copy, so a conflict can still be resolved after a restart.
    private func checkExternalEdit(_ found: Candidate) throws {
        let checkedIn = (history.checkedIn ?? []).sorted()
        guard !history.ticks.isEmpty || !checkedIn.isEmpty,
            // Without a last good copy there is nothing to compare, and reload() makes one.
            let previous = try? Data(contentsOf: lastGood),
            !previous.elementsEqual(found.yaml.utf8)
        else { return }
        let json = historyConflicts(current: String(decoding: previous, as: UTF8.self),
            proposed: found.yaml, ticks: history.ticks.keys.sorted(),
            checkedIn: checkedIn.compactMap(UInt32.init(exactly:)))
        let conflicts = try JSONDecoder().decode([Problem].self, from: Data(json.utf8))
        guard !conflicts.isEmpty else { return }
        throw PlanProblems(problems: [Problem(code: "history_conflict", path: "$",
            message: "The edited file conflicts with your training history. "
                + "Undo the changes below, restore the last good version, or open the edited file "
                + "as a new plan to start with empty history.")] + conflicts)
    }

    /// Keep the plan readable if private storage is unavailable. Don't overwrite
    /// unreadable ticks or allow a proposal to change a possibly completed session.
    private func loadHistory(for id: String) {
        do {
            if !settings.bool(forKey: Self.needsFreshHistory), exists(historyFile) {
                let saved = try JSONDecoder().decode(History.self, from: Data(contentsOf: historyFile))
                if saved.planID == id {
                    history = saved
                    historyUnavailable = false
                    return
                }
            }
            try record(History(planID: id))
            settings.removeObject(forKey: Self.needsFreshHistory)
        } catch {
            if history.planID != id { history = History(planID: id) }
            historyUnavailable = true
        }
    }

    /// Read and check a file the athlete picked. Changes nothing. May wait for
    /// iCloud, so call it away from the main thread.
    nonisolated func candidate(at url: URL) throws -> Candidate {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Candidate, Error> = .failure(Self.cannotOpen)
        NSFileCoordinator().coordinate(readingItemAt: url, error: nil) { url in
            result = Result { try Self.read(url) }
        }
        return try result.get()
    }

    /// Make it the current plan, after keeping the one it replaces.
    func use(_ candidate: Candidate) throws {
        try keepCurrent()
        // The good version of a broken or deleted plan is about to be forgotten.
        if let good = try? Self.read(lastGood),
            (try? Data(contentsOf: current)) != Data(good.yaml.utf8)
        {
            try keep(lastGood, name: good.plan.name)
        }
        try replaceCurrent(with: candidate)
        let fresh = History(planID: candidate.plan.id)
        do {
            try record(fresh)
            settings.removeObject(forKey: Self.needsFreshHistory)
        } catch {
            settings.set(true, forKey: Self.needsFreshHistory)
            history = fresh
            historyUnavailable = true
        }
    }

    /// Bring back the last version that was fine, after keeping the broken one.
    func restore() throws {
        let good = try Self.read(lastGood)
        try keepCurrent()
        try replaceCurrent(with: good)
        loadHistory(for: good.plan.id)
    }

    var shareFile: URL { current }

    var baseline: Baseline {
        Baseline(instance: history.instance, bytes: Data(yaml.utf8), ticks: history.ticks, today: today())
    }

    static let stale = FileProblem(
        errorDescription: "Your plan, checkmarks or day changed. Ask Coach for a new preview.")

    func isCurrent(_ base: Baseline) -> Bool {
        !historyUnavailable && plan != nil && baseline == base && (try? Data(contentsOf: current)) == base.bytes
    }

    var canUndo: Bool { !historyUnavailable && history.undo?.saved == Data(yaml.utf8) }

    func undo() throws {
        guard let undo = history.undo, canUndo else { throw Self.stale }
        // A session may have been ticked or moved into the past since saving.
        let change = Replacement(old: yaml, new: String(decoding: undo.previous, as: UTF8.self))
        try apply(Preview(base: baseline, replacements: [change]), undoing: true)
    }

    func save(_ preview: Preview) throws {
        try apply(preview, undoing: false)
    }

    private func apply(_ preview: Preview, undoing: Bool) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error> = .failure(Self.stale)
        NSFileCoordinator().coordinate(writingItemAt: current, options: .forReplacing,
            error: &coordinationError) { url in
            result = Result {
                guard url.standardizedFileURL.resolvingSymlinksInPath()
                        == current.standardizedFileURL.resolvingSymlinksInPath(),
                    isCurrent(preview.base)
                else { throw Self.stale }
                try keepCurrent()
                let previous = history
                var next = history
                next.undo = undoing ? nil : Undo(previous: preview.base.bytes,
                    saved: Data(preview.candidate.yaml.utf8))
                let notice = undoing ? "Last change undone." : "Change saved."
                next.messages = Array(((next.messages ?? []) + [
                    Message(id: UUID(), isCoach: true, text: notice)
                ]).suffix(40))
                try record(next)
                do {
                    guard isCurrent(preview.base) else { throw Self.stale }
                    try replaceCurrent(with: preview.candidate)
                } catch {
                    try record(previous)
                    throw error
                }
            }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }

    // MARK: - Files

    private var canRestore: Bool { (try? Self.read(lastGood)) != nil }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func replaceCurrent(with candidate: Candidate) throws {
        try Data(candidate.yaml.utf8).write(to: current, options: .atomic)
        keepAsLastGood(candidate.yaml)
        yaml = candidate.yaml
        state = .plan(candidate.plan)
    }

    /// Not worth failing for: the plan itself is safe, and the next start tries again.
    private func keepAsLastGood(_ yaml: String) {
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try? Data(yaml.utf8).write(to: lastGood, options: .atomic)
    }

    private func keepCurrent() throws {
        guard exists(current) else { return }
        let name = (try? Self.read(current)) ?? (try? Self.read(lastGood))
        try keep(current, name: name?.plan.name ?? "Plan")
    }

    /// Copy a file to Old plans, under a name nothing else has.
    private func keep(_ file: URL, name: String) throws {
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        let name = "\(Self.fileName(name)) \(today())"
        var target = old.appendingPathComponent("\(name).yaml")
        var count = 2
        while exists(target) {
            target = old.appendingPathComponent("\(name) \(count).yaml")
            count += 1
        }
        try FileManager.default.copyItem(at: file, to: target)
    }

    private nonisolated static let cannotOpen = FileProblem(
        errorDescription: "Paicer couldn't open that file.")

    private nonisolated static func read(_ url: URL) throws -> Candidate {
        // A URL remembers the size of a file it has seen before.
        var url = url
        url.removeAllCachedResourceValues()
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            throw cannotOpen
        }
        guard size <= 1_000_000 else {
            throw FileProblem(errorDescription: "That file is too large to be a plan.")
        }
        guard let data = try? Data(contentsOf: url) else { throw cannotOpen }
        // Foundation strips a leading UTF-8 marker. Preserve it for exact previews
        // and reject malformed input that the Swift decoder would repair.
        let yaml = String(decoding: data, as: UTF8.self)
        guard data.elementsEqual(yaml.utf8) else {
            throw FileProblem(errorDescription: "That file isn't text.")
        }
        guard yaml.contains(where: { !$0.isWhitespace }) else {
            throw FileProblem(errorDescription: "That file is empty.")
        }
        return Candidate(yaml: yaml, plan: try Plan.read(yaml))
    }

    /// A plan's name without what a file name cannot hold.
    private static func fileName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/:").union(.newlines).union(.controlCharacters)
        var name = name.components(separatedBy: bad).joined(separator: "-")
        // File names hold at most 255 bytes. Leave room for the date and number.
        while name.utf8.count > 200 { name.removeLast() }
        return name.hasPrefix(".") ? "-" + name.dropFirst() : name
    }
}
