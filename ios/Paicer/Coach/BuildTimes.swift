import Foundation
import os

/// How long building a plan takes and how often it asks ChatGPT. It holds only
/// numbers and the names of the app's own tools, never what anyone wrote.
/// Release builds count nothing.
@MainActor
final class BuildTimes {
    struct Request: Equatable {
        /// The first tool the answer used.
        var tool = "none"
        /// Since the request started. Missing if nothing came.
        var firstAnswer: Duration?
        var end: Duration?
        var outputTokens: Int?
        var retries = 0
    }

    // Since the tap.
    private(set) var firstDraft: Duration?
    private(set) var firstWeek: Duration?
    private(set) var valid: Duration?
    private(set) var opened: Duration?

    private(set) var requests: [Request] = []
    /// Reading and checking on the phone. Some of it runs while an answer arrives.
    private(set) var onPhone = Duration.zero
    private(set) var failedChecks = 0
    private(set) var corrections = 0
    /// How often building stopped and went on. The time between counts too.
    private(set) var continued = 0

    private let now: () -> Duration
    private var tap: Duration?
    private var asked = Duration.zero

    private let log: (String) -> Void

    init(
        now: @escaping () -> Duration = BuildTimes.clock(),
        log: @escaping (String) -> Void = BuildTimes.write
    ) {
        self.now = now
        self.log = log
    }

    /// Console or `simctl` can read it.
    nonisolated static func write(_ report: String) {
        Logger(subsystem: "fit.paicer", category: "build").notice("\(report, privacy: .public)")
    }

    /// Goes on while the phone sleeps, and never jumps.
    nonisolated static func clock() -> () -> Duration {
        let start = ContinuousClock.now
        return { ContinuousClock.now - start }
    }

    // MARK: - What happens

    func tapped() {
        forget()
        #if DEBUG
            tap = now()
        #endif
    }

    /// The build was given up, so what follows is not part of it.
    func forget() {
        (firstDraft, firstWeek, valid, opened, tap) = (nil, nil, nil, nil, nil)
        (requests, onPhone, failedChecks, corrections, continued) = ([], .zero, 0, 0, 0)
    }

    func goesOn() { if tap != nil { continued += 1 } }

    func asks() {
        guard tap != nil else { return }
        asked = now()
        requests.append(Request())
    }

    func retries() { change { $0.retries += 1 } }

    func receives(draft: Bool) {
        change { if $0.firstAnswer == nil { $0.firstAnswer = now() - asked } }
        if draft { mark(\.firstDraft) }
    }

    func answered(_ tool: Tool?, tokens: Int?) {
        receives(draft: false)
        change {
            $0.tool = tool?.rawValue ?? "none"
            $0.end = now() - asked
            $0.outputTokens = tokens
        }
        if tool == .editDraft, tap != nil { corrections += 1 }
    }

    func checked(failed: Bool) { if tap != nil, failed { failedChecks += 1 } }
    func showsWeek() { mark(\.firstWeek) }
    func isValid() { mark(\.valid) }

    func phone<T>(_ work: () async -> T) async -> T {
        let start = now()
        let result = await work()
        if tap != nil { onPhone += now() - start }
        return result
    }

    func ended() {
        // A finished build is logged once its plan is on the screen.
        guard tap != nil, valid == nil || opened != nil else { return }
        log(report)
    }

    /// The plan is on the screen.
    func opens() {
        guard valid != nil, opened == nil else { return }
        mark(\.opened)
        ended()
    }

    private func mark(_ moment: ReferenceWritableKeyPath<BuildTimes, Duration?>) {
        guard let tap, self[keyPath: moment] == nil else { return }
        self[keyPath: moment] = now() - tap
    }

    private func change(_ edit: (inout Request) -> Void) {
        guard tap != nil, !requests.isEmpty else { return }
        edit(&requests[requests.count - 1])
    }

    // MARK: - The report

    var report: String {
        let tokens = requests.compactMap(\.outputTokens).reduce(0, +)
        let network = requests.compactMap(\.end).reduce(.zero, +)
        let lines = requests.enumerated().map { index, request in
            "  \(index + 1). \(request.tool): first answer \(Self.text(request.firstAnswer)), "
                + "end \(Self.text(request.end)), tokens \(request.outputTokens.map(String.init) ?? "-"), "
                + "retries \(request.retries)"
        }
        return ([
            "Build: first draft \(Self.text(firstDraft)), first week \(Self.text(firstWeek)), "
                + "valid \(Self.text(valid)), opened \(Self.text(opened))",
            "  requests \(requests.count), retries \(requests.map(\.retries).reduce(0, +)), "
                + "failed checks \(failedChecks), corrections \(corrections), continued \(continued), "
                + "output tokens \(tokens), ChatGPT \(Self.text(network)), phone \(Self.text(onPhone))",
        ] + lines).joined(separator: "\n")
    }

    private static func text(_ time: Duration?) -> String {
        guard let time else { return "-" }
        return time.formatted(
            .units(allowed: [.seconds], fractionalPart: .show(length: 2)).locale(Locale(identifier: "en_US_POSIX")))
    }
}
