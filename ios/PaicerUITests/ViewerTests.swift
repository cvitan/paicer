import XCTest

@MainActor
final class ViewerTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
    }

    private func open(_ example: String) {
        app.launchArguments = ["-today", "2026-03-05"]  // without anyone's own plan
        app.launch()
        app.buttons["See example plans"].tap()
        app.buttons[containing: example].tap()
    }

    private func see(_ text: String, line: UInt = #line) {
        let found = app.descendants(matching: .any)[containing: text]
        XCTAssertTrue(found.waitForExistence(timeout: 20), "no \(text)", line: line)
    }

    /// In small steps, so that nothing is scrolled past. Start above any buttons at the bottom.
    private func scroll(to element: XCUIElement, from start: Double = 0.7, line: UInt = #line) {
        for _ in 1...30 where !element.isHittable {
            let page = app.windows.firstMatch
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start)).press(
                forDuration: 0.05,
                thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: start - 0.25)))
        }
        XCTAssertTrue(element.isHittable, "\(element) cannot be reached", line: line)
    }

    private func goBack() {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    func testFromAnExampleToAWorkoutAndBack() {
        open("Half marathon + triathlon")
        app.buttons["Next week"].tap()
        see("Week 2 of 21")
        app.buttons[containing: "Tempo 2x15 min"].tap()
        see("2 times")
        see("15 min")
        see("5:10–5:40 per km")
        goBack()
        see("Week 2 of 21")
        goBack()
        XCTAssertTrue(app.navigationBars["Example plans"].waitForExistence(timeout: 20))
        goBack()
        see("that fits your week")
        XCTAssertTrue(app.buttons["Create your plan"].isHittable)
        XCTAssertTrue(app.buttons["Open a plan file"].isHittable)
    }

    func testCheckInStaysUntilAnsweredAndExamplesHaveNoTicks() {
        open("First 5K")
        see("Week 1 of 8")
        XCTAssertFalse(app.buttons["tick-w1-tue"].exists)
        XCTAssertFalse(app.tabBars.buttons["Coach"].exists)
        app.terminate()
        app.launchArguments = ["-plan", "first-5k", "-today", "2027-01-11", "-connected", "yes"]
        app.launch()
        see("How did week 1 go?")
        app.buttons[containing: "How did week 1 go?"].tap()
        see("How hard did week 1 feel overall?")
        app.tabBars.buttons["Week"].tap()
        see("How did week 1 go?")
        app.tabBars.buttons["Coach"].tap()
        app.buttons[containing: "Weekly check-in"].tap()
        app.buttons[containing: "Week 1 · Jan 4"].tap()
        see("How hard did week 1 feel overall?")
    }

    func testWeeksStopAtBothEnds() {
        open("Half marathon + triathlon")
        see("Week 1 of 21")
        XCTAssertFalse(app.buttons["Previous week"].isEnabled)
        for _ in 1...20 { app.buttons["Next week"].tap() }
        see("Week 21 of 21")
        XCTAssertFalse(app.buttons["Next week"].isEnabled)
        XCTAssertTrue(app.buttons["Previous week"].isEnabled)
    }

    func testAWeekInThePlanOpensIt() {
        open("Half marathon + triathlon")
        app.tabBars.buttons["Plan"].tap()
        see("Weeks 1–5")
        app.buttons[containing: "Week 3"].tap()
        see("Week 3 of 21")
        XCTAssertTrue(app.tabBars.buttons["Week"].isSelected)
    }

    func testTheWholeOverviewCanBeRead() {
        open("First 5K")
        app.tabBars.buttons["Plan"].tap()
        XCTAssertFalse(app.staticTexts[containing: "When something hurts"].exists)
        app.buttons["More"].tap()
        see("When something hurts")
        app.buttons["Less"].tap()
        XCTAssertFalse(app.staticTexts[containing: "When something hurts"].exists)
    }

    func testYourOwnPlanOpensOnToday() {
        app.launchArguments = ["-plan", "hm-tri-combo", "-today", "2026-03-05"]
        app.launch()
        see("Week 2 · Mar 2 – 8")
        XCTAssertTrue(app.navigationBars["Your week"].exists)
        XCTAssertTrue(app.buttons[containing: "Today, Tempo 2x15 min"].exists)
        XCTAssertEqual(app.navigationBars.buttons.count, 1, "only Settings, no way back")

        app.tabBars.buttons["Plan"].tap()
        see("Week 2 · This week")
        app.tabBars.buttons["Week"].tap()

        app.buttons["Settings"].tap()
        app.buttons["Example plans"].tap()
        see("First 5K")
        app.buttons[containing: "Strength block"].tap()
        see("Week 1 of 8")
        app.buttons[containing: "exercises"].tap()
        see("sets")
        app.navigationBars.allElementsBoundByIndex.last?.buttons.element(boundBy: 0).tap()
        app.navigationBars["Strength block"].buttons.element(boundBy: 0).tap()
        app.navigationBars["Example plans"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Open a plan file"].waitForExistence(timeout: 20))
        app.buttons["Close"].tap()
        see("Week 2 · Mar 2 – 8")
    }

    func testEverythingCanBeReachedWithTheLargestText() {
        let largest = [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launchArguments = ["-today", "2026-03-05"] + largest
        app.launch()
        let openFile = app.buttons["Open a plan file"]
        // A slow Mac may still be opening the app.
        XCTAssertTrue(openFile.waitForExistence(timeout: 30), "no button")
        scroll(to: openFile)
        let canBeTapped = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: openFile)
        let result = XCTWaiter().wait(for: [canBeTapped], timeout: 30)
        XCTAssertEqual(
            result, .completed,
            "exists: \(openFile.exists), at: \(openFile.exists ? openFile.frame : .zero), screen: \(app.windows.firstMatch.frame)")
        app.buttons["See example plans"].tap()
        let example = app.buttons[containing: "Half marathon + triathlon"]
        XCTAssertTrue(example.waitForExistence(timeout: 20), "no example")
        scroll(to: example)
        example.tap()
        app.buttons["Next week"].tap()
        see("Week 2 of 21")
        let tempo = app.buttons[containing: "Tempo 2x15 min"]
        scroll(to: tempo)
        tempo.tap()
        see("2 times")
        scroll(to: app.staticTexts[containing: "Flat route."])
    }

    func testTheOtherWaysCanBeReachedWithTheLargestText() {
        app.launchArguments = [
            "-plan", "first-5k", "-today", "2026-03-05",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
        app.buttons["Settings"].tap()
        see("Garmin watch")
        scroll(to: app.descendants(matching: .any)[containing: "Garmin watch"])
        app.buttons["Start a new plan"].tap()
        see("Works with ChatGPT Plus and Pro")
        scroll(to: app.descendants(matching: .any)[containing: "Can't use ChatGPT here?"], from: 0.45)
    }

    func testSwipingChangesTheWeek() {
        open("First 5K")
        see("Week 1 of 8")
        app.swipeLeft()
        see("Week 2 of 8")
        app.swipeRight()
        see("Week 1 of 8")
    }
}

extension XCUIElementQuery {
    /// The first element whose label has this text in it.
    subscript(containing text: String) -> XCUIElement {
        matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }
}
