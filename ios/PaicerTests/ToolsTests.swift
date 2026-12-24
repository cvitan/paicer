import XCTest

@testable import Paicer

final class ToolsTests: XCTestCase {
    /// Every file the skill and its guides link to.
    private func links(_ text: String) -> [String] {
        text.matches(of: /\]\((?:references\/)?([a-z-]+\.(?:md|yaml))\)/).map { String($0.1) }
    }

    func testEveryFileTheSkillLinksToCanBeRead() throws {
        let skill = try XCTUnwrap(Skill.text)
        XCTAssertTrue(skill.hasPrefix("# Create or edit"))
        let named = Set(links(skill))
        XCTAssertGreaterThanOrEqual(named.count, 5)
        for name in named {
            let guide = try XCTUnwrap(Skill.guide(name), name)
            XCTAssertGreaterThan(guide.count, 1000, name)
            for name in links(guide) { XCTAssertNotNil(Skill.guide(name), name) }
            XCTAssertEqual(Skill.guide("references/" + name), guide)
        }
    }

    func testNoOtherFileCanBeRead() {
        for name in ["../SKILL.md", "SKILL.md", "../SKILL", "", "/etc/hosts", "references/", "a/b.md", ".."] {
            XCTAssertNil(Skill.guide(name), name)
        }
    }

    func testToolsAreDescribedAsOpenAIWantsThem() throws {
        for mayBuild in [false, true] {
            let json = Tool.list(mayBuild: mayBuild)
            let list = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]
            let tools = try XCTUnwrap(list?.first?["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.count, mayBuild ? 7 : 3)
            for tool in tools {
                XCTAssertFalse((tool["description"] as? String ?? "").isEmpty)
                guard tool["type"] as? String == "function" else {
                    XCTAssertEqual(tool["type"] as? String, "custom")
                    continue
                }
                XCTAssertEqual(tool["strict"] as? Bool, true)
                let fields = try XCTUnwrap(tool["parameters"] as? [String: Any])
                XCTAssertEqual(fields["additionalProperties"] as? Bool, false)
                let names = try XCTUnwrap(fields["properties"] as? [String: Any]).keys.sorted()
                XCTAssertEqual(fields["required"] as? [String], names)
            }
        }
    }
}
