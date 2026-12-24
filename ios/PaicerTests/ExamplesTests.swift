import XCTest

@testable import Paicer

final class ExamplesTests: XCTestCase {
    func testEveryExampleOpensAndIsDescribedCorrectly() throws {
        XCTAssertEqual(Example.all.map(\.id), ["first-5k", "hm-tri-combo", "strength-8week"])
        for example in Example.all {
            let plan = try example.load()
            XCTAssertTrue(example.about.hasPrefix("\(plan.weeks.count) weeks · "), example.id)
        }
    }
}
