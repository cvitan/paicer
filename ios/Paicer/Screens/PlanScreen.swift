import SwiftUI

/// The whole plan: what it is about, then every phase with its weeks.
struct PlanScreen: View {
    let plan: Plan
    let dated: Bool
    let today: String
    /// Called with a place in `plan.weeks`.
    let open: (Int) -> Void

    var body: some View {
        Page {
            Overview(text: plan.overview).padding(.horizontal, 4)
            ForEach(plan.phases.indices, id: \.self) { index in
                let phase = plan.phases[index]
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(phase.name).font(.headline).accessibilityAddTraits(.isHeader)
                        Text(dated ? phase.dates : weekNumbers(phase))
                            .font(.subheadline).foregroundStyle(Color.muted)
                    }
                    MarkdownView(phase.description).font(.subheadline)
                }
                .card(.raised)
                .padding(.top, 10)
                ForEach(phase.weeks, id: \.number) { week in
                    Button { open(plan.weeks.firstIndex(of: week) ?? 0) } label: {
                        WeekRow(week: week, dated: dated, isCurrent: isCurrent(week))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func weekNumbers(_ phase: Phase) -> String {
        let first = phase.weeks.first?.number ?? 0, last = phase.weeks.last?.number ?? 0
        return first == last ? "Week \(first)" : "Weeks \(first)–\(last)"
    }

    private func isCurrent(_ week: Week) -> Bool {
        dated && week.start <= today && today <= week.end
    }
}

private struct WeekRow: View {
    let week: Week
    let dated, isCurrent: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let count = week.workouts.count == 1 ? "1 workout" : "\(week.workouts.count) workouts"
        LinkRow(
            title: "Week \(week.number)" + (isCurrent ? " · This week" : ""),
            detail: dated ? "\(week.dates) · \(count)" : count,
            outlined: isCurrent, subtleBorder: scheme == .light
        )
    }
}

/// Starts with four lines, because overviews can be long.
private struct Overview: View {
    let text: String
    @State private var isOpen = false

    var body: some View {
        let start = opening
        VStack(alignment: .leading, spacing: 8) {
            if isOpen || start == nil {
                MarkdownView(text)
            } else if let start {
                Text(inline(start)).lineLimit(4)
            }
            if start != nil {
                Button(isOpen ? "Less" : "More") { isOpen.toggle() }
                    .foregroundStyle(Color.accent)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
    }

    /// The first few texts, or none when there is no more than fits anyway.
    private var opening: String? {
        let all = blocks(text)
        if all.count == 1, text.count < 140 { return nil }
        let texts = all.compactMap { block -> String? in
            switch block {
            case .paragraph(let text): text
            case .item(let marker, let text): "\(marker) \(text)"
            case .heading, .table: nil
            }
        }
        return texts.isEmpty ? nil : texts.prefix(4).joined(separator: "\n")
    }
}
