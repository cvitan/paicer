import SwiftUI

/// Example plans until there is a plan, and then that plan.
struct RootScreen: View {
    let store: PlanStore
    let creating: Creating
    let now: () -> String

    @State private var today: String
    @State private var week: Int
    @State private var showsSettings = false
    @Environment(\.scenePhase) private var phase

    init(store: PlanStore, creating: Creating, now: @escaping () -> String) {
        self.store = store
        self.creating = creating
        self.now = now
        let today = now()
        _today = State(initialValue: today)
        _week = State(initialValue: store.plan?.currentWeek(on: today) ?? 0)
    }

    var body: some View {
        Group {
            switch store.state {
            case .none:
                NavigationStack {
                    ExamplesScreen(files: PlanFiles(store: store, opened: showCurrentWeek))
                }
            case .plan(let plan):
                NavigationStack {
                    // The file can become shorter before the week is chosen again.
                    let shown = Binding { min(week, plan.weeks.count - 1) } set: { week = $0 }
                    PlanTabs(plan: plan, dated: true, today: today, week: shown) {
                        showsSettings = true
                    }
                }
                .sheet(isPresented: $showsSettings) {
                    SettingsScreen(
                        files: PlanFiles(store: store) {
                            showsSettings = false
                            showCurrentWeek()
                        })
                }
            case .broken(let problems, let canRestore):
                BrokenPlanScreen(
                    problems: problems, canRestore: canRestore,
                    files: PlanFiles(store: store, opened: showCurrentWeek))
            }
        }
        // Settings shows it itself, because it covers this screen.
        .showsCreating(when: !showsSettings)
        .onChange(of: creating.coach.isDone) {
            if creating.coach.isDone {
                showCurrentWeek()
                showsSettings = false
                creating.close()
                creating.coach.times.opens()
            }
        }
        .onChange(of: phase) { if phase == .active { comeBack() } }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .receive(on: DispatchQueue.main)
        ) { _ in comeBack() }
    }

    private func comeBack() {
        let lastDay = today, lastPlan = store.plan?.id
        store.reload()
        creating.connection.reload()
        creating.reload()
        today = now()
        guard let plan = store.plan else { return }
        week = weekAfterReturning(
            selected: week, lastDay: lastDay, today: today, lastPlan: lastPlan, plan: plan)
    }

    private func showCurrentWeek() {
        today = now()
        week = store.plan?.currentWeek(on: today) ?? 0
    }
}
