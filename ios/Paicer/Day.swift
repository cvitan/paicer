import Foundation

/// Days as text like 2026-03-05, the way the core writes them. As text they
/// already sort by date. Whatever calendar the phone shows, plans use this one.
enum Day {
    static func iso(_ date: Date, in zone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        // Without a locale, this writes plain digits on every phone.
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// `Thu 5`, or `Thu` when the plan's dates do not matter.
    static func label(_ iso: String?, dated: Bool) -> String {
        guard let iso else { return "Any day" }
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard parts.count == 3,
            let date = calendar.date(
                from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        else { return iso }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let name = names[calendar.component(.weekday, from: date) - 1]
        return dated ? "\(name) \(parts[2])" : name
    }
}

extension Plan {
    /// The place in `weeks` of the week a day falls in. Before the plan that is
    /// the first week, and after it the last.
    func currentWeek(on day: String) -> Int {
        weeks.lastIndex { $0.start <= day } ?? 0
    }
}

extension Week {
    /// By day, in plan order within one day. Workouts for any day come last.
    var inDayOrder: [Workout] {
        workouts.enumerated().sorted { one, other in
            // "~" sorts after every digit.
            (one.element.date ?? "~", one.offset) < (other.element.date ?? "~", other.offset)
        }.map(\.element)
    }

    /// The workouts of one day together. Each one for any day stays alone.
    var days: [[Workout]] {
        inDayOrder.reduce(into: []) { days, workout in
            if workout.date != nil, days.last?.first?.date == workout.date {
                days[days.count - 1].append(workout)
            } else {
                days.append([workout])
            }
        }
    }
}

/// Which week to show when the athlete comes back. A new day starts at the
/// current week, and so does a plan that was not there before, such as a broken
/// file that was fixed. Otherwise the week they chose stays. `lastPlan` is an id.
func weekAfterReturning(
    selected: Int, lastDay: String, today: String, lastPlan: String?, plan: Plan
) -> Int {
    lastDay == today && lastPlan == plan.id
        ? min(selected, plan.weeks.count - 1) : plan.currentWeek(on: today)
}
