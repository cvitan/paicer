import Foundation

struct Message: Codable, Equatable, Identifiable {
    let id: UUID
    let isCoach: Bool
    var text: String
}

/// What Coach proposes to build.
struct Outline: Codable, Equatable {
    let title, when: String
    let days: [String]
    let progression: String
    /// What building needs to know. Missing in older conversations.
    var units: String?
    var hasStrength: Bool?

    struct Schedule: Codable, Equatable {
        let weeks: UInt32
        let start: String
        let weekdays: [UInt32]
        let units: String
    }
    /// Older saved outlines only have display text.
    var schedule: Schedule?

    /// The days with their names apart, such as "Mon: full-body strength".
    var rows: [(day: String?, text: String)] {
        days.map { line in
            let marks = [":", " – ", " — ", " - "].compactMap { line.range(of: $0) }
            guard let mark = marks.min(by: { $0.lowerBound < $1.lowerBound }) else { return (nil, line) }
            let day = line[..<mark.lowerBound].trimmingCharacters(in: .whitespaces)
            let text = line[mark.upperBound...].trimmingCharacters(in: .whitespaces)
            // Anything longer is a sentence, not a day.
            guard !day.isEmpty, day.count <= 12, let first = text.first else { return (nil, line) }
            return (day, first.uppercased() + text.dropFirst())
        }
    }
}

/// Everything needed to go on later, also after the app was closed.
struct Conversation: Codable, Equatable {
    /// What OpenAI gets each time, because it keeps nothing.
    var items: [Item] = []
    var messages: [Message] = []
    var outline: Outline?
    /// Only a tap on Build this plan sets this. Typing takes it back.
    var mayBuild = false
    var draft = ""
    /// The draft ends after its last finished week, and Coach doesn't know that yet.
    var isCutOff = false
    /// The draft was written to its end once. Missing in older conversations.
    var isWhole: Bool?
}

/// Keeps the conversation private: outside the folder the Files app shows, and
/// out of backups.
struct ConversationStore {
    private let folder: URL
    private var creating: URL { folder.appending(path: "Creating.json") }
    /// The one that led to the last plan made here.
    private var last: URL { folder.appending(path: "Conversation.json") }

    init(folder: URL) { self.folder = folder }

    /// There is one, but the phone was not unlocked yet since it started.
    var isLocked: Bool {
        FileManager.default.fileExists(atPath: creating.path) && (try? Data(contentsOf: creating)) == nil
    }

    func unfinished() -> Conversation? {
        guard let data = try? Data(contentsOf: creating) else { return nil }
        return try? JSONDecoder().decode(Conversation.self, from: data)
    }

    func save(_ conversation: Conversation) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The folder, because every save makes a new file.
        var folder = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try JSONEncoder().encode(conversation).write(to: creating, options: .atomic)
    }

    func finish() throws {
        try Data(contentsOf: creating).write(to: last, options: .atomic)
        discard()
    }

    func discard() { try? FileManager.default.removeItem(at: creating) }
}
