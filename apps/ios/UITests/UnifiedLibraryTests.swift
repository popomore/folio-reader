import XCTest
import UIKit

@MainActor
final class UnifiedLibraryTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["FOLIO_CLOUD_TEST_LIBRARY"] = "1"
    }
    func testSourceAndDownloadFiltersAndLocalCloudVisitHistory() {
        app.launch()
        XCTAssertFalse(app.buttons["recent-Field Notes.md"].exists)
        select("Files")
        let cloud = app.buttons["icloud-Field Notes.md"]
        XCTAssertTrue(cloud.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Reading Project"].exists)
        XCTAssertFalse(app.buttons["Explore Sample Folder"].exists)
        chooseFilter("Reading Copies")
        XCTAssertFalse(app.staticTexts["Reading Project"].exists)
        XCTAssertTrue(cloud.exists)
        chooseFilter("Downloaded Only")
        XCTAssertTrue(app.staticTexts["No Matching Files"].waitForExistence(timeout: 5))
        app.buttons["Clear Filters"].tap()
        XCTAssertTrue(cloud.waitForExistence(timeout: 5))
        cloud.tap()
        XCTAssertTrue(app.webViews.staticTexts["Section 12"].waitForExistence(timeout: documentTimeout))
        XCTAssertFalse(app.buttons["Edit Document"].exists)
        select("Recent")
        XCTAssertTrue(app.buttons["recent-Field Notes.md"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["recent-Reading Plan.md"].exists)
        select("Files")
        if UIDevice.current.userInterfaceIdiom == .phone {
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
        } else {
            // Selecting Files restores its folder browser; return to the library list.
            if app.navigationBars.buttons["BackButton"].firstMatch.exists { app.navigationBars.buttons["BackButton"].firstMatch.tap() }
        }
        chooseFilter("Reading Copies")
        chooseFilter("Downloaded Only")
        XCTAssertTrue(cloud.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["icloud-Reading Plan.md"].exists)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "Unified Files with source and download filters"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["recent-Field Notes.md"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["recent-Reading Plan.md"].exists)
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
            // A source choice is idempotent; never retry a download toggle.
            option.press(forDuration: 0.1)
        }
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "The filter menu must close after a choice.")
        if title != "Downloaded Only" {
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", title), object: menu)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed,
                           "The source choice must take effect before the next interaction.")
        }
    }
    private func select(_ title: String) {
        if app.tabBars.buttons[title].exists { app.tabBars.buttons[title].tap() }
        else {
            if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
            let item = app.staticTexts[title].firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 5))
            item.tap()
        }
    }
}
