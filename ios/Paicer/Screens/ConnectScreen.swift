import SwiftUI

/// Says what goes where before OpenAI's page opens.
struct ConnectScreen: View {
    @Environment(Creating.self) private var creating
    @Environment(\.openURL) private var openURL
    @State private var isBusy = false
    @State private var problem: ChatGPTProblem?

    private var isRefused: Bool { creating.connection.state == .planNotAllowed }

    var body: some View {
        Page {
            Text(
                isRefused
                    ? ChatGPTProblem.planNotAllowed.text
                    : "Paicer uses your own ChatGPT plan to coach you."
            )
            .font(.title2.bold())
            .padding(.horizontal, 4)
            // OpenAI's pages disagree about the other accounts.
            Text("Works with ChatGPT Plus and Pro. Other accounts may not work.")
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 4)
                .padding(.bottom, 8)
            TitleAndDetail(title: "Sent to OpenAI", detail: "Your messages, plan and workout checkmarks").card()
            TitleAndDetail(title: "Sent to Paicer", detail: "Nothing").card()
            Button { openURL(Links.install) } label: {
                LinkRow(
                    title: "Can't use ChatGPT here?",
                    detail: "Make your plan on a computer with Claude Code or Codex, then open the file in Paicer."
                )
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isLink)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if let problem {
                    Text(problem.text).frame(maxWidth: .infinity, alignment: .leading).card(.raised)
                }
                ContinueWithChatGPT(
                    title: isRefused ? "Allow use of my plan" : "Continue with ChatGPT", isBusy: isBusy
                ) {
                    isBusy = true
                    problem = nil
                    Task {
                        problem = await creating.connect()
                        isBusy = false
                    }
                }
                if creating.connection.state != .none {
                    Button("Use another ChatGPT account") { Task { _ = await creating.disconnect() } }
                        .buttonStyle(OutlinedButton())
                        .disabled(isBusy)
                }
                Button("Privacy policy") { openURL(Links.privacy) }
                    .foregroundStyle(Color.accent)
                    .frame(minHeight: 44)
                    .accessibilityAddTraits(.isLink)
            }
            .padding(16)
            .background(Color.page)
        }
    }
}

/// Shown once, after the first sign-in, as OpenAI asks.
struct PlanUseScreen: View {
    @Environment(Creating.self) private var creating

    var body: some View {
        Page {
            VStack(spacing: 16) {
                Image("ChatGPT").resizable().frame(width: 64, height: 64).accessibilityHidden(true)
                Text("You're using your ChatGPT plan")
                    .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(
                    "Using Coach in Paicer counts toward your ChatGPT usage. You can manage it in ChatGPT's settings."
                )
                .foregroundStyle(Color.muted)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
        }
        .safeAreaInset(edge: .bottom) {
            Button("Got it") { creating.sawPlanUse() }
                .buttonStyle(MainButton())
                .padding(16)
                .background(Color.page)
        }
    }
}

/// ChatGPT in Settings.
struct ChatGPTScreen: View {
    @Environment(Creating.self) private var creating
    @Environment(\.openURL) private var openURL
    @State private var asks = false
    @State private var isBusy = false
    @State private var isUnconfirmed = false

    var body: some View {
        Group {
            if creating.connection.state == .connected {
                if creating.hasSeenPlanUse { connected } else { PlanUseScreen() }
            } else {
                ConnectScreen()
            }
        }
        .navigationTitle("ChatGPT")
        .alert("Disconnect ChatGPT?", isPresented: $asks) {
            Button("Disconnect", role: .destructive) {
                isBusy = true
                Task {
                    isUnconfirmed = !(await creating.disconnect())
                    isBusy = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your plans and your conversation stay on this phone.")
        }
        .alert("Disconnected on this phone", isPresented: $isUnconfirmed) {
            Button("OK") {}
        } message: {
            Text(
                "Paicer has forgotten your sign-in, but OpenAI couldn't confirm it. You can also remove Paicer in ChatGPT's settings."
            )
        }
    }

    private var connected: some View {
        Page {
            TitleAndDetail(title: "Connected", detail: "Coach uses your ChatGPT plan").card()
            Button { openURL(Links.usage) } label: { LinkRow(title: "Manage usage", detail: "") }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
            Button("Disconnect") { asks = true }
                .buttonStyle(OutlinedButton())
                .disabled(isBusy)
                .padding(.top, 10)
        }
    }
}
