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
            RootScreen(store: start.store, creating: start.creating, now: start.now)
                .environment(start.creating)
                .tint(.accent)
        }
    }
}

/// Where everything is kept, what day it is, and how to reach ChatGPT.
@MainActor
private struct Start {
    let store: PlanStore
    let creating: Creating
    let now: () -> String

    init() {
        #if DEBUG
            // `-plan <example id>` and `-today <date>` start with that plan and day,
            // in temporary folders. `-answers <folder>` plays recorded
            // answers, and `-slowly yes` lets you watch.
            if let test = Self.test() { (store, creating, now) = test; return }
        #endif
        let today = { Day.iso(Date()) }
        now = today
        let support = URL.applicationSupportDirectory
        let store = PlanStore(documents: .documentsDirectory, support: support, today: today)
        self.store = store
        let network = Web.session(), page = SignInPage()
        let signIn = SignIn(store: Keychain(), network: network, now: { Date() }) {
            try await page.open($0, state: $1)
        }
        creating = Creating(
            connection: signIn, answers: OpenAI(connection: signIn, network: network), plans: store,
            conversations: ConversationStore(folder: support.appending(path: "Coach")),
            settings: .standard, today: today)
    }

    #if DEBUG
        private static func test() -> (PlanStore, Creating, () -> String)? {
            let arguments = ProcessInfo.processInfo.arguments
            func value(_ name: String) -> String? {
                arguments.firstIndex(of: name).flatMap { arguments.dropFirst($0 + 1).first }
            }
            let example = Example.all.first { $0.id == value("-plan") }
            guard example != nil || value("-today") != nil else { return nil }

            // With `-folder <name>`, the next start finds what this one left.
            let name = value("-folder") ?? UUID().uuidString
            let folder = URL.temporaryDirectory.appending(path: name)
            let documents = folder.appending(path: "Documents")
            try? FileManager.default.createDirectory(
                at: documents, withIntermediateDirectories: true)
            if let example, let yaml = try? example.yaml() {
                try? Data(yaml.utf8).write(to: documents.appending(path: "Plan.yaml"))
            }
            let today = value("-today") ?? Day.iso(Date())
            let support = folder.appending(path: "Support")
            let settings = UserDefaults(suiteName: name) ?? .standard
            let store = PlanStore(documents: documents, support: support, settings: settings, today: { today })
            let answers = URL(fileURLWithPath: value("-answers") ?? "")
            let creating = Creating(
                connection: PretendedConnection(isConnected: value("-connected") != nil),
                answers: RecordedAnswers(folder: answers, isSlow: value("-slowly") != nil),
                plans: store,
                conversations: ConversationStore(folder: support.appending(path: "Coach")),
                settings: settings, today: { today })
            if value("-connected") != nil { creating.sawPlanUse() }
            return (store, creating, { today })
        }
    #endif
}
