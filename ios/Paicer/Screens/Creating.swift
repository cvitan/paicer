import Observation
import SwiftUI

enum Links {
    static let privacy = URL(string: "https://paicer.fit/privacy.html")!
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!
}

/// What every screen that leads to a new plan shares.
@MainActor @Observable
final class Creating {
    let connection: Connection
    private(set) var coach: Coach
    private(set) var isOpen = false
    /// OpenAI asks to say once that the app uses the athlete's ChatGPT plan.
    private(set) var hasSeenPlanUse: Bool

    private let plans: PlanStore
    @ObservationIgnored private let newCoach: () -> Coach
    @ObservationIgnored private let settings: UserDefaults
    private static let planUse = "hasSeenChatGPTPlanUse"

    init(
        connection: Connection, answers: Answering, plans: PlanStore,
        conversations: ConversationStore, settings: UserDefaults, today: @escaping () -> String
    ) {
        self.connection = connection
        self.settings = settings
        self.plans = plans
        hasSeenPlanUse = settings.bool(forKey: Self.planUse)
        newCoach = {
            Coach(answers: answers, conversations: conversations, plans: plans, today: today)
        }
        coach = newCoach()
    }

    var replacesAPlan: Bool { plans.state != .none }

    func open() {
        // A finished conversation makes room for the next one.
        if coach.isDone { coach = newCoach() }
        isOpen = true
    }

    func close() { isOpen = false }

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
