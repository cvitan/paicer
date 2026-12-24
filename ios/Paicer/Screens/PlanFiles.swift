import SwiftUI
import UniformTypeIdentifiers

/// What a screen needs to open plan files.
struct PlanFiles {
    let store: PlanStore
    /// Called when there is another current plan.
    let opened: () -> Void
}

extension View {
    /// Lets the athlete pick a plan file, and asks before it replaces their plan.
    func picksPlanFile(_ isPicking: Binding<Bool>, _ files: PlanFiles) -> some View {
        modifier(PlanFilePicker(isPicking: isPicking, files: files))
    }
}

private struct PlanFilePicker: ViewModifier {
    @Binding var isPicking: Bool
    let files: PlanFiles

    @State private var isReading = false
    @State private var waiting: Candidate?
    @State private var problems: [Problem]?
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .disabled(isReading)
            .overlay { if isReading { ProgressView().controlSize(.large) } }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.yaml]) { result in
                switch result {
                case .success(let url): read(url)
                case .failure(let error): message = error.localizedDescription
                }
            }
            .alert("Replace your plan?", isPresented: isSet($waiting), presenting: waiting) { plan in
                Button("Replace") { use(plan) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Your current plan moves to Old plans.")
            }
            .alert("Paicer can't open this", isPresented: isSet($message), presenting: message) { _ in
                Button("OK") {}
            } message: {
                Text($0)
            }
            .sheet(isPresented: isSet($problems)) {
                FileProblemsScreen(problems: problems ?? [])
            }
    }

    private func isSet<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }

    private func read(_ url: URL) {
        isReading = true
        let store = files.store
        Task {
            // Away from the main thread, because a file in iCloud may have to be downloaded.
            let result = await Task.detached { Result { try store.candidate(at: url) } }.value
            isReading = false
            switch result {
            case .success(let candidate):
                if store.state == .none { use(candidate) } else { waiting = candidate }
            case .failure(let error as PlanProblems): problems = error.problems
            case .failure(let error): message = error.localizedDescription
            }
        }
    }

    private func use(_ candidate: Candidate) {
        do {
            try files.store.use(candidate)
            files.opened()
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct FileProblemsScreen: View {
    let problems: [Problem]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page {
                Text("Paicer can't open this file until these are fixed. Nothing was changed.")
                    .padding(.horizontal, 4)
                ProblemCards(problems: problems)
            }
            .navigationTitle("Problems in the file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { CloseButton { dismiss() } }
        }
        .tint(.accent)
    }
}

struct ProblemCards: View {
    let problems: [Problem]

    var body: some View {
        LazyVStack(spacing: 10) {
            ForEach(problems.indices, id: \.self) { index in
                let problem = problems[index]
                // "$" is the whole file, which says nothing.
                TitleAndDetail(
                    title: problem.message, detail: problem.path == "$" ? "" : problem.path
                )
                .card()
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct CloseButton: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: action) { Label("Close", systemImage: "xmark") }
        }
    }
}
