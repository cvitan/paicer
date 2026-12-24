import SwiftUI

/// The weeks of the plan, as they are written.
struct BuildingScreen: View {
    let coach: Coach

    var body: some View {
        Page {
            // By place, because Coach may number two weeks the same until the check.
            ForEach(Array(coach.weeks.enumerated()), id: \.offset) { _, week in
                let count = week.workouts == 1 ? "1 workout" : "\(week.workouts) workouts"
                if let found = coach.preview?.weeks.first(where: { $0.number == week.week }) {
                    NavigationLink {
                        WeekPage(week: found, dated: true, today: "")
                            .navigationTitle("Week \(week.week)")
                    } label: {
                        LinkRow(title: "Week \(week.week)", detail: count)
                    }
                    .buttonStyle(.plain)
                } else {
                    TitleAndDetail(title: "Week \(week.week)", detail: count).card()
                }
            }
            if let doing {
                HStack(spacing: 12) {
                    ProgressView()
                    TitleAndDetail(title: doing.title, detail: doing.detail)
                }
                .card(outlined: true)
                .accessibilityElement(children: .combine)
                Text("Keep Paicer open until it's done.")
                    .font(.subheadline).foregroundStyle(Color.muted)
                    .padding(.horizontal, 4)
            }
            TroubleCard(coach: coach)
        }
        .onChange(of: coach.weeks.count) { before, now in
            if now > before { AccessibilityNotification.Announcement("Week \(now) is ready").post() }
        }
    }

    private var doing: (title: String, detail: String)? {
        switch coach.activity {
        case .waiting: nil
        case .writing where coach.isRevising: ("Improving your plan…", "")
        case .writing: ("Week \((coach.weeks.last?.week ?? 0) + 1)", "Writing…")
        case .thinking where coach.weeks.isEmpty: ("Getting ready…", "")
        case .thinking, .checking: ("Checking your plan…", "")
        case .reading, .searching: (coach.activity.text(isBuilding: true) ?? "", "")
        }
    }
}
