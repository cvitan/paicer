import SwiftUI

struct WorkoutScreen: View {
    let workout: Workout
    let dated: Bool
    var store: PlanStore?

    var body: some View {
        Page {
            VStack(alignment: .leading, spacing: 3) {
                Text(workout.name).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                HStack(spacing: 8) {
                    Text(about).font(.subheadline).foregroundStyle(Color.muted)
                    if workout.optional { OptionalLabel() }
                }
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
                let cards = exerciseCards(blocks)
                ForEach(cards.indices, id: \.self) { ExerciseCard(blocks: cards[$0]) }
            }

            if let strategy = workout.strategy { StrategyCard(strategy: strategy) }

            MarkdownView(workout.description).foregroundStyle(Color.muted).padding(4)
            if let store, store.canTick(workout.id) { Tick(store: store, workout: workout, showsText: true).card() }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var about: String {
        let parts = [Day.label(workout.date, dated: dated), workout.sport]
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

private struct StepCards: View {
    let steps: [Step]

    var body: some View {
        ForEach(steps.indices, id: \.self) { StepView(step: steps[$0]).card() }
    }
}

private struct StepView: View {
    let step: Step

    var body: some View {
        switch step {
        case .one(let label, let text):
            TitleAndDetail(title: label, detail: text, isData: true)
                .accessibilityElement(children: .combine)
        case .repeats(let count, let steps):
            VStack(alignment: .leading, spacing: 10) {
                Text(count == 1 ? "1 time" : "\(count) times").font(.headline)
                VStack(alignment: .leading, spacing: 10) {
                    // Repeats can hold repeats, so this view holds itself.
                    ForEach(steps.indices, id: \.self) { AnyView(StepView(step: steps[$0])) }
                }
                .indented()
            }
        }
    }
}

/// The blocks that share a card: sets of one exercise in a row, such as three
/// with more weight each time.
func exerciseCards(_ blocks: [ExerciseBlock]) -> [[ExerciseBlock]] {
    var cards: [[ExerciseBlock]] = []
    for block in blocks {
        if let last = cards.last?.last, last.exercises.count == 1, block.exercises.count == 1,
            last.exercises[0].name == block.exercises[0].name
        {
            cards[cards.count - 1].append(block)
        } else {
            cards.append([block])
        }
    }
    return cards
}

private struct ExerciseCard: View {
    let blocks: [ExerciseBlock]

    var body: some View {
        let sets = setCount(blocks.map(\.sets).reduce(0, +))
        VStack(alignment: .leading, spacing: 10) {
            if blocks.count > 1 {
                heading(blocks[0].exercises[0].name, sets)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(blocks.indices, id: \.self) { index in
                        let block = blocks[index], text = block.exercises[0].text
                        Text(block.sets == 1 ? text : "\(setCount(block.sets)) · \(text)")
                            .monospacedDigit()
                            .foregroundStyle(Color.data)
                    }
                }
                .font(.subheadline)
                .indented()
            } else if blocks[0].exercises.count > 1 {
                heading("Superset", sets)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(blocks[0].exercises.indices, id: \.self) { index in
                        let exercise = blocks[0].exercises[index]
                        TitleAndDetail(title: exercise.name, detail: exercise.text, isData: true)
                            .accessibilityElement(children: .combine)
                    }
                }
                .indented()
            } else if let exercise = blocks[0].exercises.first {
                heading(exercise.name, sets)
                Text(exercise.text).font(.subheadline).foregroundStyle(Color.data)
            }
        }
        .card()
    }

    private func setCount(_ count: Int) -> String { count == 1 ? "1 set" : "\(count) sets" }

    private func heading(_ name: String, _ sets: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.headline)
            Text(sets).font(.subheadline).foregroundStyle(Color.muted)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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

struct Tick: View {
    let store: PlanStore
    let workout: Workout
    var showsText = false
    @State private var failed = false

    var body: some View {
        let done = store.history.ticks[workout.id] != nil
        Button {
            do { try store.toggle(workout.id) } catch { failed = true }
        } label: {
            HStack {
                if showsText {
                    Text(done ? "Completed" : "Mark as done").font(.headline)
                    Spacer()
                }
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.title).foregroundStyle(done ? Color.brand : Color.muted)
                    .frame(width: 44, height: 44)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(done ? "Untick" : "Mark as done") · \(workout.name)")
        .accessibilityValue(done ? "Completed" : "Unticked")
        .accessibilityIdentifier("tick-" + workout.id)
        .alert("Couldn't save your checkmark", isPresented: $failed) { Button("OK") {} }
    }
}
