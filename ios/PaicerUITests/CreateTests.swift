import XCTest

/// Creates plans with made-up answers. Nothing here reaches OpenAI.
@MainActor
final class CreateTests: XCTestCase {
    private let app = XCUIApplication()
    private var folder = ""

    override func setUp() async throws {
        continueAfterFailure = false
        folder = UUID().uuidString
    }

    private func start(_ answers: String, today: String = "2027-01-05", _ more: String...) {
        let answers = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Answers/\(answers)").path
        app.launchArguments = ["-today", today, "-answers", answers, "-folder", folder] + more
        app.launch()
    }

    private func see(_ text: String, line: UInt = #line) {
        let found = app.descendants(matching: .any)[containing: text]
        XCTAssertTrue(found.waitForExistence(timeout: 20), "no \(text)", line: line)
    }

    private func tap(_ button: String, line: UInt = #line) {
        let found = app.buttons[button].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 20), "no \(button)", line: line)
        found.tap()
    }

    private func connect() {
        see("Paicer uses your own ChatGPT plan to coach you.")
        tap("Continue with ChatGPT")
        see("You're using your ChatGPT plan")
        tap("Got it")
    }

    private func write(_ text: String, line: UInt = #line) {
        let field = app.textFields["Message"].exists ? app.textFields["Message"] : app.textViews["Message"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no field", line: line)
        field.tap()
        field.typeText(text)
        // The keyboard may hide and come back, which moves the button.
        let send = app.buttons["Send"]
        var last = CGRect.null
        for _ in 1...20 where last != send.frame || !send.isHittable {
            last = send.frame
            Thread.sleep(forTimeInterval: 0.5)
        }
        tap("Send", line: line)
    }

    /// The app closes it to show the outline.
    private func waitUntilTheKeyboardIsGone(line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count == 0"), object: app.keyboards)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, line: line)
    }

    func testFollowingAPlanAndSavingAChange() {
        start("review", today: "2027-01-10", "-plan", "first-5k", "-connected", "yes")
        tap("tick-w1-tue")
        see("1 of 3 workouts complete")
        app.buttons[containing: "Thu 7, 6 x 1 min run again"].tap()
        app.swipeUp()
        tap("tick-w1-thu")
        app.navigationBars.buttons.firstMatch.tap()
        see("2 of 3 workouts complete")
        let week = XCTAttachment(screenshot: app.screenshot())
        week.name = "Week with check-in"
        week.lifetime = .keepAlways
        add(week)
        app.buttons[containing: "How did week 1 go?"].tap()
        see("How hard did week 1 feel overall?")
        write("Easy. Call today’s session Sunday run and walk.")
        see("Review changes")
        waitUntilTheKeyboardIsGone()
        see("Show in plan file")
        let card = XCTAttachment(screenshot: app.screenshot())
        card.name = "Coach preview"
        card.lifetime = .keepAlways
        add(card)
        tap("Save change")
        see("Change saved.")
        app.tabBars.buttons["Week"].tap()
        see("Sunday run and walk")
        see("2 of 3 workouts complete")
        XCTAssertFalse(app.buttons[containing: "How did week 1 go?"].exists)
        tap("Settings")
        app.buttons[containing: "Undo last change"].tap()
        app.alerts.buttons["Undo"].tap()
        see("7 x 1 min run")
    }

    func testCreatingAPlan() {
        start("first-5k")
        tap("Create your plan")
        connect()
        see("What do you want to train for?")
        write("My first 5K")
        see("Great goal! Which days can you train?")
        write("Tuesday, Thursday and Sunday")
        see("8 weeks · Jan 4 – Feb 28")
        see("Sun: One round longer")
        tap("Build this plan")
        see("Week 1 · Jan 4 – 10")
        XCTAssertTrue(app.navigationBars["Your week"].exists)
        XCTAssertTrue(app.buttons[containing: "Today, 6 x 1 min run"].exists)
    }

    func testTheWholeOutlineCanBeSeen() {
        start("first-5k", "-connected", "yes")
        tap("Create your plan")
        write("My first 5K")
        see("Great goal! Which days can you train?")
        write("Tuesday, Thursday and Sunday")
        see("Build this plan")
        waitUntilTheKeyboardIsGone()
        // The chat has to follow when the keyboard makes room.
        let button = app.buttons["Build this plan"], send = app.buttons["Send"]
        let isDown = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in send.frame.minY - button.frame.maxY < 60 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [isDown], timeout: 5), .completed, "there is a gap below it")
    }

    func testATypedYesBuildsNothing() {
        start("typed-yes", "-connected", "yes")
        tap("Create your plan")
        write("My first 5K")
        see("Which days")
        write("Any")
        see("Build this plan")
        waitUntilTheKeyboardIsGone()
        write("yes, build it")
        see("Please tap")
        XCTAssertFalse(app.navigationBars["Building your plan"].exists)
        XCTAssertTrue(app.buttons["Build this plan"].exists)
    }

    func testWhatIsHappeningShowsWhileThePlanIsBuilt() {
        start("first-5k", "-connected", "yes", "-slowly", "yes")
        tap("Create your plan")
        write("My first 5K")
        see("Which days")
        write("Any")
        see("Build this plan")
        XCTAssertFalse(app.navigationBars["Building your plan"].exists)
        XCTAssertFalse(app.staticTexts["Designing your workouts"].exists, "writing ahead is a secret")
        tap("Build this plan")
        see("Designing your workouts")
        see("Keep Paicer open until it's done.")
        tap("Close")
        see("Stop building?")
        app.alerts.buttons["Stop"].tap()
        see("Continue your plan")
    }

    func testAnInterruptedPlanKeepsItsWeeks() {
        start("cut-off", "-connected", "yes")
        tap("Create your plan")
        write("My first 5K")
        tap("Build this plan")
        see("The connection was interrupted. The finished weeks are saved.")
        XCTAssertTrue(app.buttons["Continue building"].exists)
        XCTAssertFalse(app.staticTexts[containing: "Week 1"].exists, "weeks open with the plan")
        tap("Close")
        tap("Continue your plan")
        see("The connection was interrupted. The finished weeks are saved.")
        XCTAssertTrue(app.buttons["Continue building"].exists)

        tap("Change the outline")
        see("Build this plan")
        XCTAssertTrue(app.buttons["Build this plan"].isEnabled)
        XCTAssertFalse(app.buttons["Continue building"].exists)
    }

    func testAnotherAccountCanBeUsedFromTheChat() {
        start("first-5k", "-connected", "yes")
        tap("Create your plan")
        write("My first 5K")
        see("Which days")
        tap("More")
        tap("Use another ChatGPT account")
        see("Paicer uses your own ChatGPT plan to coach you.")
        tap("Continue with ChatGPT")
        see("My first 5K")
    }

    func testAConversationGoesOnLater() {
        start("first-5k", "-connected", "yes")
        tap("See example plans")
        app.buttons[containing: "First 5K"].tap()
        tap("Create your plan")
        write("My first 5K")
        see("Which days")
        tap("Close")
        see("Week 1 of 8")
        app.terminate()

        start("first-5k", "-connected", "yes")
        tap("Continue your plan")
        see("My first 5K")
        see("Which days")

        tap("More")
        tap("Start over")
        see("Your conversation will be deleted.")
        app.alerts.buttons["Start over"].tap()
        see("What do you want to train for?")
        XCTAssertFalse(app.staticTexts["My first 5K"].exists)
        tap("Close")
        XCTAssertTrue(app.buttons["Create your plan"].waitForExistence(timeout: 20))
    }

    func testANewPlanReplacesTheOldOne() {
        start("first-5k", "-connected", "yes", "-plan", "strength-8week")
        see("Your week")
        tap("Settings")
        see("Connected")
        tap("Start a new plan")
        write("My first 5K")
        see("Which days")
        write("Any")
        see("Your current plan moves to Old plans.")
        tap("Build this plan")
        see("Week 1 · Jan 4 – 10")
        XCTAssertTrue(app.buttons[containing: "6 x 1 min run"].exists)
    }

    func testDisconnecting() {
        start("first-5k", "-connected", "yes", "-plan", "strength-8week")
        tap("Settings")
        app.buttons[containing: "ChatGPT"].tap()
        see("Manage usage")
        tap("Disconnect")
        app.alerts.buttons["Disconnect"].tap()
        see("Continue with ChatGPT")
    }

    func testTheLargestTextWithTheKeyboard() {
        start(
            "first-5k", "-connected", "yes", "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL")
        tap("Create your plan")
        write("My first 5K")
        see("Which days")
        write("Any")
        let build = app.buttons["Build this plan"]
        XCTAssertTrue(build.waitForExistence(timeout: 20))
        waitUntilTheKeyboardIsGone()
        let field = app.textFields["Message"].exists ? app.textFields["Message"] : app.textViews["Message"]
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(field.isHittable)
        for _ in 1...20 where !build.isHittable {
            // The keyboard has a scroll view too.
            let page = app.scrollViews.containing(.button, identifier: "Build this plan").firstMatch
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).press(
                forDuration: 0.05,
                thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
        }
        XCTAssertTrue(build.isHittable)
        build.tap()
        see("Week 1 · Jan 4 – 10")
    }
}
