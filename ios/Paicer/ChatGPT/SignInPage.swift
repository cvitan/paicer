import AuthenticationServices
import UIKit

/// Shows OpenAI's sign-in page above the app and waits until it returns.
@MainActor
final class SignInPage: NSObject, ASWebAuthenticationPresentationContextProviding {
    func open(
        _ page: @escaping (_ redirect: String) -> URL, state: String
    ) async throws -> (values: [String: String], redirect: String) {
        // The athlete may fetch a code from another app in the meantime.
        let extraTime = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(extraTime) }
        let server = CallbackServer(state: state)
        let port = try await server.start()
        defer { server.stop() }
        let redirect = "http://127.0.0.1:\(port)\(CallbackServer.path)"
        let session = ASWebAuthenticationSession(
            url: page(redirect), callbackURLScheme: CallbackServer.scheme
        ) { _, _ in
            // After a normal return the server already has its result, so this
            // counts only when the athlete closed the page.
            server.finish(.failure(CancellationError()))
        }
        session.presentationContextProvider = self
        guard session.start() else { throw ChatGPTProblem.other("no_sign_in_page") }
        defer { session.cancel() }
        return (try await server.wait(), redirect)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor()
    }
}
