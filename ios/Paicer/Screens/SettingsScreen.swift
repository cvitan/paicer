import SwiftUI

struct SettingsScreen: View {
    /// Links here carry a value, like the ones in Example plans. iOS puts screens
    /// in the wrong order when a link that names its screen comes before those.
    private enum Destination { case examples, chatGPT }

    let files: PlanFiles
    @Environment(Creating.self) private var creating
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
            .picksPlanFile($isPicking, files)
        }
        .tint(.accent)
        .showsCreating()
    }
}
