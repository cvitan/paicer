import SwiftUI
import XCTest

@testable import Paicer

/// The field shows what is in it, also while the keyboard still works on the text.
@MainActor
final class MessageFieldTests: XCTestCase {
    @Observable final class Chat {
        var draft = MessageDraft()
    }

    private struct Harness: View {
        @Bindable var chat: Chat
        @FocusState private var isTyping: Bool
        var body: some View {
            MessageField(draft: $chat.draft, prompt: "Message", isTyping: $isTyping)
        }
    }

    private var window: UIWindow!
    private let chat = Chat()

    override func setUp() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: Harness(chat: chat))
        window.makeKeyAndVisible()
        try await settle()
    }

    override func tearDown() async throws { window.isHidden = true }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(400)) }

    private func field(in view: UIView? = nil) -> UITextView? {
        let view = view ?? window!
        if let found = view as? UITextView { return found }
        return view.subviews.lazy.compactMap { self.field(in: $0) }.first
    }

    func testSendingWhileDictatingEmptiesTheField() async throws {
        let old = try XCTUnwrap(field())
        old.becomeFirstResponder()
        // Dictation keeps its text open like this until the microphone is off.
        old.setMarkedText("I want to run a 10K", selectedRange: NSRange(location: 19, length: 0))
        old.delegate?.textViewDidChange?(old)
        try await settle()
        XCTAssertEqual(chat.draft.text, "I want to run a 10K")

        chat.draft.clear(whileTyping: true)
        try await settle()
        XCTAssertEqual(field()?.text, "")

        // The microphone is still on, so dictation hands in its whole text again.
        old.unmarkText()
        old.text = "I want to run a 10K race"
        old.delegate?.textViewDidChange?(old)
        try await settle()
        XCTAssertEqual(chat.draft.text, "")
        XCTAssertEqual(field()?.text, "")
        XCTAssertEqual(field()?.isFirstResponder, true, "the next message can be typed at once")
    }

    func testSendingLeavesAClosedKeyboardClosed() async throws {
        chat.draft.text = "Hi"
        try await settle()
        chat.draft.clear(whileTyping: false)
        try await settle()
        XCTAssertEqual(field()?.text, "")
        XCTAssertEqual(field()?.isFirstResponder, false)
    }
}
