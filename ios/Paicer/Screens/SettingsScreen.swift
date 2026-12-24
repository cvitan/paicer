import SwiftUI

struct SettingsScreen: View {
    /// Links here carry a value, like the ones in Example plans. iOS puts screens
    /// in the wrong order when a link that names its screen comes before those.
    private enum Destination { case examples, chatGPT }

    let files: PlanFiles
    @Environment(Creating.self) private var creating
    @State private var asksToUndo = false
    @State private var undoProblem: String?
    @State private var isPicking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Page {
                Button { creating.open() } label: {
                    LinkRow(title: creating.title("Start a new plan"), detail: "")
                }
                NavigationLink(value: Destination.examples) {
                    LinkRow(title: "Example plans", detail: "")
                }
                Button { isPicking = true } label: {
                    LinkRow(title: "Open a plan file", detail: "")
                }
                ShareLink(item: files.store.shareFile) {
                    LinkRow(title: "Share plan file", detail: "Plan.yaml without your checkmarks or chat")
                }
                if files.store.canUndo {
                    Button { asksToUndo = true } label: {
                        LinkRow(title: "Undo last change", detail: "Restore the previous version")
                    }
                }
                NavigationLink(value: Destination.chatGPT) {
                    let isConnected = creating.connection.state == .connected
                    LinkRow(title: "ChatGPT", detail: isConnected ? "Connected" : "Not connected")
                }
                Button {
                    openURL(Links.garmin)
                } label: {
                    LinkRow(
                        title: "Garmin watch",
                        detail: "Sent from a computer. See how.")
                }
                .accessibilityAddTraits(.isLink)
                Button {
                    openURL(Links.privacy)
                } label: {
                    LinkRow(title: "Privacy", detail: "")
                }
                .accessibilityAddTraits(.isLink)
            }
            .buttonStyle(.plain)
            .navigationDestination(for: Destination.self) { destination in
                switch destination {
                case .examples: ExamplesScreen()
                case .chatGPT: ChatGPTScreen()
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
            .alert("Undo last change?", isPresented: $asksToUndo) {
                Button("Undo") {
                    do {
                        try files.store.undo()
                        dismiss()
                    } catch let error as PlanProblems {
                        undoProblem = error.problems.first?.message
                    } catch { undoProblem = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your current version will be kept in Old plans.")
            }
            .alert("Couldn't undo", isPresented: Binding(
                get: { undoProblem != nil }, set: { if !$0 { undoProblem = nil } })
            ) {
                Button("OK") {}
            } message: { Text(undoProblem ?? "") }
            .picksPlanFile($isPicking, files)
        }
        .tint(.accent)
        .showsCreating()
    }
}
