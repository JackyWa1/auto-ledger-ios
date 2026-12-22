import XCTest

final class WarrantyNavigationTests: XCTestCase {
    func testOpenWarrantyAndCancelEmptyDraft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITestSeedData", "-UITestEnglish"]
        app.launch()
        let settings = app.tabBars.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let row = app.buttons["settings.warranties"].firstMatch
        _ = row.waitForExistence(timeout: 2)
        for _ in 0..<5 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.isHittable)
        row.tap()
        let add = app.buttons["warranty.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        add.tap()
        let save = app.buttons["warranty.save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 4))
        XCTAssertFalse(save.isEnabled)
        let title = app.textFields["warranty.title"].firstMatch
        title.tap()
        title.typeText("Demo headphones")
        XCTAssertTrue(save.isEnabled)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(add.waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["Demo headphones"].exists)
    }
}
