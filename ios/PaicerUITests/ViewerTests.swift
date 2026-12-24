import XCTest

@MainActor
final class ViewerTests: XCTestCase {
    func testTheAppOpens() {
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["Paicer"].waitForExistence(timeout: 10))
    }
}
