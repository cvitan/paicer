import Foundation

/// The plans anyone can look at. They come from `examples/` in the repository.
struct Example: Identifiable, Hashable {
    let id, title, about: String

    static let all = [
        Example(id: "first-5k", title: "First 5K", about: "8 weeks · running"),
        Example(
            id: "hm-tri-combo", title: "Half marathon + triathlon", about: "21 weeks · three sports"),
        Example(
            id: "strength-8week", title: "Strength block", about: "8 weeks · lifting, easy runs"),
    ]

    func yaml() throws -> String {
        guard let file = Bundle.main.url(forResource: id, withExtension: "yaml") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: file, encoding: .utf8)
    }

    func load() throws -> Plan { try Plan.read(yaml()) }
}
