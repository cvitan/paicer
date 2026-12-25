import SwiftUI

/// The questions, until the outline is right.
struct ChatScreen: View {
    let coach: Coach
    @State private var draft = MessageDraft()
    /// The message field with the keyboard.
    @FocusState private var typingIn: Int?
    private var isTyping: Bool { typingIn != nil }
    /// The keyboard is closing to show the outline.
    @State private var makesRoom = false

    private static let end = "end"

    var body: some View {
        ScrollViewReader { place in
            Page {
                Label("Coach", systemImage: "bubble.left.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.data)
                    .padding(.horizontal, 4)
                // Written by the app, so opening the chat uses nothing.
                Bubble(message: Message(id: UUID(), isCoach: true, text: "What do you want to train for?"))
                ForEach(coach.messages) { Bubble(message: $0) }
                if let doing = coach.activity.text {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(doing).foregroundStyle(Color.muted)
                    }
                    .accessibilityElement(children: .combine)
                    .padding(.horizontal, 4)
                }
                if let outline = coach.outline {
                    OutlineCard(outline: outline, canBuild: coach.activity == .waiting) { coach.build() }
                }
                TroubleCard(coach: coach)
                Color.clear.frame(height: 1).id(Self.end)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture { typingIn = nil }
            .onChange(of: coach.messages) { place.scrollTo(Self.end) }
            .onChange(of: coach.activity) { withAnimation { place.scrollTo(Self.end) } }
            .onChange(of: coach.outline) {
                guard coach.outline != nil, isTyping || draft.leaving != nil else { return }
                // The keyboard would cover half of the card.
                draft.leaving = nil
                typingIn = nil
                makesRoom = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) {
                _ in
                guard makesRoom else { return }
                makesRoom = false
                withAnimation { place.scrollTo(Self.end) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .onChange(of: draft.text) {
            // They probably want something else than the outline.
            if !draft.text.allSatisfy(\.isWhitespace) { coach.throwAwayEarlyDraft() }
        }
        .onChange(of: coach.activity) {
            // For VoiceOver, once the answer is complete.
            guard coach.activity == .waiting, coach.problem == nil else { return }
            let said = coach.messages.last.flatMap { $0.isCoach ? $0.text : nil }
            let card = coach.outline == nil ? nil : "An outline is ready: Build this plan."
            let news = [said, card].compactMap { $0 }.joined(separator: " ")
            AccessibilityNotification.Announcement(news).post()
        }
    }

    private var composer: some View {
        Composer(draft: $draft, typingIn: $typingIn,
            prompt: coach.outline == nil ? "Message" : "Or say what to change",
            waiting: coach.activity == .waiting, send: coach.send, stop: coach.stop)
    }
}

struct Composer: View {
    @Binding var draft: MessageDraft
    @FocusState.Binding var typingIn: Int?
    let prompt: String
    let waiting: Bool
    /// The keyboard would cover the tabs below the chat.
    var closesKeyboard = false
    let send: (String) -> Void
    let stop: () -> Void
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 0) {
                MessageField(
                    draft: $draft,
                    prompt: prompt,
                    typingIn: $typingIn
                )
                .padding(.leading, 14)
                .padding(.vertical, 11)
                if waiting {
                    let isEmpty = draft.text.allSatisfy(\.isWhitespace)
                    Button {
                        send(draft.text)
                        draft.clear(whileTyping: typingIn != nil && !closesKeyboard)
                        if closesKeyboard { typingIn = nil }
                    } label: {
                        icon("arrow.up.circle.fill", "Send")
                    }
                    .disabled(isEmpty)
                    .opacity(isEmpty ? 0.4 : 1)
                } else {
                    Button { stop() } label: { icon("stop.circle.fill", "Stop") }
                }
            }
            .frame(minHeight: 44)
            .background(Color.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.outline) }
            // Room is short while typing with large text.
            if !(typingIn != nil && size.isAccessibilitySize) {
                HStack(spacing: 4) {
                    Text("Using ChatGPT plan ·").foregroundStyle(Color.muted)
                    Button("Manage usage") { openURL(Links.usage) }
                        .foregroundStyle(Color.accent)
                        .accessibilityAddTraits(.isLink)
                }
                .font(.footnote)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .foregroundStyle(Color.ink)
        .background(Color.page)
        .overlay(alignment: .top) { Rectangle().fill(Color.divider).frame(height: 1) }
    }

    private func icon(_ name: String, _ label: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 28))
            .foregroundStyle(Color.accent)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }
}

/// What the athlete is writing. Every message has a field of its own, because dictation hands its
/// whole text in again after the message was sent.
struct MessageDraft {
    var text = ""
    private(set) var field = 0
    /// The field before, until the new one has taken over its keyboard.
    var leaving: Int?

    mutating func clear(whileTyping: Bool) {
        text = ""
        leaving = whileTyping ? field : nil
        field += 1
    }
}

/// Where the athlete types or dictates.
struct MessageField: View {
    @Binding var draft: MessageDraft
    let prompt: String
    @FocusState.Binding var typingIn: Int?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach([draft.leaving, draft.field].compactMap { $0 }, id: \.self) { field in
                let isLeaving = field != draft.field
                TextField("Message", text: text(of: field), prompt: Text(prompt), axis: .vertical)
                    .lineLimit(1...(size.isAccessibilitySize ? 2 : 5))
                    .focused($typingIn, equals: field)
                    .accessibilityLabel("Message")
                    .accessibilityHidden(isLeaving)
                    .opacity(isLeaving ? 0 : 1)
                    .allowsHitTesting(!isLeaving)
            }
        }
        .onChange(of: draft.field) {
            // Once the new field is there. The keyboard would go away if the old one left first.
            Task { if draft.leaving != nil { typingIn = draft.field } }
        }
        .onChange(of: typingIn) { if typingIn == draft.field { draft.leaving = nil } }
    }

    private func text(of field: Int) -> Binding<String> {
        Binding { field == draft.field ? draft.text : "" } set: {
            if field == draft.field { draft.text = $0 }
        }
    }
}

extension Coach.Activity {
    /// In the chat. While a plan is built, `BuildProgress` says what happens.
    var text: String? {
        switch self {
        case .waiting: nil
        case .thinking, .writing, .checking: "Thinking…"
        case .reading: "Reading the training guide…"
        case .searching: "Looking up exercises…"
        }
    }
}

struct Bubble: View {
    let message: Message

    var body: some View {
        if message.isCoach {
            MarkdownView(message.text)
                .padding(.horizontal, 4)
                .padding(.trailing, 24)
                .accessibilityElement(children: .combine)
        } else {
            Text(message.text)
                .padding(12)
                .background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
        }
    }
}

private struct OutlineCard: View {
    let outline: Outline
    let canBuild: Bool
    let build: () -> Void
    @Environment(Creating.self) private var creating
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(outline.title).font(.headline).accessibilityAddTraits(.isHeader)
                Text(outline.when).foregroundStyle(Color.data)
            }
            Rectangle().fill(Color.divider).frame(height: 1)
            days
            Rectangle().fill(Color.divider).frame(height: 1)
            Text(outline.progression).foregroundStyle(Color.muted)
            Button("Build this plan", action: build)
                .buttonStyle(MainButton())
                .disabled(!canBuild)
                .opacity(canBuild ? 1 : 0.4)
            if creating.replacesAPlan {
                Text("Your current plan moves to Old plans.")
                    .font(.footnote).foregroundStyle(Color.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
        }
        .card(outlined: true, in: .data)
    }

    /// A row for each day, with the days in a column of their own when there is room.
    private var days: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 10) {
            ForEach(Array(outline.rows.enumerated()), id: \.offset) { _, row in
                if let day = row.day, !size.isAccessibilitySize {
                    GridRow {
                        // VoiceOver reads the row as one.
                        Text(day).fontWeight(.semibold).accessibilityHidden(true)
                        Text(row.text).frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityLabel("\(day): \(row.text)")
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        if let day = row.day { Text(day).fontWeight(.semibold) }
                        Text(row.text)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
