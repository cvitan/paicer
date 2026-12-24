import SwiftUI

struct ExamplesScreen: View {
    var body: some View {
        Page {
            ForEach(Example.all) { example in
                NavigationLink(value: example) {
                    LinkRow(title: example.title, detail: example.about)
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle("Example plans")
        .navigationDestination(for: Example.self) { ExampleScreen(example: $0) }
    }
}

/// One example. Its dates are long past, so it shows weekdays only.
private struct ExampleScreen: View {
    let example: Example
    @State private var plan: Plan?
    @State private var week = 0

    init(example: Example) {
        self.example = example
        _plan = State(initialValue: try? example.load())
    }

    var body: some View {
        if let plan {
            PlanTabs(plan: plan, dated: false, today: "", week: $week)
                .navigationTitle(example.title)
        } else {
            Page { Text("Paicer can't show this plan.") }
        }
    }
}
