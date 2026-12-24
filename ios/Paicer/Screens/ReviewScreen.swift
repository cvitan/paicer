import SwiftUI

struct ReviewScreen: View {
    let review: Review
    let store: PlanStore
    @Environment(Creating.self) private var creating
    @State private var draft = MessageDraft()
    @FocusState private var typingIn: Int?

    var body: some View {
        if creating.connection.state != .connected {
            ConnectScreen()
        } else if !creating.hasSeenPlanUse {
            PlanUseScreen()
        } else {
            chat
        }
    }

    private var chat: some View {
        ScrollViewReader { place in
            Page {
                if review.messages.isEmpty {
                    Text("What would you like to discuss?").font(.title2.bold())
                    Text("Ask about a workout, talk through your week or plan ahead. An unticked workout just means I don’t know how it went.")
                        .foregroundStyle(Color.muted)
                }
                ForEach(review.messages) { Bubble(message: $0) }
                if review.work != nil {
                    if review.arriving.isEmpty {
                        ProgressView("Thinking…")
                    } else {
                        Text(review.arriving)
                    }
                }
                if let problem = review.problem {
                    Text(problem).card(.raised)
                }
                if review.work == nil, review.messages.last?.isCoach == false {
                    Button("Try again") { review.retry() }.buttonStyle(OutlinedButton())
                }
                if review.work == nil {
                    Menu {
                        ForEach(store.plan?.weeks ?? [], id: \.number) { item in
                            Button("Week \(item.number) · \(item.dates)") { review.begin(item.number) }
                        }
                    } label: {
                        Label("Weekly check-in", systemImage: "calendar")
                            .foregroundStyle(Color.data).frame(minHeight: 44)
                    }
                }
                Color.clear.frame(height: 1).id("end")
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: review.messages) { place.scrollTo("end") }
            .onChange(of: review.work == nil) { place.scrollTo("end") }
            .onAppear { place.scrollTo("end") }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Composer(draft: $draft, typingIn: $typingIn, prompt: "Message",
                waiting: review.work == nil, send: review.send, stop: review.stop)
        }
    }
}
