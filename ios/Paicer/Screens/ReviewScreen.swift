import SwiftUI

struct ReviewScreen: View {
    let review: Review
    let store: PlanStore
    let today: String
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
                if let preview = review.preview {
                    ChangeCard(preview: preview, review: review).id(preview.id)
                }
                if review.preview == nil, review.work == nil, review.messages.last?.isCoach == false {
                    Button("Try again") { review.retry() }.buttonStyle(OutlinedButton())
                }
                if review.preview == nil, review.work == nil {
                    checkIn
                }
                Color.clear.frame(height: 1).id("end")
            }
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture { typingIn = nil }
            .onChange(of: review.messages) { place.scrollTo("end") }
            .onChange(of: review.work == nil) {
                if let preview = review.preview {
                    typingIn = nil
                    place.scrollTo(preview.id, anchor: .top)
                } else {
                    place.scrollTo("end")
                }
            }
            .onAppear {
                if let preview = review.preview { place.scrollTo(preview.id, anchor: .top) }
                else { place.scrollTo("end") }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if review.preview == nil {
                Composer(draft: $draft, typingIn: $typingIn, prompt: "Message",
                    waiting: review.work == nil, closesKeyboard: true, send: review.send, stop: review.stop)
            }
        }
    }
}

extension ReviewScreen {
    @ViewBuilder private var checkIn: some View {
        let weeks = store.checkIns(on: today)
        if weeks.count == 1 {
            Button { review.begin(weeks[0].number) } label: { checkInLabel("Check in on week \(weeks[0].number)") }
        } else if !weeks.isEmpty {
            Menu {
                ForEach(weeks, id: \.number) { item in
                    Button("Week \(item.number) · \(item.dates)") { review.begin(item.number) }
                }
            } label: {
                checkInLabel("Weekly check-in")
            }
        }
    }

    private func checkInLabel(_ text: String) -> some View {
        Label(text, systemImage: "calendar").foregroundStyle(Color.data).frame(minHeight: 44)
    }
}

private struct ChangeCard: View {
    let preview: Preview
    let review: Review

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Review changes").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            let changes = preview.changes
            ForEach(changes.indices, id: \.self) { i in
                let change = changes[i]
                if i == 0 || changes[i-1].week != change.week {
                    Text(change.week == 0 ? "Plan details" : "Week \(change.week)")
                        .font(.headline).foregroundStyle(Color.data).accessibilityAddTraits(.isHeader)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(change.title).font(.headline)
                    side("Current", change.current ?? "No session or entry")
                    side("Proposed", change.proposed ?? "Remove")
                }
                Divider()
            }
            DisclosureGroup("Exact file edits") {
                ForEach(preview.replacements.indices, id: \.self) { i in
                    let edit = preview.replacements[i]
                    side("Current", edit.old)
                    side("Proposed", edit.new)
                }
                .font(.footnote.monospaced())
            }
            Text("Your current version goes to Old plans. You can undo this change in Settings.")
                .font(.footnote).foregroundStyle(Color.muted)
            Button("Save change") { review.save(preview) }.buttonStyle(MainButton())
            Button("Keep as is") { review.keep() }.buttonStyle(OutlinedButton())
        }
        .card(outlined: true, in: .data)
    }

    private func side(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.data)
            Text(verbatim: text).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
