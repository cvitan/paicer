import SwiftUI

/// A plan by week. `week` is a place in `plan.weeks`. With `dated`, days have
/// dates and `today` is marked.
struct PlanTabs: View {
    let plan: Plan
    let dated: Bool
    let today: String
    @Binding var week: Int
    /// Given for the athlete's own plan, which has settings and no other title.
    var openSettings: (() -> Void)?
    @State private var tab = Tab.week

    private enum Tab { case week, plan }

    var body: some View {
        TabView(selection: $tab) {
            WeekScreen(plan: plan, dated: dated, today: today, week: $week)
                .tabItem { Label("Week", systemImage: "calendar") }
                .tag(Tab.week)
            PlanScreen(plan: plan, dated: dated, today: today) { chosen in
                week = chosen
                tab = .week
            }
            .tabItem { Label("Plan", systemImage: "list.bullet") }
            .tag(Tab.plan)
        }
        .modifier(OwnPlanBar(title: tab == .week ? "Your week" : "Your plan", openSettings: openSettings))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct OwnPlanBar: ViewModifier {
    let title: String
    let openSettings: (() -> Void)?

    func body(content: Content) -> some View {
        if let openSettings {
            content.navigationTitle(title).toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: openSettings) { Label("Settings", systemImage: "gearshape") }
                }
            }
        } else {
            content
        }
    }
}
