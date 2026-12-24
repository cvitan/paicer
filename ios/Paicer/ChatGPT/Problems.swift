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

    var text: String {
        switch self {
        case .noInternet: "You're offline."
        case .interrupted: "The connection was interrupted."
        case .notConnected: "Connect ChatGPT again to continue."
        case .planNotAllowed: "Paicer needs your permission to use your ChatGPT plan."
        case .otherAccount: "That's a different ChatGPT account. Disconnect first to switch."
        case .notEligible:
            "This ChatGPT account can't be used in other apps. Examples and plan files still work."
        case .usageLimit: "You've reached your ChatGPT usage limit."
        case .busy: "ChatGPT isn't available right now. Try again in a few minutes."
        case .other(let code): "Something went wrong with ChatGPT (\(code))."
        }
    }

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
