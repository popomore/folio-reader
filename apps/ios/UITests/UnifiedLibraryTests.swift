import XCTest
import UIKit

@MainActor
final class UnifiedLibraryTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["FOLIO_CLOUD_TEST_LIBRARY"] = "1"
    }

    func testSourceAndDownloadFiltersAndSingleRootRecentHistory() {
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertTrue(app.buttons["open-inbox"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Reading Project"].exists)
        XCTAssertFalse(app.buttons["continue-reading"].exists)

        chooseFilter("iCloud Drive")
        XCTAssertFalse(app.staticTexts["Reading Project"].exists)
        XCTAssertTrue(app.staticTexts["No Matching Files"].waitForExistence(timeout: 5))
        app.buttons["Clear Filters"].tap()
        XCTAssertTrue(app.staticTexts["Reading Project"].waitForExistence(timeout: 5))

        app.buttons["folder-Reading Project"].tap()
        let welcome = app.descendants(matching: .any)["file:Welcome.md"].firstMatch
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))
        welcome.tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))

        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Unified 2-space library reader"
        attachment.lifetime = .keepAlways
        add(attachment)

        app.terminate()
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        let resume = app.buttons["continue-reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 15))
        XCTAssertTrue(resume.label.contains("Welcome.md"))
        app.buttons["open-recent"].tap()
        XCTAssertTrue(app.buttons["recent-Welcome.md"].waitForExistence(timeout: 10))
    }

    private func chooseFilter(_ title: String) {
        let menu = app.buttons["filter-files"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        var option = app.buttons[title].firstMatch
        if !option.exists, app.buttons["Source"].exists { app.buttons["Source"].tap(); option = app.buttons[title].firstMatch }
        XCTAssertTrue(option.waitForExistence(timeout: 5))
        option.tap()
        if !menu.waitForExistence(timeout: 5), title != "Downloaded Only",
           option.exists, option.isHittable, !option.isSelected {
            option.press(forDuration: 0.1)
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "The filter menu must close after a choice.")
        if title != "Downloaded Only" {
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", title), object: menu)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed,
                           "The source choice must take effect before the next interaction.")
        }
    }
}
