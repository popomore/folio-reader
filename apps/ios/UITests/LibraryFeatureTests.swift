import XCTest
import UIKit

@MainActor
final class LibraryFeatureTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["FOLIO_CLOUD_TEST_LIBRARY"] = "1"
    }

    func testTabsKeepTheirReadingStateAndExposeCleanupWithoutAThirdDestination() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The phone uses bottom tabs.")
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Recent"].tap()
        XCTAssertTrue(app.buttons["recent-Welcome.md"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["recent-Field Notes.md"].exists)
        app.buttons["recent-Welcome.md"].tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Files"].tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 10))
        back()
        XCTAssertTrue(app.navigationBars["Reading Project"].exists)
        back()
        reveal(app.buttons["manage-reading-copies"])
        app.buttons["manage-reading-copies"].tap()
        XCTAssertTrue(app.navigationBars["Reading Copies"].waitForExistence(timeout: 10))
        screenshot("Two destinations and explicit reading-copy cleanup")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.tabBars.buttons["Files"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Recent"].exists)
        XCTAssertFalse(app.tabBars.buttons["iCloud"].exists)
    }

    func testAllSixModelFormatsRenderAndExposeTouchControls() {
        sample()
        tapFile("3D Models")
        for name in ["cube-ascii.stl", "cube.obj", "cube.ply", "cube.gltf", "cube.glb", "assembly.3mf"] {
            tapFile("3D Models/\(name)")
            assertModel()
            XCTAssertTrue(app.webViews.buttons["Reset view"].exists)
            let wireframe = app.webViews.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Wireframe")).firstMatch
            XCTAssertTrue(wireframe.exists)
            wireframe.tap()
            if name == "assembly.3mf" { screenshot("3MF preview on iPhone") }
            back()
        }
    }

    func testZIPEntriesPreviewRelativeLinksImagesAndModelSidecarsReadOnly() {
        sample()
        tapFile("Sample.zip")
        let readme = app.buttons["zip:Read Me.md"]
        reveal(readme)
        readme.tap()
        XCTAssertTrue(app.webViews.staticTexts["Inside the ZIP"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Edit Document"].exists)
        let link = app.webViews.links["Open the table"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(app.webViews.staticTexts["ZIP preview"].waitForExistence(timeout: 30))
        screenshot("Read-only linked CSV inside ZIP")
        app.buttons["Done"].tap()
        let search = app.textFields["search-zip"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("cube.gltf")
        let model = app.buttons["zip:Models/cube.gltf"]
        XCTAssertTrue(model.waitForExistence(timeout: 5))
        model.tap()
        assertModel()
        screenshot("glTF sidecar preview inside ZIP")
    }

    func testSystemShareExtensionSavesAFileAndItSurvivesRelaunch() {
        app.launchEnvironment["FOLIO_UI_TEST_SHARED_INBOX"] = "1"
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 30))
        app.buttons["Document Actions"].tap()
        app.buttons["Share File"].tap()
        chooseFolioShareActivity()
        let save = app.buttons["save-to-folio"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["On This iPhone"].exists || app.staticTexts["On This iPad"].exists)
        XCTAssertFalse(app.staticTexts["Saved on this device in Shared Files. Open Folio to read them."].exists)
        screenshot("Folio system share extension")
        save.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 30), .completed)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 30))
        screenshot("Shared file received after relaunch")
    }

    func testSystemShareExtensionPreviewsAnUnnamedWebLinkAndOffersPageImport() {
        app.launchEnvironment["FOLIO_UI_TEST_SHARED_INBOX"] = "1"
        app.launchEnvironment["FOLIO_UI_TEST_SHARE_URL"] = "https://example.invalid/article"
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 30))
        app.buttons["Document Actions"].tap()
        app.buttons["Share File"].tap()
        chooseFolioShareActivity()
        let save = app.buttons["save-to-folio"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["https://example.invalid/article"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Shared item 1"].exists)
        screenshot("Web link share preview and on-device destination")
        save.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 30), .completed)
        app.terminate()
        app.launch()
        let openPage = app.buttons["Open Page to Import"]
        XCTAssertTrue(openPage.waitForExistence(timeout: 40))
        openPage.tap()
        XCTAssertTrue(app.navigationBars["Import Article"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Save Article"].exists)
        screenshot("User-operated page import")
        app.buttons["Close"].tap()
        XCTAssertTrue(app.webViews.links["https://example.invalid/article"].exists)
    }

    private func chooseFolioShareActivity() {
        let folio = NSPredicate(format: "label == %@", "Folio")
        let more = NSPredicate(format: "label IN %@", ["More", "更多"])
        func activity(_ predicate: NSPredicate) -> XCUIElement? {
            let candidates = app.cells.matching(predicate).allElementsBoundByIndex
                + app.buttons.matching(predicate).allElementsBoundByIndex
            return candidates.first { $0.isHittable }
        }
        let initialDeadline = Date().addingTimeInterval(15)
        while Date() < initialDeadline {
            if let item = activity(folio) { item.tap(); return }
            if let item = activity(more) { item.tap(); break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        let expandedDeadline = Date().addingTimeInterval(15)
        while Date() < expandedDeadline {
            if let item = activity(folio) { item.tap(); return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("A visible Folio activity was not available in the system share sheet.")
    }

    private func sample() {
        app.launch()
        if app.tabBars.buttons["Files"].exists { app.tabBars.buttons["Files"].tap() }
        else {
            if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
            app.staticTexts["Files"].firstMatch.tap()
        }
        let sample = app.staticTexts["Reading Project"].firstMatch
        reveal(sample)
        sample.tap()
        XCTAssertTrue(app.navigationBars["Reading Project"].waitForExistence(timeout: 10))
    }

    private func tapFile(_ path: String) {
        let file = app.descendants(matching: .any).matching(identifier: "file:\(path)").firstMatch
        reveal(file)
        file.tap()
    }
    private func back() { app.navigationBars.buttons["BackButton"].firstMatch.tap() }
    private func assertModel() {
        let status = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "triangle")).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 30), "The model must finish rendering.")
    }
    private func reveal(_ element: XCUIElement) {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            app.swipeUp()
        }
        screenshot("Requested control not visible")
        XCTFail("The requested control must be visible.")
    }
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
