import SwiftUI

/// Connecting, the conversation or the plan being built, whichever is next.
struct CreateScreen: View {
    let coach: Coach
    @Environment(Creating.self) private var creating
    @State private var asksToStop = false
    @State private var asksToStartOver = false

    private var keepsScreenOn: Bool { coach.isBuilding && coach.activity != .waiting }

    var body: some View {
        NavigationStack {
            Group {
                if [.none, .planNotAllowed].contains(creating.connection.state) {
                    ConnectScreen()
                } else if !creating.hasSeenPlanUse {
                    PlanUseScreen()
                } else if coach.isBuilding {
                    BuildingScreen(coach: coach)
                } else {
                    ChatScreen(coach: coach)
                }
            }
            .navigationTitle(coach.isBuilding ? "Building your plan" : "Create your plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if coach.hasStarted || creating.connection.state != .none {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            if creating.connection.state != .none {
                                Button("Use another ChatGPT account") {
                                    Task { _ = await creating.disconnect() }
                                }
                            }
                            if coach.hasStarted {
                                Button("Start over", role: .destructive) { asksToStartOver = true }
                            }
                        } label: {
                            Label("More", systemImage: "ellipsis")
                        }
                    }
                }
                CloseButton {
                    if coach.isBuilding, coach.activity != .waiting {
                        asksToStop = true
                    } else {
                        creating.close()
                    }
                }
            }
            .alert("Stop building?", isPresented: $asksToStop) {
                Button("Stop", role: .destructive) {
                    coach.stop()
                    creating.close()
                }
                Button("Keep building", role: .cancel) {}
            } message: {
                Text("The finished weeks are saved.")
            }
            .alert("Start over?", isPresented: $asksToStartOver) {
                Button("Start over", role: .destructive) { coach.startOver() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your conversation will be deleted.")
            }
        }
        // Out here, because a week that is opened covers everything inside.
        .onChange(of: keepsScreenOn, initial: true) {
            UIApplication.shared.isIdleTimerDisabled = keepsScreenOn
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

/// What went wrong, and the way on.
struct TroubleCard: View {
    let coach: Coach
    @Environment(Creating.self) private var creating
    @Environment(\.openURL) private var openURL
    @State private var isConnecting = false
    /// What went wrong while connecting again.
    @State private var connecting: ChatGPTProblem?

    var body: some View {
        if let text {
            VStack(alignment: .leading, spacing: 12) {
                Text(text).accessibilityAddTraits(.updatesFrequently)
                if let connecting { Text(connecting.text).foregroundStyle(Color.muted) }
                buttons
            }
            .card(.raised)
        }
    }

    private var text: String? {
        switch coach.problem {
        case .chatGPT(.notEligible): ChatGPTProblem.notEligible.text
        case .chatGPT(let problem):
            "\(problem.text) \(coach.isBuilding ? "The finished weeks are" : "Your conversation is") saved."
        case .stuck:
            coach.isBuilding
                ? "Coach couldn't finish the plan. The draft is saved."
                : "Coach got stuck. Your conversation is saved."
        case .notSaved: "Paicer couldn't save your plan. The draft is kept."
        case nil where coach.isBuilding && coach.activity == .waiting:
            coach.saidWhileBuilding ?? "Building stopped. The finished weeks are saved."
        case nil where coach.owesAnAnswer: "Coach hasn't answered yet."
        case nil: nil
        }
    }

    @ViewBuilder private var buttons: some View {
        switch coach.problem {
        case .chatGPT(.notEligible):
            Button("Use another ChatGPT account") { Task { _ = await creating.disconnect() } }
                .buttonStyle(MainButton())
        case .chatGPT(.notConnected): connect("Connect again")
        case .chatGPT(.planNotAllowed): connect("Allow use of my plan")
        case .chatGPT(.usageLimit):
            Button("Manage usage") { openURL(Links.usage) }.buttonStyle(MainButton())
            Button("Try again") { coach.carryOn() }.buttonStyle(OutlinedButton())
        default:
            Button(coach.isBuilding ? "Continue building" : "Try again") { coach.carryOn() }
                .buttonStyle(MainButton())
        }
        if coach.isBuilding {
            Button("Change the outline") { coach.changeOutline() }.buttonStyle(OutlinedButton())
        }
    }

    private func connect(_ title: String) -> some View {
        ContinueWithChatGPT(title: title, isBusy: isConnecting) {
            isConnecting = true
            Task {
                connecting = await creating.connect()
                isConnecting = false
                if creating.connection.state == .connected, connecting == nil { coach.carryOn() }
            }
        }
    }
}
