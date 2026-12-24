import Foundation
import Observation
import PaicerCore

struct DraftWeek: Decodable, Equatable {
    let week, workouts: Int
}

/// Creates a plan by talking to the athlete. It asks ChatGPT, carries out the
/// tools it wants to use, and lets nothing be written before the tap.
@MainActor @Observable
final class Coach {
    enum Activity: Equatable { case waiting, thinking, reading, searching, writing, checking }
    enum Trouble: Equatable {
        case chatGPT(ChatGPTProblem)
        /// Too many tries.
        case stuck
        case notSaved
    }

    private static let mostRequests = 40
    private static let mostFailedChecks = 5
    /// After so many, a draft in the short form is written out instead.
    private static let mostFailedShortChecks = 3

    private var conversation: Conversation
    /// The answer that is arriving, which only counts once it is complete.
    private var arriving = ""
    private(set) var weeks: [DraftWeek] = []
    /// The finished weeks, as far as they can be opened.
    private(set) var preview: Plan?
    private(set) var activity = Activity.waiting
    private(set) var problem: Trouble?
    private(set) var isDone = false
    /// The saved conversation could not be read, so nothing here may replace it.
    let isLockedOut: Bool
    let times = BuildTimes()

    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var writing: Writing?
    /// Of the last check that failed, and how often it did not get better.
    @ObservationIgnored private var lastProblems = Int.max
    @ObservationIgnored private var failedChecks = 0
    @ObservationIgnored private let answers: Answering
    @ObservationIgnored private let conversations: ConversationStore
    @ObservationIgnored private let plans: PlanStore
    @ObservationIgnored private let today: () -> String

    init(
        answers: Answering, conversations: ConversationStore, plans: PlanStore,
        today: @escaping () -> String
    ) {
        self.answers = answers
        self.conversations = conversations
        self.plans = plans
        self.today = today
        isLockedOut = conversations.isLocked
        conversation = conversations.unfinished() ?? Conversation()
        if !conversation.draft.isEmpty { show(Finished(conversation.draft, complete: true)) }
    }

    var messages: [Message] {
        guard !arriving.isEmpty else { return conversation.messages }
        return conversation.messages + [Message(id: Self.arrivingID, isCoach: true, text: arriving)]
    }
    private static let arrivingID = UUID()

    /// The card with the button Build this plan.
    var outline: Outline? { conversation.outline }
    var isBuilding: Bool { conversation.mayBuild }

    /// Something is there that can go on later.
    var hasStarted: Bool { !conversation.messages.isEmpty && !isDone }
    /// The whole draft was written once, and is now being improved.
    var isRevising: Bool { conversation.isWhole == true }
    /// Coach wrote something instead of building on. There is no chat to see it in.
    var saidWhileBuilding: String? {
        guard isBuilding, activity == .waiting, !isDone,
            conversation.items.last?.object["role"] as? String == "assistant"
        else { return nil }
        return messages.last?.text
    }
    /// The app was closed before Coach answered.
    var owesAnAnswer: Bool {
        guard activity == .waiting, problem == nil, hasStarted, !isBuilding, openOutline == nil
        else { return false }
        let last = conversation.items.last?.object["role"] as? String
        return last != "assistant" && last != "developer"
    }

    // MARK: - What the athlete does

    func send(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard activity == .waiting, !isDone, !text.isEmpty else { return }
        times.forget()
        // Even "yes" needs the tap.
        conversation.mayBuild = false
        conversation.messages.append(Message(id: UUID(), isCoach: false, text: text))
        if let card = openOutline {
            conversation.items.append(card.answer("Not accepted. The athlete wrote: \(text)"))
        } else {
            refuseOpenCalls()
            conversation.items.append(.text(text, from: "user"))
        }
        start()
    }

    /// Only the button calls this.
    func build() {
        guard activity == .waiting, !isDone, let outline else { return }
        times.tapped()
        conversation.mayBuild = true
        // What an earlier outline led to doesn't count any more.
        conversation.draft = ""
        conversation.isCutOff = false
        conversation.isWhole = false
        weeks = []
        preview = nil
        let accepted =
            "The athlete tapped Build this plan. They accepted exactly this outline: "
            + "\(outline.title). \(outline.when). \(outline.days.joined(separator: "; ")). "
            + "\(outline.progression). The draft is empty." + guides(for: outline)
        if let card = openOutline {
            conversation.items.append(card.answer(accepted))
        } else {
            refuseOpenCalls()
            conversation.items.append(.text(accepted, from: "developer"))
        }
        start()
    }

    /// Goes on after a problem, or after the app was closed.
    func carryOn() {
        guard activity == .waiting, !isDone, openOutline == nil else { return }
        times.goesOn()
        if conversation.mayBuild {
            if conversation.isCutOff {
                conversation.isCutOff = false
                conversation.items.append(
                    .text(
                        "Writing was interrupted. This part is saved. Continue with add_to_draft "
                            + "from the next week, in the same form and without repeating anything.\n\n\(conversation.draft)",
                        from: "developer"))
            } else if conversation.items.last?.object["role"] as? String == "assistant" {
                conversation.items.append(
                    .text(
                        "Continue building with the tools. Call finish_plan when the draft passes the check.",
                        from: "developer"))
            }
        }
        start()
    }

    /// Back to the conversation. Building then needs another tap.
    func changeOutline() {
        guard activity == .waiting, isBuilding, !isDone else { return }
        times.forget()
        conversation.mayBuild = false
        refuseOpenCalls()
        conversation.items.append(
            .text(
                "The athlete stopped building and wants to change the outline. They write next.",
                from: "developer"))
        problem = nil
        save()
    }

    /// The athlete connected ChatGPT, so what was missing before is not any more.
    func connected() {
        switch problem {
        case .chatGPT(.notConnected), .chatGPT(.planNotAllowed), .chatGPT(.notEligible): problem = nil
        default: break
        }
    }

    /// Leaves out what only the account that wrote it can read.
    func forgetThoughts() {
        conversation.items = conversation.items.compactMap { item in
            var object = item.object
            if object["type"] as? String == "reasoning" { return nil }
            guard object["id"] != nil else { return item }
            object["id"] = nil
            return Item(object)
        }
        if hasStarted { save() }
    }

    func stop() {
        guard activity != .waiting else { return }
        work?.cancel()
        work = nil
        if let writing { keepFinishedWeeks(Finished(writing.text, complete: false)) }
        end(nil)
    }

    func startOver() {
        stop()
        times.forget()
        conversations.discard()
        conversation = Conversation()
        weeks = []
        preview = nil
        problem = nil
    }

    // MARK: - The conversation

    private func start() {
        problem = nil
        lastProblems = .max
        failedChecks = 0
        activity = .thinking
        save()
        work = Task { await run() }
    }

    private func end(_ problem: Trouble?) {
        writing = nil
        arriving = ""
        self.problem = problem
        activity = .waiting
        times.ended()
        save()
    }

    /// Asks, carries out the tools, and asks again, until it is the athlete's turn.
    private func run() async {
        var requests = 0, hasForgottenThoughts = false, asksAgain = false
        while true {
            for call in openCalls {
                guard let answer = await carryOut(call), !Task.isCancelled else { return }
                conversation.items.append(call.answer(answer))
                save()
                if failedChecks >= Self.mostFailedChecks { return end(.stuck) }
            }
            // Nothing new to answer: it is the athlete's turn.
            if requests > 0, !asksAgain, conversation.items.last?.answers == nil { return end(nil) }
            asksAgain = false
            guard requests < Self.mostRequests else { return end(.stuck) }
            requests += 1
            do { try await ask() } catch {
                guard !Task.isCancelled else { return }
                if case ChatGPTProblem.other("invalid_encrypted_content") = error, !hasForgottenThoughts {
                    hasForgottenThoughts = true
                    forgetThoughts()
                    asksAgain = true
                    continue
                }
                if let writing {
                    let finished = await times.phone { await Finished.of(writing.text) }
                    guard !Task.isCancelled else { return }
                    keepFinishedWeeks(finished)
                }
                return end(.chatGPT(error as? ChatGPTProblem ?? .interrupted))
            }
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func ask() async throws {
        let mayBuild = conversation.mayBuild
        let question = Question(
            instructions: instructions, items: conversation.items,
            tools: Tool.list(mayBuild: mayBuild))
        let draft = conversation.draft
        times.asks()
        for try await event in answers.ask(question) {
            guard !Task.isCancelled else { return }
            switch event {
            case .retrying:
                times.retries()
            case .text(let piece):
                times.receives(draft: false)
                activity = .thinking
                arriving += piece
            case .toolText(let name, let piece):
                guard mayBuild else { continue }
                times.receives(draft: true)
                activity = .writing
                let start = Tool(rawValue: name) == .addToDraft ? draft : ""
                if writing == nil { writing = Writing(after: start) }
                guard writing?.add(piece) == true, let text = writing?.text else { continue }
                let finished = await times.phone { await Finished.of(text) }
                guard !Task.isCancelled else { return }
                keepFinishedWeeks(finished)
            case .finished(let items, let tokens):
                times.answered(items.lazy.compactMap(ToolCall.init).first?.tool, tokens: tokens)
                // Asking again would only use up the athlete's plan.
                guard !items.isEmpty else { throw ChatGPTProblem.interrupted }
                if !arriving.isEmpty {
                    let message = Message(id: UUID(), isCoach: true, text: arriving)
                    conversation.messages.append(message)
                    arriving = ""
                }
                if writing != nil {
                    // The tool itself changes the draft, starting from here.
                    writing = nil
                    conversation.draft = draft
                    conversation.isCutOff = false
                }
                conversation.items += items
                if activity == .writing { activity = .checking } else { activity = .thinking }
                return
            }
        }
        throw ChatGPTProblem.interrupted
    }

    private var openCalls: [ToolCall] {
        // They are always at the end.
        var open: [ToolCall] = []
        for item in conversation.items.suffix(20) {
            if let call = ToolCall(item) { open.append(call) }
            if let id = item.answers { open.removeAll { $0.id == id } }
        }
        return open
    }

    private var openOutline: ToolCall? { openCalls.first { $0.tool == .showOutline } }

    /// OpenAI wants an answer to every call, also when the athlete went on.
    private func refuseOpenCalls() {
        for call in openCalls { conversation.items.append(call.answer(Self.refused)) }
    }
    private static let refused =
        "Refused. Show the outline and wait for the athlete to tap Build this plan."

    /// What Coach needs for writing, so that it doesn't ask for each file. It
    /// stays in the conversation, so nothing is sent twice.
    private func guides(for outline: Outline) -> String {
        var names = ["plan-authoring.md"], about = ""
        if let units = outline.units { about += " Units: \(units)." }
        if let hasStrength = outline.hasStrength {
            if hasStrength { names.append("strength-coaching.md") }
        } else {
            about += " If there is strength and you haven't yet, read strength-coaching.md."
        }
        let known = conversation.items.compactMap { item -> String? in
            let object = item.object
            return object["output"] as? String ?? object["content"] as? String
        }
        let isNew = { (text: String) in !known.contains { $0.contains(text) } }
        var files = names.compactMap { name -> String? in
            guard let text = Skill.guide(name), isNew(text) else { return nil }
            return "<file name=\"\(name)\">\n\(text)\n</file>"
        }
        if let short = Skill.short, isNew(short) { files.append(short) }
        guard !files.isEmpty else { return about }
        return about + "\n\nThe files you need for writing:\n\n" + files.joined(separator: "\n\n")
    }

    private var instructions: String {
        let app = Bundle.main.url(forResource: "App", withExtension: "md")
        let units = Locale.current.measurementSystem == .us ? "imperial" : "metric"
        let language = Locale.preferredLanguages.first ?? "en"
        return [
            app.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "",
            "Today is \(today()). The phone uses \(units) units and the language \(language).",
            Skill.text ?? "", Skill.guide("working-with-plans.md") ?? "",
        ].joined(separator: "\n\n")
    }

    // MARK: - The tools

    /// What Coach gets back. Nothing when it is the athlete's turn.
    private func carryOut(_ call: ToolCall) async -> String? {
        guard let tool = call.tool else { return "There is no such tool." }
        if tool.writes && !conversation.mayBuild { return Self.refused }
        switch tool {
        case .readGuide:
            activity = .reading
            return Skill.guide(call["name"])
                ?? "There is no such guide. The skill names the ones there are."
        case .searchExercises:
            activity = .searching
            return ExerciseSearch.answer(call.terms)
        case .showOutline:
            if conversation.mayBuild { return "The outline is accepted already. Continue building." }
            guard let outline = call.outline else {
                return "Not shown. It needs a title and at least one training day."
            }
            conversation.outline = outline
            end(nil)
            return nil
        case .writeDraft:
            return await check(call.text)
        case .addToDraft:
            return await check(Writing(after: conversation.draft).text + call.text)
        case .editDraft:
            let count = call["old"].isEmpty
                ? 0 : conversation.draft.components(separatedBy: call["old"]).count - 1
            guard count == 1 else {
                return "Not changed. The old text occurs \(count) times. It has to occur exactly once."
            }
            return await check(
                conversation.draft.replacingOccurrences(of: call["old"], with: call["new"]))
        case .finishPlan:
            return await finish()
        }
    }

    /// Keeps the draft and returns the core's problems.
    private func check(_ draft: String) async -> String? {
        activity = .checking
        let finished = await times.phone {
            await Task.detached { Finished(draft, complete: true) }.value
        }
        guard !Task.isCancelled else { return nil }
        conversation.draft = draft
        conversation.isCutOff = false
        conversation.isWhole = true
        show(finished)
        let count = finished.problems.count
        times.checked(failed: count > 0)
        if count == 0 {
            lastProblems = .max
            failedChecks = 0
            return #"{"valid":true}"#
        }
        // Fixing one problem after another is fine. Getting nowhere is not.
        failedChecks = count < lastProblems ? 1 : failedChecks + 1
        lastProblems = count
        let writesOut = failedChecks >= Self.mostFailedShortChecks && draft.hasPrefix("recipe:")
        return Self.answer(finished.problems, writesOut: writesOut)
    }

    /// The first problems, and how many more there are.
    private static func answer(_ problems: [Problem], writesOut: Bool) -> String {
        var shown: [[String: String]] = [], size = 0
        for problem in problems {
            size += problem.path.utf8.count + problem.message.utf8.count + 50
            guard size < 12_000 else { break }
            shown.append(["code": problem.code, "path": problem.path, "message": problem.message])
        }
        var answer: [String: Any] = ["valid": false, "errors": shown]
        if shown.count < problems.count { answer["more"] = problems.count - shown.count }
        if writesOut {
            answer["next"] =
                "The short form doesn't work here. Replace the draft with write_draft, as an ordinary "
                + "plan that starts with schema_version: 1 and has no templates."
        }
        return Item(answer).json
    }

    private func finish() async -> String? {
        activity = .checking
        let draft = conversation.draft
        let result = await times.phone {
            await Task.detached { Finished.candidate(draft) }.value
        }
        guard !Task.isCancelled else { return nil }
        times.checked(failed: (try? result.get()) == nil)
        switch result {
        case .success(let candidate):
            do { try plans.use(candidate) } catch {
                // The call stays open, so trying again needs no other request.
                end(.notSaved)
                return nil
            }
            times.isValid()
            // Complete, so that Coach can go on from it later.
            for call in openCalls { conversation.items.append(call.answer("Saved.")) }
            isDone = true
            end(nil)
            try? conversations.finish()
            return nil
        case .failure(let error):
            let problems = (error as? PlanProblems)?.problems.map { "\($0.path): \($0.message)" } ?? []
            return "Not saved. " + problems.prefix(20).joined(separator: "\n")
        }
    }

    // MARK: - The draft

    /// Keeps a draft that is still being written, unless that would lose weeks.
    private func keepFinishedWeeks(_ finished: Finished) {
        guard finished.weeks.count > weeks.count else { return }
        conversation.draft = finished.text
        conversation.isCutOff = true
        conversation.isWhole = false
        show(finished)
        save()
    }

    private func show(_ finished: Finished) {
        weeks = finished.weeks
        if let plan = finished.plan {
            preview = plan
            times.showsWeek()
        }
    }

    private func save() {
        guard !isLockedOut, !isDone || activity == .waiting else { return }
        try? conversations.save(conversation)
    }
}

/// Text that arrives in pieces.
private struct Writing {
    private(set) var text: String
    private var line = ""

    init(after start: String) {
        text = start.isEmpty || start.hasSuffix("\n") ? start : start + "\n"
    }

    /// Whether a week or phase just started, so that the one before is finished.
    mutating func add(_ piece: String) -> Bool {
        text += piece
        var started = false
        for part in piece.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if part.offset > 0 {
                let line = line.trimmingCharacters(in: .whitespaces)
                started = started || line.hasPrefix("- week:") || line.hasPrefix("- phase:")
                self.line = ""
            }
            line += part.element
        }
        return started
    }
}

/// The finished weeks of a draft, as the core sees them.
private struct Finished {
    /// What Coach wrote.
    let text: String
    let weeks: [DraftWeek]
    /// Nothing while a mistake keeps the plan from opening.
    let plan: Plan?
    /// Of a complete draft.
    let problems: [Problem]
    /// The ordinary plan the text stands for. Only this is shown and saved.
    private let yaml: String

    init(_ draft: String, complete: Bool) {
        struct Answer: Decodable {
            let text, yaml: String
            let weeks: [DraftWeek]
            let errors: [Problem]
        }
        let json = expandDraft(text: draft, complete: complete)
        let answer = try? JSONDecoder().decode(Answer.self, from: Data(json.utf8))
        text = answer?.text ?? ""
        yaml = answer?.yaml ?? ""
        weeks = answer?.weeks ?? []
        problems = answer?.errors
            ?? [Problem(code: "internal_error", path: "$", message: "This draft can't be read.")]
        plan = weeks.isEmpty ? nil : try? Plan.read(yaml)
    }

    /// Away from the main thread, because a long plan takes a moment.
    static func of(_ draft: String) async -> Finished {
        await Task.detached { Finished(draft, complete: false) }.value
    }

    /// The whole draft as a plan to save. One with problems is none, even if
    /// its first weeks can be shown.
    static func candidate(_ draft: String) -> Result<Candidate, Error> {
        let whole = Finished(draft, complete: true)
        guard whole.problems.isEmpty else { return .failure(PlanProblems(problems: whole.problems)) }
        return Result { Candidate(yaml: whole.yaml, plan: try Plan.read(whole.yaml)) }
    }
}
