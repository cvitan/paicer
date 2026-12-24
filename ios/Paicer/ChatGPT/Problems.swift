import Foundation

/// What can go wrong with ChatGPT.
enum ChatGPTProblem: Error, Equatable {
    case noInternet
    /// Never connected, or OpenAI no longer accepts the sign-in.
    case notConnected
    /// Signed in, but without permission to use the ChatGPT plan.
    case planNotAllowed
    case otherAccount
    case busy
    /// Holds a short code, never anything OpenAI or the athlete wrote.
    case other(String)
}
