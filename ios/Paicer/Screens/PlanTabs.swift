import SwiftUI

/// A plan by week. `week` is a place in `plan.weeks`. With `dated`, days have
/// dates and `today` is marked.
struct PlanTabs: View {
    let plan: Plan
    let dated: Bool
    let today: String
    @Binding var week: Int
    var store: PlanStore?
    /// Given for the athlete's own plan, which has settings and no other title.
    var openSettings: (() -> Void)?
    @State private var tab = Tab.week

    @Environment(Creating.self) private var creating
    private enum Tab { case week, plan, coach }

    var body: some View {
        TabView(selection: $tab) {
            WeekScreen(
                plan: plan, dated: dated, today: today, title: openSettings == nil ? nil : "Your week",
                week: $week, store: store, checkIn: { number in
                    creating.review.begin(number)
                    tab = .coach
                })
                .modifier(CreateBelow(isShown: openSettings == nil))
                .tabItem { Label("Week", systemImage: "calendar") }
                .tag(Tab.week)
            PlanScreen(plan: plan, dated: dated, today: today) { chosen in
                week = chosen
                tab = .week
            }
            .modifier(CreateBelow(isShown: openSettings == nil))
            .tabItem { Label("Plan", systemImage: "list.bullet") }
            .tag(Tab.plan)
            if let store {
                ReviewScreen(review: creating.review, store: store, today: today)
                    .tabItem { Label("Coach", systemImage: "bubble.left") }
                    .tag(Tab.coach)
            }
        }
        .modifier(OwnPlanBar(isWeek: tab == .week, isCoach: tab == .coach, openSettings: openSettings))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Create your plan, at the bottom of an example.
private struct CreateBelow: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            if isShown {
                CreateButton().padding(.horizontal, 16).padding(.vertical, 10).background(Color.page)
            }
        }
    }
}

private struct OwnPlanBar: ViewModifier {
    let isWeek, isCoach: Bool
    let openSettings: (() -> Void)?

    func body(content: Content) -> some View {
        if let openSettings {
            content.navigationTitle(isWeek ? "Your week" : isCoach ? "Coach" : "Your plan").toolbar {
                if isWeek {
                    // The week shows this title itself, larger.
                    ToolbarItem(placement: .principal) { Text("").accessibilityHidden(true) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openSettings) { Label("Settings", systemImage: "gearshape") }
                }
            }
        } else {
            content
        }
    }
}
