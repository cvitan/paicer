import SwiftUI

struct SettingsScreen: View {
    let files: PlanFiles
    @State private var isPicking = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Page {
                NavigationLink { ExamplesScreen() } label: {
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
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
            .picksPlanFile($isPicking, files)
        }
        .tint(.accent)
    }
}
