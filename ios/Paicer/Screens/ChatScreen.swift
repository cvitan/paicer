import SwiftUI

/// The questions, until the outline is right.
struct ChatScreen: View {
    let coach: Coach
    @State private var text = ""
    @FocusState private var isTyping: Bool
    /// The keyboard is closing to show the outline.
    @State private var makesRoom = false
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.openURL) private var openURL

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
                if let doing = coach.activity.text(isBuilding: false) {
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
            .onChange(of: coach.messages) { place.scrollTo(Self.end) }
            .onChange(of: coach.activity) { withAnimation { place.scrollTo(Self.end) } }
            .onChange(of: coach.outline) {
                guard coach.outline != nil, isTyping else { return }
                // The keyboard would cover half of the card.
                isTyping = false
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
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    "Message", text: $text,
                    prompt: Text(coach.outline == nil ? "Message" : "Or say what to change"),
                    axis: .vertical
                )
                .lineLimit(1...(size.isAccessibilitySize ? 2 : 5))
                .focused($isTyping)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.outline) }
                .accessibilityLabel("Message")
                if coach.activity == .waiting {
                    Button {
                        coach.send(text)
                        text = ""
                    } label: {
                        icon("arrow.up.circle.fill", "Send")
                    }
                    .disabled(text.allSatisfy(\.isWhitespace))
                    .opacity(text.allSatisfy(\.isWhitespace) ? 0.4 : 1)
                } else {
                    Button { coach.stop() } label: { icon("stop.circle.fill", "Stop") }
                }
            }
            // Room is short while typing with large text.
            if !(isTyping && size.isAccessibilitySize) {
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
            .font(.system(size: 32))
            .foregroundStyle(Color.accent)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }
}

extension Coach.Activity {
    func text(isBuilding: Bool) -> String? {
        switch self {
        case .waiting: nil
        case .thinking: "Thinking…"
        case .reading: "Reading the training guide…"
        case .searching: "Looking up exercises…"
        case .writing: "Writing…"
        case .checking: isBuilding ? "Checking your plan…" : "Thinking…"
        }
    }
}

private struct Bubble: View {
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
            Text("Want to change anything first?")
            if creating.replacesAPlan {
                Text("Your current plan moves to Old plans.")
                    .font(.subheadline).foregroundStyle(Color.muted)
            }
            Button("Build this plan", action: build)
                .buttonStyle(MainButton())
                .disabled(!canBuild)
                .opacity(canBuild ? 1 : 0.4)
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
