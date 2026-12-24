import XCTest

@testable import Paicer

final class MarkdownTests: XCTestCase {
    func testHeadingsAndParagraphs() {
        XCTAssertEqual(
            blocks("# Goal\n\nRun **far**,\nslowly.\n\n### Notes\nRest."),
            [.heading("Goal"), .paragraph("Run **far**, slowly."), .heading("Notes"), .paragraph("Rest.")])
    }

    func testAListRightAfterAParagraph() {
        XCTAssertEqual(
            blocks("Bring:\n- water\n* a gel\n  or two\n\nThen run."),
            [
                .paragraph("Bring:"), .item(marker: "•", text: "water"),
                .item(marker: "•", text: "a gel or two"), .paragraph("Then run."),
            ])
    }

    func testNumberedItems() {
        XCTAssertEqual(
            blocks("1. Swim\n2. Bike\n10. Run"),
            [
                .item(marker: "1.", text: "Swim"), .item(marker: "2.", text: "Bike"),
                .item(marker: "10.", text: "Run"),
            ])
    }

    func testBoldTextIsNoList() {
        XCTAssertEqual(blocks("**Volume:** 40 km\n5.5 km on Monday"), [.paragraph("**Volume:** 40 km 5.5 km on Monday")])
    }

    func testTables() {
        XCTAssertEqual(
            blocks("Zones:\n| Zone | HR |\n|---|:--:|\n| 1 | < 140 |\n| 2 | a \\| b |\nEnd"),
            [
                .paragraph("Zones:"),
                .table([["Zone", "HR"], ["1", "< 140"], ["2", "a | b"]]),
                .paragraph("End"),
            ])
    }

    /// Race notes, which Paicer's documents also show line by line.
    func testLineBreaksCanBeKept() {
        XCTAssertEqual(
            blocks("Swim easy.\nBike:\n- drink\nRun last.", keepsLineBreaks: true),
            [
                .paragraph("Swim easy."), .paragraph("Bike:"), .item(marker: "•", text: "drink"),
                .paragraph("Run last."),
            ])
    }

    func testNumbersKeepTheirSigns() {
        for text in ["3*8 squats, 3*10 rows", "5*400 m, 3*200 m", "Rest 1~2 min, then 3~4 more", "~44 km, ~50 km"] {
            XCTAssertEqual(String(inline(text).characters), text)
        }
        XCTAssertEqual(String(inline("**5 km** easy, *3 km* hard").characters), "5 km easy, 3 km hard")
    }

    func testUnknownThingsStayReadable() {
        XCTAssertEqual(blocks("> Quote\n\n```\ncode\n```"), [.paragraph("> Quote"), .paragraph("``` code ```")])
        XCTAssertEqual(blocks(""), [])
        XCTAssertEqual(blocks("#hashtag"), [.paragraph("#hashtag")])
    }

    func testNoWordOfAnExampleGetsLost() throws {
        for example in Example.all {
            let plan = try example.load()
            let texts = [plan.overview] + plan.phases.map(\.description)
                + plan.weeks.map(\.description) + plan.weeks.flatMap(\.workouts).map(\.description)
            for text in texts {
                let shown = blocks(text).map { block in
                    switch block {
                    case .heading(let text), .paragraph(let text): text
                    case .item(let marker, let text): marker + " " + text
                    case .table(let rows): rows.flatMap { $0 }.joined(separator: " ")
                    }
                }.joined(separator: " ")
                let words = { (text: String) in
                    text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
                }
                XCTAssertEqual(words(shown), words(text), example.id)
                XCTAssertEqual(words(String(inline(shown).characters)), words(text), example.id)
            }
        }
    }
}
