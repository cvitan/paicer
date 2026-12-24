import SwiftUI

struct WorkoutScreen: View {
    let workout: Workout
    let dated: Bool

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 3) {
                Text(workout.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(about).font(.subheadline).foregroundStyle(Color.muted)
            }
            .padding([.horizontal, .bottom], 4)

            switch workout.content {
            case .none: EmptyView()
            case .steps(let steps): StepCards(steps: steps)
            case .legs(let legs):
                ForEach(legs.indices, id: \.self) { index in
                    Heading(legs[index].sport)
                    StepCards(steps: legs[index].steps)
                }
            case .exercises(let blocks):
                ForEach(blocks.indices, id: \.self) { ExerciseCard(block: blocks[$0]) }
            }

            if let strategy = workout.strategy { StrategyCard(strategy: strategy) }

            MarkdownView(workout.description).foregroundStyle(Color.muted).padding(4)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var about: String {
        let parts = [
            Day.label(workout.date, dated: dated), workout.sport,
            workout.optional ? "Optional" : "",
        ]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

private struct Heading: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.headline).padding([.top, .horizontal], 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// One card for each step, and one outlined card for each repeat.
private struct StepCards: View {
    let steps: [Step]

    var body: some View {
        ForEach(steps.indices, id: \.self) { index in
            if case .repeats = steps[index] {
                StepView(step: steps[index]).card(outlined: true)
            } else {
                StepView(step: steps[index]).card()
            }
        }
    }
}

private struct StepView: View {
    let step: Step

    var body: some View {
        switch step {
        case .one(let label, let text):
            TitleAndDetail(title: label, detail: text).accessibilityElement(children: .combine)
        case .repeats(let count, let steps):
            VStack(alignment: .leading, spacing: 10) {
                Text(count == 1 ? "1 time" : "\(count) times").font(.headline)
                // Repeats can hold repeats, so this view holds itself.
                ForEach(steps.indices, id: \.self) { AnyView(StepView(step: steps[$0])) }
            }
        }
    }
}

private struct ExerciseCard: View {
    let block: ExerciseBlock

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let sets = block.sets == 1 ? "1 set" : "\(block.sets) sets"
            Text(block.exercises.count > 1 ? "Superset · \(sets)" : sets).font(.headline)
            ForEach(block.exercises.indices, id: \.self) { index in
                let exercise = block.exercises[index]
                TitleAndDetail(title: exercise.name, detail: exercise.text)
                    .accessibilityElement(children: .combine)
            }
        }
        .card(outlined: block.exercises.count > 1)
    }
}

private struct StrategyCard: View {
    let strategy: RaceStrategy

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Race strategy").font(.subheadline).foregroundStyle(Color.muted)
            Text(strategy.rule).font(.headline)
            Text(strategy.cap)
            if let target = strategy.target { Text(target) }
            if let notes = strategy.notes { MarkdownView(notes, keepsLineBreaks: true).foregroundStyle(Color.muted) }
        }
        .card(.raised)
    }
}
