import SwiftUI

struct SettingsScreen: View {
    /// Links here carry a value, like the ones in Example plans. iOS puts screens
    /// in the wrong order when a link that names its screen comes before those.
    private enum Destination { case examples }

    let files: PlanFiles
    @State private var isPicking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Page {
                NavigationLink(value: Destination.examples) {
                    LinkRow(title: "Example plans", detail: "")
                }
                Button { isPicking = true } label: {
                    LinkRow(title: "Open a plan file", detail: "")
                }
                Button {
                    openURL(URL(string: "https://paicer.fit/privacy.html")!)
                } label: {
                    LinkRow(title: "Privacy", detail: "")
                }
                .accessibilityAddTraits(.isLink)
            }
            .buttonStyle(.plain)
            .navigationDestination(for: Destination.self) { _ in ExamplesScreen() }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
            .picksPlanFile($isPicking, files)
        }
        .tint(.accent)
    }
}
