import SwiftUI

@main
struct PaicerApp: App {
    var body: some Scene {
        WindowGroup {
            NavigationStack { ExamplesScreen() }
                .tint(.accent)
        }
    }
}
