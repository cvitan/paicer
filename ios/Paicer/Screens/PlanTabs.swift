import SwiftUI

/// A plan by week. `week` is a place in `plan.weeks`. With `dated`, days have
/// dates and `today` is marked.
struct PlanTabs: View {
    let plan: Plan
    let dated: Bool
    let today: String
    @Binding var week: Int

    var body: some View {
        TabView {
            WeekScreen(plan: plan, dated: dated, today: today, week: $week)
                .tabItem { Label("Week", systemImage: "calendar") }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
