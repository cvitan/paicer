import Foundation

/// What can go wrong with ChatGPT.
enum ChatGPTProblem: Error, Equatable {
    case noInternet
    /// An answer stopped before its end.
    case interrupted
    /// Never connected, or OpenAI no longer accepts the sign-in.
    case notConnected
    /// Signed in, but without permission to use the ChatGPT plan.
    case planNotAllowed
    case otherAccount
    /// OpenAI does not let this account use its plan in other apps.
    case notEligible
    case usageLimit
    case busy
    /// Holds a short code, never anything OpenAI or the athlete wrote.
    case other(String)

    /// A code from OpenAI, or from what looks like one.
    init(code: String) {
        switch code {
        case "subscription_sharing_usage_limit_exceeded": self = .usageLimit
        case "subscription_sharing_user_not_eligible": self = .notEligible
        case "chatpass_v2_scope_not_authorized", "access_denied": self = .planNotAllowed
        case _ where code.hasSuffix("_unavailable"): self = .busy
        // Only what looks like a code is ever shown.
        default: self = .other(code.wholeMatch(of: /[a-z0-9_]{1,60}/) == nil ? "unknown" : code)
        }
    }
}
