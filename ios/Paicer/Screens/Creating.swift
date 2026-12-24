import Observation
import SwiftUI

enum Links {
    static let privacy = URL(string: "https://paicer.fit/privacy.html")!
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
    /// How to install Paicer on a computer.
    static let install = URL(string: "https://github.com/cvitan-dev/paicer#get-started")!
    static let garmin = URL(string: "https://paicer.fit/#garmin")!
}

/// What every screen that leads to a new plan shares.
@MainActor @Observable
final class Creating {
    let connection: Connection
    let review: Review
    private(set) var isOpen = false
    /// Changes when there is another coach.
    private var plansMade = 0
    /// OpenAI asks to say once that the app uses the athlete's ChatGPT plan.
    private(set) var hasSeenPlanUse: Bool

    private let plans: PlanStore
    @ObservationIgnored private let conversations: ConversationStore
    @ObservationIgnored private var current: Coach?
    @ObservationIgnored private let newCoach: () -> Coach
    @ObservationIgnored private let settings: UserDefaults
    private static let planUse = "hasSeenChatGPTPlanUse"

    init(
        connection: Connection, answers: Answering, plans: PlanStore,
        conversations: ConversationStore, settings: UserDefaults, today: @escaping () -> String
    ) {
        review = Review(plans: plans, answers: answers, today: today)
        self.connection = connection
        self.settings = settings
        self.plans = plans
        self.conversations = conversations
        hasSeenPlanUse = settings.bool(forKey: Self.planUse)
        newCoach = {
            Coach(answers: answers, conversations: conversations, plans: plans, today: today)
        }
    }

    /// Made when a screen first needs it, because iOS may start the app before
    /// the phone was unlocked and the conversation can be read.
    var coach: Coach {
        _ = plansMade
        if let current { return current }
        let coach = newCoach()
        current = coach
        return coach
    }

    /// Nothing when it worked, or when the athlete closed the page.
    func connect() async -> ChatGPTProblem? {
        do {
            try await connection.connect()
            if connection.state == .connected { coach.connected() }
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return error as? ChatGPTProblem ?? .other("unknown")
        }
    }

    /// Also the way to another account. False if OpenAI could not confirm it.
    func disconnect() async -> Bool {
        review.stop()
        coach.stop()
        coach.forgetThoughts()
        return await connection.disconnect()
    }

    var replacesAPlan: Bool { plans.state != .none }

    func open() {
        // A finished conversation makes room for the next one.
        if coach.isDone {
            current = nil
            plansMade += 1
        }
        isOpen = true
    }

    /// The phone may be unlocked now.
    func reload() {
        guard let current, current.isLockedOut, !conversations.isLocked else { return }
        current.stop()
        self.current = nil
        plansMade += 1
    }

    func close() {
        isOpen = false
        current?.throwAwayEarlyDraft()
    }

    func sawPlanUse() {
        hasSeenPlanUse = true
        settings.set(true, forKey: Self.planUse)
    }

    /// An unfinished conversation goes on instead.
    func title(_ start: String) -> String { coach.hasStarted ? "Continue your plan" : start }
}

extension View {
    /// Opens the way to a new plan above this screen.
    func showsCreating(when isOnTop: Bool = true) -> some View { modifier(ShowsCreating(isOnTop: isOnTop)) }
}

private struct ShowsCreating: ViewModifier {
    let isOnTop: Bool
    @Environment(Creating.self) private var creating

    func body(content: Content) -> some View {
        let isShown = Binding { creating.isOpen && isOnTop } set: { if !$0 { creating.close() } }
        content.fullScreenCover(isPresented: isShown) {
            CreateScreen(coach: creating.coach).environment(creating).tint(.accent)
        }
    }
}

struct CreateButton: View {
    var title = "Create your plan"
    @Environment(Creating.self) private var creating

    var body: some View {
        Button(creating.title(title)) { creating.open() }.buttonStyle(MainButton())
    }
}
