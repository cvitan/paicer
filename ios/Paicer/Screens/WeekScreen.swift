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
                let workouts = plan.weeks[week].workouts
                let done = workouts.filter { store.history.ticks[$0.id] != nil }.count
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(done) of \(workouts.count) workouts complete")
                        .font(.subheadline).foregroundStyle(Color.muted)
                    HStack(spacing: 4) {
                        ForEach(workouts.indices, id: \.self) { index in
                            Capsule().fill(index < done ? Color.brand : Color.divider)
                        }
                    }
                    .frame(height: 5)
                }
                .padding(.horizontal, 16).padding(.top, 6)
            }
            WeekBar(title: weekTitle, week: $week, count: plan.weeks.count)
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
        return dated
            ? "Week \(number) · \(plan.weeks[week].dates)" : "Week \(number) of \(plan.weeks.count)"
    }
}

private struct WeekBar: View {
    let title: String
    @Binding var week: Int
    let count: Int

    var body: some View {
        HStack {
            step("Previous week", "chevron.left", to: week - 1)
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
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
    @State private var failed = false
    /// This was the last week of the plan, and it is over.
    var hasEnded = false

    var body: some View {
        Page {
            if let store, creating.review.canBegin, let number = store.invitation(on: today), current || number == week.number {
                HStack(spacing: 4) {
                    Button { checkIn(number) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "bubble.left").font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("How did week \(number) go?").font(.headline)
                                Text("Check in with Coach").font(.subheadline)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    Button {
                        do { try store.dismiss(number) } catch { failed = true }
                    } label: {
                        Image(systemName: "xmark").font(.title3.weight(.semibold))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Dismiss check-in")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.data)
                .card(Color.data.opacity(0.11))
                .alert("Couldn't dismiss check-in", isPresented: $failed) { Button("OK") {} }
            }
            ForEach(week.inDayOrder) { workout in
                let isToday = dated && workout.date == today
                HStack(spacing: 4) {
                    NavigationLink {
                        WorkoutScreen(workout: workout, dated: dated, store: store)
                    } label: {
                        WorkoutRow(workout: workout, dated: dated, isToday: isToday)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let store { Tick(store: store, workout: workout) }
                }
                .card(outlined: isToday)
            }
            MarkdownView(week.description)
                .font(.subheadline)
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 4)
            if hasEnded { CreateButton(title: "Start a new plan").padding(.top, 10) }
        }
    }
}

private struct WorkoutRow: View {
    let workout: Workout
    let dated, isToday: Bool
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric private var dayWidth = 44.0

    var body: some View {
        // The largest text needs the whole width, so the day goes on top.
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if size.isAccessibilitySize {
                Text(day).font(.subheadline).foregroundStyle(isToday ? Color.accent : Color.muted)
            } else {
                dayColumn
                Rectangle().fill(Color.divider).frame(width: 1)
            }
            TitleAndDetail(title: workout.name, detail: detail, detailLines: 3)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var day: String { isToday ? "Today" : Day.label(workout.date, dated: dated) }

    /// The weekday above its number, such as Tue and 3.
    private var dayColumn: some View {
        let parts = Day.label(workout.date, dated: dated).split(separator: " ").map(String.init)
        let isNumbered = dated && workout.date != nil
        return VStack(alignment: .leading, spacing: 1) {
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
        .frame(width: dayWidth, alignment: .leading)
        .accessibilityElement()
        .accessibilityLabel(day)
    }

    private var detail: String {
        // A summary can be the start of the description, which is Markdown.
        let summary = String(inline(workout.summary).characters)
        let parts = [workout.optional ? "Optional" : "", summary]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
