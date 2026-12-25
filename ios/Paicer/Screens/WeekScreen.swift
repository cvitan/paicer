import SwiftUI

struct WeekScreen: View {
    let plan: Plan
    let dated: Bool
    let today: String
    /// Shown large above the week. An example has its name in the bar instead.
    let title: String?
    @Binding var week: Int
    var store: PlanStore?
    let checkIn: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let title {
                Text(title)
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .accessibilityAddTraits(.isHeader)
            }
            if let store {
                let progress = WeekProgress(workouts: plan.weeks[week].workouts, ticks: store.history.ticks)
                VStack(alignment: .leading, spacing: 8) {
                    Text(progress.label)
                        .font(.subheadline).foregroundStyle(Color.muted)
                    if progress.required > 0 {
                        HStack(spacing: 4) {
                            ForEach(0..<progress.required, id: \.self) { index in
                                Capsule().fill(index < progress.requiredDone ? Color.brand : Color.divider)
                            }
                        }
                        .frame(height: 5)
                        .accessibilityHidden(true)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(progress.spoken)
                .padding(.horizontal, 16).padding(.top, 6)
            }
            WeekBar(title: weekTitle, dates: dated ? plan.weeks[week].dates : nil, week: $week, count: plan.weeks.count)
                .padding([.horizontal, .top], 16)
            // Pages, so that swiping sideways changes the week.
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(plan.weeks.indices, id: \.self) { index in
                        WeekPage(
                            week: plan.weeks[index], dated: dated, today: today, store: store,
                            checkIn: checkIn, current: index == plan.currentWeek(on: today),
                            hasEnded: dated && index == plan.weeks.count - 1
                                && plan.weeks[index].end < today
                        )
                            .containerRelativeFrame(.horizontal)
                            .accessibilityHidden(index != week)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: Binding { week } set: { week = $0 ?? week })
            .scrollIndicators(.hidden)
        }
        .background(Color.page)
    }

    private var weekTitle: String {
        let number = plan.weeks[week].number
        return dated ? "Week \(number)" : "Week \(number) of \(plan.weeks.count)"
    }
}

/// Give credit for every workout. Only required workouts fill the bar.
struct WeekProgress {
    let required, requiredDone: Int
    let label, spoken: String

    init(workouts: [Workout], ticks: [String: Date]) {
        let done = workouts.filter { ticks[$0.id] != nil }
        required = workouts.filter { !$0.optional }.count
        requiredDone = done.filter { !$0.optional }.count
        if required == workouts.count && required > 0 {
            label = "\(requiredDone) of \(required) \(required == 1 ? "workout" : "workouts") complete"
            spoken = label
        } else {
            label = done.count == 1 ? "1 workout complete" : "\(done.count) workouts complete"
            spoken = required == 0 ? label : "\(label). \(requiredDone) of \(required) required."
        }
    }
}

private struct WeekBar: View {
    let title: String
    /// Below the title. A plan without dates has none.
    let dates: String?
    @Binding var week: Int
    let count: Int

    var body: some View {
        HStack {
            step("Previous week", "chevron.left", to: week - 1)
            VStack(spacing: 0) {
                Text(title).font(.headline)
                if let dates { Text(dates).font(.footnote).foregroundStyle(Color.muted) }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement()
            .accessibilityLabel(dates.map { "\(title) · \($0)" } ?? title)
            .accessibilityAddTraits(.isHeader)
            step("Next week", "chevron.right", to: week + 1)
        }
        .foregroundStyle(Color.ink)
        .padding(4)
        .background(Color.raised, in: RoundedRectangle(cornerRadius: 12))
    }

    private func step(_ label: String, _ icon: String, to other: Int) -> some View {
        let possible = (0..<count).contains(other)
        return Button {
            withAnimation { week = other }
        } label: {
            Image(systemName: icon)
                .font(.title3.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .disabled(!possible)
        .opacity(possible ? 1 : 0.3)
    }
}

struct WeekPage: View {
    let week: Week
    let dated: Bool
    let today: String
    var store: PlanStore?
    let checkIn: (Int) -> Void
    let current: Bool
    @Environment(Creating.self) private var creating
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric private var dayWidth = Column.day
    @ScaledMetric private var sportWidth = Column.sport
    /// This was the last week of the plan, and it is over.
    var hasEnded = false

    var body: some View {
        Page {
            ForEach(week.days, id: \.first?.id) { workouts in
                let isToday = dated && workouts[0].date == today
                DayRow(workouts: workouts, dated: dated, isToday: isToday, store: store)
                    .card(outlined: isToday, subtleBorder: scheme == .light)
            }
            // Below the workouts, so that it moves nothing when the last one is ticked.
            if let store, creating.review.canBegin, let number = store.invitation(on: today), current || number == week.number {
                Button { checkIn(number) } label: {
                    HStack(spacing: Column.gap) {
                        // In the columns of the workouts above, so that the text lines up.
                        let bubble = Image(systemName: "bubble.left").font(.title2)
                        if size.isAccessibilitySize {
                            bubble
                        } else {
                            bubble.frame(width: dayWidth)
                            Color.clear.frame(width: 1 + Column.gap + sportWidth, height: 1)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("How did week \(number) go?").font(.headline)
                            Text("Check in with Coach").font(.subheadline)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.data)
                .card(Color.data.opacity(0.11))
            }
            MarkdownView(week.description)
                .font(.subheadline)
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 4)
            if hasEnded { CreateButton(title: "Start a new plan").padding(.top, 10) }
        }
    }
}

/// The widths that Week's rows share.
private enum Column {
    static let day = 36.0, sport = 26.0, gap = 10.0
}

/// One day with its workouts, usually one.
private struct DayRow: View {
    let workouts: [Workout]
    let dated, isToday: Bool
    let store: PlanStore?
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric private var dayWidth = Column.day
    @ScaledMetric private var sportWidth = Column.sport

    var body: some View {
        if workouts.count == 1 {
            // The day is part of the button, so that a tap anywhere opens the workout.
            row(for: workouts[0]) { withDay { label(for: workouts[0]) } }
        } else {
            withDay {
                VStack(spacing: Column.gap) {
                    ForEach(workouts) { workout in
                        if workout.id != workouts[0].id {
                            // As far as the line beside the day.
                            Color.divider.frame(height: 1)
                                .padding(.leading, size.isAccessibilitySize ? 0 : -Column.gap)
                        }
                        row(for: workout) { label(for: workout) }
                    }
                }
            }
        }
    }

    private func withDay(@ViewBuilder content: () -> some View) -> some View {
        // The largest text needs the whole width, so the day goes on top.
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: Column.gap))
        return layout {
            if size.isAccessibilitySize {
                Text(day).font(.subheadline).foregroundStyle(isToday ? Color.accent : Color.muted)
                    .accessibilityHidden(true)
            } else {
                dayColumn.accessibilityHidden(true)
                Rectangle().fill(Color.divider).frame(width: 1)
            }
            content()
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(for workout: Workout, @ViewBuilder label: () -> some View) -> some View {
        HStack(spacing: 4) {
            NavigationLink {
                WorkoutScreen(workout: workout, dated: dated, store: store)
            } label: {
                label().contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(workout.spoken(day: day))
            if let store, store.canTick(workout.id) { Tick(store: store, workout: workout) }
        }
    }

    private var day: String { isToday ? "Today" : Day.label(workouts[0].date, dated: dated) }

    private func label(for workout: Workout) -> some View {
        let isLarge = size.isAccessibilitySize
        let layout = isLarge
            ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: Column.gap))
        return layout {
            VStack(spacing: 2) {
                ForEach(workout.sports, id: \.self) { SportIcon(sport: $0) }
            }
            .font(workout.sports.count > 1 ? .subheadline : .title3)
            .frame(width: isLarge ? nil : sportWidth)
            TitleAndDetail(title: workout.name, detail: workout.keyFact ?? "", isOptional: workout.optional)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    /// The weekday above its number, such as Tue and 3.
    private var dayColumn: some View {
        let parts = Day.label(workouts[0].date, dated: dated).split(separator: " ").map(String.init)
        let isNumbered = dated && workouts[0].date != nil
        return VStack(spacing: 1) {
            Text(isToday ? "Today" : parts[0])
                .font(.footnote)
                .fontWeight(isToday ? .semibold : nil)
                .foregroundStyle(isToday ? Color.accent : Color.muted)
            if parts.count > 1 {
                Text(parts[1])
                    .font(isNumbered ? .headline : .footnote)
                    .foregroundStyle(isNumbered ? Color.ink : Color.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(width: dayWidth)
    }
}

/// A sport as a picture. The row says it aloud.
struct SportIcon: View {
    let sport: String
    @ScaledMetric(relativeTo: .title3) private var lifterHeight = 22.0

    enum Name { case symbol(String), asset(String) }

    /// By the core's word for the sport.
    static func name(_ sport: String) -> Name {
        switch sport {
        case "Bike": .symbol("figure.outdoor.cycle")
        case "Swim": .symbol("figure.pool.swim")
        case "Strength": .asset("Lifter")
        case "Brick": .symbol("figure.mixed.cardio")
        case "Race": .symbol("flag.checkered")
        default: .symbol("figure.run")
        }
    }

    var body: some View {
        Group {
            switch Self.name(sport) {
            case .symbol(let name): Image(systemName: name)
            case .asset(let name): Image(name).resizable().scaledToFit().frame(height: lifterHeight)
            }
        }
        .foregroundStyle(Color.data)
        .accessibilityHidden(true)
    }
}
