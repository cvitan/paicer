import SwiftUI

/// What Paicer does, and the ways to a plan. The first screen until there is one.
struct WelcomeScreen: View {
    /// Links here carry a value, like the ones in Example plans. See `SettingsScreen`.
    private enum Destination { case examples }

    let files: PlanFiles
    @State private var isPicking = false
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 12) {
                Image("Badge").resizable().frame(width: 60, height: 60)
                    .padding(.bottom, 8)
                    .accessibilityHidden(true)
                Text("A training plan\nthat fits your week")
                    .font(.largeTitle.bold())
                    .tracking(-0.8)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    "Tell Coach your goal and the days you can train. Mix running, cycling, swimming and lifting, and adjust the plan each week."
                )
                .foregroundStyle(Color.muted)
                // Very large text needs the space, and the buttons then scroll with it.
                if size.isAccessibilitySize {
                    buttons.padding(.top, 12)
                } else {
                    SampleWeek().padding(.top, 10)
                }
            }
            .padding(.horizontal, 4)
            .padding(.top, 12)
        }
        .safeAreaInset(edge: .bottom) {
            if !size.isAccessibilitySize { buttons.padding(16).background(Color.page) }
        }
        .picksPlanFile($isPicking, files)
        .navigationDestination(for: Destination.self) { _ in ExamplesScreen() }
        .navigationTitle("Paicer")
        .toolbar(.hidden, for: .navigationBar)
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            CreateButton()
            NavigationLink("See example plans", value: Destination.examples)
                .buttonStyle(OutlinedButton())
            Button("Open a plan file") { isPicking = true }
                .fontWeight(.semibold)
                .foregroundStyle(Color.accent)
                .frame(minHeight: 44)
        }
    }
}

/// A picture of a week, not a real plan. It is the one on the website.
private struct SampleWeek: View {
    private struct Bar {
        let width, height: Double
        var isHard = false
    }

    private struct Day {
        let name, workout: String
        /// Lifting has no effort over time, so it says how much there is instead.
        var bars: [Bar] = []
        var amount = ""
        var isChosen = false
    }

    /// The same for every day.
    private static let pictureWidth = 96.0
    @ScaledMetric(relativeTo: .subheadline) private var dayWidth = 34.0

    private static let days = [
        Day(name: "Mon", workout: "Easy run 8 km", bars: [Bar(width: 1, height: 0.45)]),
        Day(
            name: "Wed", workout: "Tempo run 4 × 1 km",
            bars: [Bar(width: 2, height: 0.45)]
                + (1...4).flatMap {
                    [Bar(width: 1, height: 0.9, isHard: true)]
                        + ($0 < 4 ? [Bar(width: 0.4, height: 0.3)] : [])
                } + [Bar(width: 1.5, height: 0.45)],
            isChosen: true),
        Day(name: "Fri", workout: "Full body strength", amount: "4 exercises"),
        Day(
            name: "Sun", workout: "Long ride 40 km",
            bars: [Bar(width: 6, height: 0.45), Bar(width: 2, height: 0.65)]),
    ]

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        VStack(spacing: 0) {
            ForEach(Self.days, id: \.name) { day in
                if day.name != Self.days[0].name { Color.divider.frame(height: 1) }
                HStack(spacing: 10) {
                    Text(day.name).foregroundStyle(Color.muted)
                        .frame(width: dayWidth, alignment: .leading)
                    Text(day.workout).fontWeight(.semibold)
                        .foregroundStyle(day.isChosen ? Color.data : Color.ink)
                    Spacer(minLength: 0)
                    if day.bars.isEmpty {
                        HStack(spacing: 0) {
                            Image("Lifter").resizable().scaledToFit().frame(height: 23)
                            Spacer(minLength: 2)
                            Text(day.amount).fontWeight(.bold)
                        }
                        .font(.caption)
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(Color.data)
                        .frame(width: Self.pictureWidth, height: 24)
                    } else {
                        picture(of: day.bars)
                    }
                }
                .font(.subheadline)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(day.isChosen ? Color.data.opacity(0.14) : .clear)
            }
        }
        .background(Color.card)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.divider) }
        .accessibilityElement()
        .accessibilityLabel(
            "A sample week: " + Self.days.map { "\($0.name), \($0.workout)" }.joined(separator: ". "))
    }

    private func picture(of bars: [Bar]) -> some View {
        let gap = 2.0
        let unit = (Self.pictureWidth - gap * Double(bars.count - 1)) / bars.reduce(0) { $0 + $1.width }
        return HStack(alignment: .bottom, spacing: gap) {
            ForEach(bars.indices, id: \.self) { index in
                UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2)
                    .fill(Color.data.opacity(bars[index].isHard ? 1 : 0.55))
                    .frame(width: bars[index].width * unit, height: bars[index].height * 24)
            }
        }
        .frame(height: 24, alignment: .bottom)
    }
}
