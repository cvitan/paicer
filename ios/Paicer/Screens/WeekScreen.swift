import SwiftUI

struct WeekScreen: View {
    let plan: Plan
    let dated: Bool
    let today: String
    @Binding var week: Int

    var body: some View {
        VStack(spacing: 0) {
            WeekBar(title: title, week: $week, count: plan.weeks.count)
                .padding([.horizontal, .top], 16)
            // Pages, so that swiping sideways changes the week.
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(plan.weeks.indices, id: \.self) { index in
                        WeekPage(week: plan.weeks[index], dated: dated, today: today)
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

    private var title: String {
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

private struct WeekPage: View {
    let week: Week
    let dated: Bool
    let today: String

    var body: some View {
        Page {
            ForEach(week.inDayOrder) { workout in
                NavigationLink {
                    WorkoutScreen(workout: workout, dated: dated)
                } label: {
                    WorkoutRow(
                        workout: workout, dated: dated, isToday: dated && workout.date == today)
                }
                .buttonStyle(.plain)
            }
            MarkdownView(week.description)
                .font(.subheadline)
                .foregroundStyle(Color.muted)
                .padding(.horizontal, 4)
        }
    }
}

private struct WorkoutRow: View {
    let workout: Workout
    let dated, isToday: Bool
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric private var dayWidth = 54.0

    var body: some View {
        // The largest text needs the whole width, so the day goes on top.
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(isToday ? "Today" : Day.label(workout.date, dated: dated))
                .font(.subheadline)
                .foregroundStyle(isToday ? Color.accent : Color.muted)
                .frame(width: size.isAccessibilitySize ? nil : dayWidth, alignment: .leading)
            TitleAndDetail(title: workout.name, detail: detail, detailLines: 3)
        }
        .card(outlined: isToday)
    }

    private var detail: String {
        // A summary can be the start of the description, which is Markdown.
        let summary = String(inline(workout.summary).characters)
        let parts = [workout.optional ? "Optional" : "", summary]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
