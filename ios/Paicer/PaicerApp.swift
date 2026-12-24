import SwiftUI

@main
struct PaicerApp: App {
    @State private var start = Start()

    init() {
        let bar = UINavigationBar.appearance(), ink = UIColor(Color.ink)
        bar.titleTextAttributes = [.foregroundColor: ink]
        bar.largeTitleTextAttributes = [.foregroundColor: ink]
    }

    var body: some Scene {
        WindowGroup {
            RootScreen(store: start.store, now: start.now).tint(.accent)
        }
    }
}

/// Where the plan is kept, and what day it is.
@MainActor
private struct Start {
    let store: PlanStore
    let now: () -> String

    init() {
        #if DEBUG
            // `-plan <example id>` and `-today <date>` start with that plan and day,
            // in temporary folders.
            if let test = Self.test() { (store, now) = test; return }
        #endif
        now = { Day.iso(Date()) }
        store = PlanStore(
            documents: .documentsDirectory, support: .applicationSupportDirectory, today: now)
    }

    #if DEBUG
        private static func test() -> (PlanStore, () -> String)? {
            let arguments = ProcessInfo.processInfo.arguments
            func value(_ name: String) -> String? {
                arguments.firstIndex(of: name).flatMap { arguments.dropFirst($0 + 1).first }
            }
            let example = Example.all.first { $0.id == value("-plan") }
            guard example != nil || value("-today") != nil else { return nil }

            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            let documents = folder.appending(path: "Documents")
            try? FileManager.default.createDirectory(
                at: documents, withIntermediateDirectories: true)
            if let example, let yaml = try? example.yaml() {
                try? Data(yaml.utf8).write(to: documents.appending(path: "Plan.yaml"))
            }
            let today = value("-today") ?? Day.iso(Date())
            let store = PlanStore(
                documents: documents, support: folder.appending(path: "Support"),
                today: { today })
            return (store, { today })
        }
    #endif
}
