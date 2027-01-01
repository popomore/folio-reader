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

    func testReaderControlsStayOutsideThePreview() {
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        let project = app.buttons["folder-Reading Project"]
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.tap()
        for path in ["3D Models", "3D Models/cube-ascii.stl"] {
            let row = app.descendants(matching: .any).matching(identifier: "file:\(path)").firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.tap()
        }

        let footer = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "triangle")).firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: documentTimeout))
        let share = app.buttons["Share File"]
        XCTAssertTrue(share.isHittable)
        let dock = app.buttons["dock-share"]
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertTrue(dock.exists)
            XCTAssertLessThanOrEqual(app.webViews.firstMatch.frame.maxY, dock.frame.minY)
            XCTAssertLessThanOrEqual(footer.frame.maxY, dock.frame.minY)
        } else {
            XCTAssertFalse(footer.frame.intersects(share.frame))
        }
        let wireframe = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Wireframe")).firstMatch
        XCTAssertTrue(wireframe.isHittable)
        wireframe.tap()
        attach("Reader controls and 3D footer")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(dock.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.webViews.buttons["Reset view"].isHittable)
        XCTAssertTrue(share.isHittable)
        XCTAssertFalse(footer.frame.intersects(share.frame))
        app.webViews.buttons["Model details"].tap()
        let help = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Pinch to zoom")).firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 5))
        attach("Landscape model controls")
    }

    func testDesignPolishFlowsAcrossInboxReaderAppearanceAndEditor() {
        app.launchEnvironment["FOLIO_UI_TEST_MIXED_INBOX"] = "1"
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        XCTAssertTrue(app.buttons["open-inbox"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["chip-filter-all"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chip-filter-icloud"].exists)

        // Open Welcome.md first so Home will show Continue Reading on return
        app.buttons["folder-Reading Project"].tap()
        let welcome = app.descendants(matching: .any)["file:Welcome.md"].firstMatch
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))
        welcome.tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))

        // Capture Reader (with Floating Thumb Dock on iPhone / Full Toolbar on iPad)
        attach("01-reader-vellum")

        // Open compact Reading Appearance sheet/popover via Aa
        let aa = app.buttons["reading-appearance-button"]
        XCTAssertTrue(aa.waitForExistence(timeout: 5))
        aa.tap()
        XCTAssertTrue(app.buttons["increase-text-size"].waitForExistence(timeout: 5))
        attach("02-reading-appearance-vellum")

        // Switch to Espresso dark palette
        app.buttons["Espresso"].tap()
        Thread.sleep(forTimeInterval: 0.4)
        attach("03-reading-appearance-espresso")

        // Switch to Slate cool palette
        app.buttons["Slate"].tap()
        Thread.sleep(forTimeInterval: 0.4)
        attach("04-reading-appearance-slate")

        // Reset back to Vellum and dismiss appearance popover/sheet
        app.buttons["reset-appearance"].tap()
        app.buttons["Vellum"].tap()
        Thread.sleep(forTimeInterval: 0.25)
        if app.buttons["increase-text-size"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            Thread.sleep(forTimeInterval: 0.35)
        }
        if app.buttons["increase-text-size"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 0.35)
        }

        // Open Markdown Editor and capture keyboard accessory bar
        if app.buttons["Edit"].exists {
            app.buttons["Edit"].tap()
        } else if app.buttons["toolbar-edit"].exists {
            app.buttons["toolbar-edit"].tap()
        } else {
            app.buttons["Document Actions"].tap()
            app.buttons["Edit Document"].tap()
        }
        XCTAssertTrue(app.textViews["document-source"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["editor-bar-save"].waitForExistence(timeout: 5))
        attach("05-markdown-editor")
        app.buttons["Cancel"].tap()
        Thread.sleep(forTimeInterval: 0.3)

        // Navigate back to Home (with Continue Reading + Inbox badge + Horizontal Filter Chips)
        if app.buttons["Show Sidebar"].exists {
            app.buttons["Show Sidebar"].tap()
        } else {
            for _ in 0..<2 where app.navigationBars.buttons.firstMatch.exists && !app.buttons["open-inbox"].exists {
                app.navigationBars.buttons.firstMatch.tap()
                Thread.sleep(forTimeInterval: 0.3)
            }
        }
        XCTAssertTrue(app.buttons["continue-reading"].waitForExistence(timeout: 10))
        attach("06-home-with-continue-reading")

        // Open Inbox and capture segmented filter + unread dots + cards
        app.buttons["open-inbox"].tap()
        XCTAssertTrue(app.segmentedControls["inbox-filter-picker"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.5)
        attach("07-inbox-list")

        // Open an Inbox file and verify Reader Inbox Triage Banner (Move to Folder + Delete)
        let localNotes = app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "Notes.md")).firstMatch
        XCTAssertTrue(localNotes.waitForExistence(timeout: 10))
        localNotes.tap()
        XCTAssertTrue(app.buttons["reader-inbox-move"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["reader-inbox-delete"].exists)
        _ = app.webViews.staticTexts["Cloud notes"].waitForExistence(timeout: 5)
        attach("08-inbox-reader-triage")

        // Tap Move to Folder and capture folder sheet
        app.buttons["reader-inbox-move"].tap()
        XCTAssertTrue(app.navigationBars["Move to Folder"].waitForExistence(timeout: 5))
        attach("09-move-to-folder-sheet")
        app.buttons["Cancel"].tap()
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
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
