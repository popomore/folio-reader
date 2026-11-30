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

    func testTabsKeepTheirFolderAndReadingStateAndExposeCloudCleanup() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The phone uses bottom tabs.")
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Recent"].tap()
        XCTAssertTrue(app.navigationBars["Recently Read"].waitForExistence(timeout: 5))
        app.tabBars.buttons["iCloud"].tap()
        XCTAssertTrue(app.buttons["manage-reading-copies"].waitForExistence(timeout: 10))
        app.buttons["manage-reading-copies"].tap()
        XCTAssertTrue(app.navigationBars["Reading Copies"].waitForExistence(timeout: 10))
        screenshot("iPhone iCloud library and manual cleanup")
        app.tabBars.buttons["Folders"].tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 15))
        screenshot("iPhone tabs preserve the reading page")
        back()
        XCTAssertTrue(app.navigationBars["Sample Project"].exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.tabBars.buttons["Folders"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.tabBars.buttons["Recent"].exists)
        XCTAssertTrue(app.tabBars.buttons["iCloud"].exists)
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
        let folio = app.cells["Folio"]
        if !folio.waitForExistence(timeout: 5) {
            let more = app.cells.matching(NSPredicate(format: "label IN %@", ["More", "更多"])).firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 10))
            more.tap()
        }
        XCTAssertTrue(folio.waitForExistence(timeout: 10))
        folio.tap()
        let save = app.buttons["save-to-folio"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        screenshot("Folio system share extension")
        save.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 30), .completed)
        app.terminate()
        app.launch()
        let file = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "file:Shared ", "/Welcome.md")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 20))
        file.tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: 30))
        screenshot("Shared file received after relaunch")
    }

    private func sample() {
        app.launch()
        if app.tabBars.buttons["Folders"].exists { app.tabBars.buttons["Folders"].tap() }
        else {
            if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
            app.staticTexts["Folders"].firstMatch.tap()
        }
        let sample = app.buttons["Explore Sample Folder"]
        reveal(sample)
        sample.tap()
        XCTAssertTrue(app.navigationBars["Sample Project"].waitForExistence(timeout: 10))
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
