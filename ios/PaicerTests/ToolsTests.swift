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

    func testSeveralExercisesAreLookedUpAtOnce() {
        let answer = ExerciseSearch.answer(["goblet_squat", "Dumbbell Row", "zzz", " ", "Goblet Squat"])
        let groups = answer.components(separatedBy: "\n\n").map { $0.components(separatedBy: "\n") }
        XCTAssertEqual(groups.map(\.first), ["# goblet_squat", "# Dumbbell Row", "# zzz"])
        XCTAssertEqual(groups[0][1], "goblet_squat")
        XCTAssertEqual(groups[1][1], "dumbbell_row", "the exact one comes first")
        XCTAssertTrue(groups[2][1].hasPrefix("No exercise matches."))
    }

    func testAnUnclearExerciseGivesAFewAndSaysThereAreMore() throws {
        let answer = ExerciseSearch.answer(["squat", "curl"])
        for group in answer.components(separatedBy: "\n\n") {
            let lines = group.components(separatedBy: "\n")
            XCTAssertEqual(lines.count, 32)
            XCTAssertTrue(try XCTUnwrap(lines.last).hasPrefix("And "))
        }
        XCTAssertGreaterThan(ExerciseSearch.answer(["squat"]).components(separatedBy: "\n").count, 32)
        XCTAssertTrue(ExerciseSearch.answer(["", " "]).hasPrefix("Nothing to look up."))
        let many = ExerciseSearch.answer((1...31).map { "zz\($0)" })
        XCTAssertTrue(many.hasSuffix("Not looked up: zz31"))
    }

    func testNoOtherFileCanBeRead() {
        for name in ["../SKILL.md", "SKILL.md", "../SKILL", "", "/etc/hosts", "references/", "a/b.md", ".."] {
            XCTAssertNil(Skill.guide(name), name)
        }
    }

    func testToolsAreDescribedAsOpenAIWantsThem() throws {
        for (mayWrite, mayFinish, count) in [(false, false, 3), (true, false, 6), (true, true, 7)] {
            let json = Tool.list(mayWrite: mayWrite, mayFinish: mayFinish)
            let list = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[String: Any]]
            let tools = try XCTUnwrap(list?.first?["tools"] as? [[String: Any]])
            XCTAssertEqual(tools.count, count)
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
