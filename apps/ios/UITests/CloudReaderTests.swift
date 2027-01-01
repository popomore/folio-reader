import XCTest
import UIKit

@MainActor
final class CloudReaderTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["FOLIO_CLOUD_TEST_LIBRARY"] = "1"
    }

    func testSendToCloudInboxKeepsOriginalEditableAndOpensEditableCopyInInbox() {
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        tapVisible(app.buttons["folder-Reading Project"])
        let file = app.descendants(matching: .any)["file:Welcome.md"].firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        tapVisible(file)
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))

        app.buttons["Document Actions"].tap()
        XCTAssertTrue(app.buttons["Edit Document"].waitForExistence(timeout: 5))
        let send = app.buttons["Send to iCloud Inbox"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()

        let notice = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Sent Welcome.md to iCloud Inbox")).firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        screenshot("Sent file to iCloud Inbox")

        app.terminate()
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        let inbox = app.buttons["open-inbox"]
        XCTAssertTrue(inbox.waitForExistence(timeout: 10))
        inbox.tap()

        let sentCopy = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Welcome.md' AND label CONTAINS 'iCloud Drive'")).firstMatch
        XCTAssertTrue(sentCopy.waitForExistence(timeout: 15))
        sentCopy.tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        app.checkEditingAvailable(true)
        screenshot("Editable file opened from iCloud Inbox")
    }

    func testICloudSettingsOmitsReadingCopiesAndExposesInboxToggle() {
        openCloudSettings()
        XCTAssertFalse(app.buttons["manage-reading-copies"].exists)
        screenshot("Simplified iCloud settings")
    }

    func testEmptyInboxCacheDisablesRemoval() {
        openCloudSettings()
        let empty = app.staticTexts["inbox-cache-empty"]
        if !empty.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(empty.waitForExistence(timeout: 5))
        let remove = app.buttons["remove-inbox-downloads"]
        XCTAssertTrue(remove.exists)
        XCTAssertFalse(remove.isEnabled)
    }

    private func openCloudSettings() {
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let cloud = app.buttons["icloud-settings"]
        tapVisible(cloud)
        XCTAssertTrue(app.switches["icloud-inbox"].waitForExistence(timeout: 5))
    }

    private func tapVisible(_ element: XCUIElement) {
        reveal(element)
        element.tap()
    }

    private func reveal(_ element: XCUIElement, searchAbove: Bool = false) {
        _ = element.waitForExistence(timeout: 2)
        let list = app.collectionViews.allElementsBoundByIndex.last(where: { $0.isHittable }) ?? app.collectionViews.firstMatch
        for _ in 0..<16 {
            var frame = list.exists ? list.frame : app.windows.firstMatch.frame
            if let bar = app.navigationBars.allElementsBoundByIndex.last(where: { $0.isHittable }) {
                let top = max(frame.minY, bar.frame.maxY)
                frame = CGRect(x: frame.minX, y: top, width: frame.width, height: max(0, frame.maxY - top))
            }
            if element.exists && element.isHittable {
                let fixedControl = !list.frame.intersects(element.frame) && app.windows.firstMatch.frame.contains(element.frame)
                let visible = frame.intersection(element.frame)
                if (visible.width >= min(44, element.frame.width) && visible.height >= min(44, element.frame.height)) || fixedControl { return }
            }
            let above = element.exists ? element.frame.minY < frame.minY : searchAbove
            if above {
                if list.exists { list.swipeDown() } else { app.swipeDown() }
            } else {
                if list.exists { list.swipeUp() } else { app.swipeUp() }
            }
        }
        screenshot("Control outside the visible scroll area")
        XCTFail("The requested control could not be scrolled fully into view.")
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
