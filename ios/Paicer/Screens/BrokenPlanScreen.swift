import SwiftUI

/// Shown when the plan file was changed or deleted from outside and no longer works.
struct BrokenPlanScreen: View {
    let problems: [Problem]
    let canRestore: Bool
    let files: PlanFiles
    @State private var isPicking = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Page {
                Text("Paicer can't show your plan. You can fix the file and come back, or:")
                    .padding(.horizontal, 4)
                if canRestore {
                    Button("Use the last good version") { restore() }.buttonStyle(MainButton())
                }
                Button("Open a plan file") { isPicking = true }.buttonStyle(OutlinedButton())
                ProblemCards(problems: problems).padding(.top, 10)
            }
            .navigationTitle("Your plan")
            .picksPlanFile($isPicking, files)
            .alert(
                "Paicer couldn't do that",
                isPresented: Binding { message != nil } set: { if !$0 { message = nil } }
            ) {
                Button("OK") {}
            } message: {
                Text(message ?? "")
            }
        }
    }

    private func restore() {
        do {
            try files.store.restore()
            files.opened()
        } catch {
            message = error.localizedDescription
        }
    }
}
