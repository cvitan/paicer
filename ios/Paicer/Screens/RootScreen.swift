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
                    PlanTabs(plan: plan, dated: true, today: today, week: shown,
                        store: store.historyUnavailable ? nil : store) {
                        showsSettings = true
                    }
                }
                .safeAreaInset(edge: .top) {
                    if store.historyUnavailable {
                        HStack {
                            Text("Training history unavailable. Checkmarks and Coach are paused.")
                            Button("Retry") { store.reload() }.frame(minHeight: 44)
                        }
                        .font(.subheadline).padding(.horizontal).background(Color.raised)
                    }
                }
                .id(store.history.instance)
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
        .task(id: creating.coach.isDone) {
            guard creating.coach.isDone else { return }
            showCurrentWeek()
            // The last blocks fall into place, also when the draft was complete before the tap.
            try? await Task.sleep(for: .seconds(1))
            // Closed by hand meanwhile, and another one was started.
            guard !Task.isCancelled else { return }
            showsSettings = false
            creating.close()
            creating.coach.times.opens()
        }
        .onChange(of: store.baseline) { creating.review.invalidateIfNeeded() }
        .onChange(of: store.historyUnavailable) {
            if store.historyUnavailable { creating.review.stop() }
        }
        .onChange(of: store.history.instance) { creating.review.stop() }
        .onChange(of: phase) { if phase == .active { comeBack() } }
        .onReceive(
            NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
                .receive(on: DispatchQueue.main)
        ) { _ in comeBack() }
    }

    private func comeBack() {
        let lastDay = today, lastPlan = store.plan?.id
        store.reload()
        creating.review.invalidateIfNeeded()
        creating.connection.reload()
        creating.reload()
        today = now()
        guard let plan = store.plan else { return }
        week = weekAfterReturning(
            selected: week, lastDay: lastDay, today: today, lastPlan: lastPlan, plan: plan)
    }

    private func showCurrentWeek() {
        creating.review.stop()
        today = now()
        week = store.plan?.currentWeek(on: today) ?? 0
    }
}
