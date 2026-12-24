import XCTest

@testable import Paicer

@MainActor
final class ConversationTests: XCTestCase {
    private var folder: URL!
    private var store: ConversationStore { ConversationStore(folder: folder) }

    override func setUp() async throws {
        folder = URL.temporaryDirectory.appending(path: UUID().uuidString).appending(path: "Coach")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    private func conversation(_ text: String) -> Conversation {
        var new = Conversation()
        new.messages = [Message(id: UUID(), isCoach: false, text: text)]
        new.items = [Item(json: "{}")]
        new.draft = "plan: 🏃"
        return new
    }

    func testAConversationIsKept() throws {
        XCTAssertNil(store.unfinished())
        let one = conversation("one")
        try store.save(one)
        XCTAssertEqual(store.unfinished(), one)
        store.discard()
        XCTAssertNil(store.unfinished())
        store.discard()
    }

    func testAFinishedConversationReplacesTheLast() throws {
        let kept = folder.appending(path: "Conversation.json")
        for text in ["one", "two"] {
            let new = conversation(text)
            try store.save(new)
            try store.finish()
            XCTAssertNil(store.unfinished())
            let saved = try JSONDecoder().decode(Conversation.self, from: Data(contentsOf: kept))
            XCTAssertEqual(saved, new)
        }
    }

    func testConversationsStayOutOfBackups() throws {
        try store.save(conversation("one"))
        try store.finish()
        try store.save(conversation("two"))
        let values = try folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testADamagedFileIsNoConversation() throws {
        try store.save(conversation("one"))
        try Data("{".utf8).write(to: folder.appending(path: "Creating.json"))
        XCTAssertNil(store.unfinished())
        try store.save(conversation("two"))
        XCTAssertEqual(store.unfinished()?.messages.first?.text, "two")
    }

    func testAnOutlineSplitsItsDays() {
        let outline = Outline(
            title: "10K", when: "9 weeks",
            days: ["Mon: strength: light legs", "Tue – Easy run", "Wednesday — intervals", "Rest on Friday"],
            progression: "")
        XCTAssertEqual(outline.rows.map(\.day), ["Mon", "Tue", "Wednesday", nil])
        XCTAssertEqual(
            outline.rows.map(\.text), ["Strength: light legs", "Easy run", "Intervals", "Rest on Friday"])
    }
}
