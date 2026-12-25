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
            .onChange(of: review.work == nil) { _, finished in
                if let preview = review.preview {
                    typingIn = nil
                    place.scrollTo(preview.id, anchor: .top)
                } else {
                    place.scrollTo("end")
                }
                // For VoiceOver, once the answer is complete.
                if finished, let news = review.news {
                    AccessibilityNotification.Announcement(news).post()
                }
            }
            .onChange(of: review.problem) { _, problem in
                if let problem { AccessibilityNotification.Announcement(problem).post() }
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
                ChangeView(change: change)
            }
            Divider()
            DisclosureGroup("Show in plan file") { FileLines(lines: preview.lines).padding(.top, 8) }
                .tint(Color.data)
            Text("Your current version goes to Old plans. You can undo this change in Settings.")
                .font(.footnote).foregroundStyle(Color.muted)
            Button("Save change") { review.save(preview) }.buttonStyle(MainButton())
            Button("Keep as is") { review.keep() }.buttonStyle(OutlinedButton())
        }
        .card(outlined: true, in: .data)
    }
}

private struct ChangeView: View {
    let change: Change

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(change.title).font(.headline)
            switch change.kind {
            case .added: Text("New").font(.subheadline).foregroundStyle(Color.muted)
            case .removed: Text("Removed").font(.subheadline).foregroundStyle(Color.muted)
            case .changed: EmptyView()
            }
            // A new description mostly repeats the other changes, so then it is only named.
            let facts = change.rows.filter { !$0.wording }
            let rows = facts.isEmpty ? change.rows : facts
            ForEach(rows.indices, id: \.self) { row(rows[$0]) }
            if rows.count < change.rows.count {
                Text("Description updated").font(.subheadline).foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ row: Change.Row) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if !row.label.isEmpty {
                Text(row.label).font(.subheadline).foregroundStyle(Color.muted)
            }
            text(row).textSelection(.enabled)
                .accessibilityLabel(spoken(row))
        }
    }

    private func text(_ row: Change.Row) -> Text {
        let old = row.current.map { Text(verbatim: $0).strikethrough().foregroundStyle(Color.muted) }
        let new = row.proposed.map { Text(verbatim: $0).fontWeight(.medium) }
        guard let old else { return new ?? Text(verbatim: "") }
        guard let new else { return old }
        // Long texts go below each other.
        let isLong = max(row.current?.count ?? 0, row.proposed?.count ?? 0) > 24
        return old + Text(verbatim: isLong ? "\n" : "  →  ").foregroundStyle(Color.muted) + new
    }

    private func spoken(_ row: Change.Row) -> String {
        switch (row.current, row.proposed) {
        case (let old?, let new?): "from \(old) to \(new)"
        case (let old?, nil): "removed: \(old)"
        case (nil, let new?): "new: \(new)"
        case (nil, nil): ""
        }
    }
}

/// The changed lines of the plan file. They scroll sideways instead of wrapping.
private struct FileLines: View {
    let lines: [FileLine]

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(lines.indices, id: \.self) { i in
                    let line = lines[i]
                    Text(verbatim: "\(sign(line)) \(line.text)")
                        .foregroundStyle([.same, .gap].contains(line.kind) ? Color.muted : Color.ink)
                        .padding(.horizontal, 10).padding(.vertical, 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(color(line))
                        .accessibilityLabel(spoken(line))
                }
            }
            .font(.footnote.monospaced())
            .fixedSize()
            .padding(.vertical, 8)
        }
        .background(Color.page, in: RoundedRectangle(cornerRadius: 8))
    }

    private func sign(_ line: FileLine) -> String {
        switch line.kind {
        case .removed: "−"
        case .added: "+"
        case .same, .gap: " "
        }
    }

    private func color(_ line: FileLine) -> Color {
        switch line.kind {
        case .removed: Color.brand.opacity(0.18)
        case .added: Color.data.opacity(0.18)
        case .same, .gap: .clear
        }
    }

    private func spoken(_ line: FileLine) -> String {
        switch line.kind {
        case .removed: "Removed: \(line.text)"
        case .added: "Added: \(line.text)"
        case .same, .gap: line.text
        }
    }
}
