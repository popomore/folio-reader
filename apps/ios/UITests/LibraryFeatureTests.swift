import Network
import XCTest
import UIKit

@MainActor
final class LibraryFeatureTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launchEnvironment["FOLIO_CLOUD_TEST_LIBRARY"] = "1"
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
        try await super.tearDown()
    }

    private func destination(_ title: String) {
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        if title == "Inbox" {
            let inbox = app.buttons["open-inbox"]
            if inbox.waitForExistence(timeout: 10) {
                inbox.tap()
            }
        } else if title == "Files" {
            if app.navigationBars["Inbox"].exists { back() }
        } else if app.buttons[title].exists {
            app.buttons[title].firstMatch.tap()
        }
    }

    #if targetEnvironment(simulator)
    func testPasteCreatesInboxDocumentOnlyOnTap() {
        let clipboard = UIPasteboard.general
        clipboard.setItems([["public.utf8-plain-text": "# Clipboard fixture\n"]],
                           options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        let revision = clipboard.changeCount
        defer { if clipboard.changeCount == revision { clipboard.setItems([], options: [.localOnly: true]) } }

        app.launch()
        destination("Inbox")
        XCTAssertTrue(app.staticTexts["Inbox Is Empty"].waitForExistence(timeout: 10))
        let hint = app.staticTexts["inbox-clipboard-suggestion"]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        XCTAssertEqual(hint.label, "Text on clipboard")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Inbox Is Empty"].waitForExistence(timeout: 10))
        app.buttons["add-to-inbox"].tap()
        let paste = app.buttons["paste-to-inbox"]
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        paste.tap()
        let notes = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Clipboard.md'"))
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(notes.count, 1)
        XCTAssertFalse(hint.exists)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(hint.exists)
        app.buttons["add-to-inbox"].tap()
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        paste.tap()
        let notice = app.staticTexts["inbox-clipboard-notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 10))
        XCTAssertEqual(notice.label, "Already in Inbox")
        XCTAssertEqual(notes.count, 1)
        screenshot("Pasted document in Inbox")
        app.terminate()
        app.launch()
        destination("Inbox")
        XCTAssertTrue(notes.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(notes.count, 1)
        notes.firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["Clipboard fixture"].waitForExistence(timeout: documentTimeout))
    }
    #endif

    func testCreateSaveAndSwipeDeleteInboxFile() {
        app.launch()
        destination("Inbox")
        let add = app.buttons["add-to-inbox"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let newFile = app.buttons["new-inbox-file"]
        XCTAssertTrue(newFile.waitForExistence(timeout: 10))
        screenshot("Inbox add menu")
        newFile.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Journal")
        app.alerts.buttons["Create"].tap()
        let editor = app.textViews["document-source"]
        XCTAssertTrue(editor.waitForExistence(timeout: documentTimeout))
        editor.tap()
        editor.typeText("# Journal entry")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.webViews.staticTexts["Journal entry"].waitForExistence(timeout: documentTimeout))
        app.terminate()
        app.launch()
        destination("Inbox")
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Journal.md'")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        screenshot("New Inbox file")
        app.buttons["File Actions"].firstMatch.tap()
        app.buttons["Delete…"].firstMatch.tap()
        XCTAssertTrue(app.alerts.staticTexts["This permanently deletes the Inbox file on this device."].waitForExistence(timeout: 5))
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(item.exists)
        item.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(item.exists)
        screenshot("Inbox swipe to delete")
        delete.tap()
        XCTAssertTrue(app.alerts.staticTexts["This permanently deletes the Inbox file on this device."].waitForExistence(timeout: 5))
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Inbox Is Empty"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        destination("Inbox")
        XCTAssertTrue(app.staticTexts["Inbox Is Empty"].waitForExistence(timeout: 10))
    }

    func testMixedInbox() {
        app.launchEnvironment["FOLIO_UI_TEST_MIXED_INBOX"] = "1"
        app.launch()
        destination("Inbox")
        let local = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Notes.md' AND label CONTAINS 'On This Device'")).firstMatch
        let cloud = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Notes.md' AND label CONTAINS 'iCloud Drive'")).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 10))
        XCTAssertTrue(cloud.waitForExistence(timeout: 10))
        let plan = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Project Research'")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        XCTAssertLessThan(cloud.frame.minY, local.frame.minY)
        XCTAssertLessThan(local.frame.minY, plan.frame.minY)
        XCTAssertEqual(local.frame.minX, cloud.frame.minX, accuracy: 1)
        XCTAssertFalse(app.staticTexts["On This Device"].exists)
        XCTAssertFalse(app.staticTexts["iCloud Drive"].exists)
        screenshot("Mixed Inbox")
        cloud.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Delete…"].waitForExistence(timeout: 5))
        app.buttons["Delete…"].tap()
        XCTAssertTrue(app.staticTexts["This permanently deletes the iCloud file on all your devices."].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        cloud.swipeLeft()
        app.buttons["Delete"].firstMatch.tap()
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(cloud.waitForNonExistence(timeout: 10))
        local.tap()
        XCTAssertTrue(app.webViews.staticTexts["Local notes"].waitForExistence(timeout: documentTimeout))
    }

    func testMixedInboxLargeType() {
        app.launchEnvironment["FOLIO_UI_TEST_MIXED_INBOX"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"]
        app.launch()
        destination("Inbox")
        let plan = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Project Research'")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        XCTAssertTrue(plan.label.contains("iCloud Drive"))
        XCTAssertGreaterThan(plan.frame.height, 44)
        screenshot("Inbox large type")
    }

    func testInboxAndSharedFolderNavigation() {
        app.launch()
        destination("Inbox")
        XCTAssertTrue(app.staticTexts["Inbox Is Empty"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.switches["icloud-inbox"].exists)
        screenshot("Inbox")
        destination("Files")
        app.buttons["Settings"].tap()
        app.buttons["icloud-settings"].tap()
        XCTAssertTrue(app.switches["icloud-inbox"].waitForExistence(timeout: 5))
        let back = app.navigationBars["iCloud"].buttons.firstMatch
        if back.exists { back.tap() } else { app.buttons["BackButton"].tap() }
        app.buttons["Done"].tap()
        app.buttons["Add"].firstMatch.tap()
        app.buttons["New iCloud Folder"].firstMatch.tap()
        let name = app.alerts.textFields.firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Journal")
        app.alerts.buttons["Create"].tap()
        let folder = app.buttons["folder-Journal"]
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        folder.tap()
        XCTAssertTrue(app.navigationBars["Journal"].waitForExistence(timeout: 10))
        screenshot("Shared folder")
    }

    func testSingleRootHomeInboxAndContinueReadingNavigation() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The phone uses single-root navigation without bottom tabs.")
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        back()
        XCTAssertTrue(app.navigationBars["Reading Project"].exists)
        back()
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.buttons["manage-reading-copies"].exists)
        let resume = app.buttons["continue-reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        XCTAssertTrue(resume.label.contains("Welcome.md"))
        let openRecent = app.buttons["open-recent"]
        XCTAssertTrue(openRecent.exists)
        openRecent.tap()
        XCTAssertTrue(app.buttons["recent-Welcome.md"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["recent-Field Notes.md"].exists)
        app.buttons["recent-Welcome.md"].tap()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        back()
        back()
        screenshot("Single-root Home with Continue Reading, Inbox, and Folders")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        XCTAssertTrue(app.buttons["open-inbox"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        app.buttons["open-inbox"].tap()
        XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
    }

    func testModelDragKeepsPreviewOpenAndEdgeSwipeReturns() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The phone pushes the preview onto the navigation stack.")
        sample()
        tapFile("3D Models")
        tapFile("3D Models/cube.ply")
        assertModel()
        let preview = app.webViews.firstMatch
        let start = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        let end = preview.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        screenshot("Model before drag")
        start.press(forDuration: 0, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        screenshot("Model after drag")
        XCTAssertTrue(preview.buttons["Reset view"].isHittable)

        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.navigationBars["3D Models"].waitForExistence(timeout: 5))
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
        // Keep the archive row clear of the floating search field on compact screens.
        if UIDevice.current.userInterfaceIdiom == .phone { app.swipeUp() }
        tapFile("Sample.zip")
        let readme = app.buttons["zip:Read Me.md"]
        reveal(readme)
        readme.tap()
        XCTAssertTrue(app.webViews.staticTexts["Inside the ZIP"].waitForExistence(timeout: documentTimeout))
        XCTAssertFalse(app.buttons["Edit Document"].exists)
        let link = app.webViews.links["Open the table"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(app.webViews.staticTexts["ZIP preview"].waitForExistence(timeout: documentTimeout))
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
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        app.buttons["Share File"].tap()
        chooseFolioShareActivity()
        let save = app.buttons["save-to-folio"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["On This iPhone"].exists || app.staticTexts["On This iPad"].exists)
        XCTAssertFalse(app.staticTexts["Saved on this device in Shared Files. Open Folio to read them."].exists)
        assertShareHeaderFits()
        screenshot("Folio system share extension")
        save.tap()
        let openInFolio = app.buttons["open-in-folio"]
        let close = app.buttons["close-share-sheet"]
        XCTAssertTrue(openInFolio.waitForExistence(timeout: 30))
        XCTAssertTrue(close.exists)
        screenshot("Folio share saved confirmation")
        close.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 15), .completed)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        screenshot("Shared file received after relaunch")
    }

    func testSystemShareExtensionPreviewsAnUnnamedWebLinkAndOffersPageImport() {
        app.launchEnvironment["FOLIO_UI_TEST_SHARED_INBOX"] = "1"
        app.launchEnvironment["FOLIO_UI_TEST_SHARE_URL"] = "https://example.invalid/article"
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        app.buttons["Share File"].tap()
        chooseFolioShareActivity(fromExpandedList: true)
        let extract = app.buttons["extract-web-article"]
        let save = app.buttons["save-to-folio"]
        XCTAssertTrue(extract.waitForExistence(timeout: 10))
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["https://example.invalid/article"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Shared item 1"].exists)
        assertShareHeaderFits(expectExtract: true)
        screenshot("Web link share preview and on-device destination")
        save.tap()
        let openInFolio = app.buttons["open-in-folio"]
        let close = app.buttons["close-share-sheet"]
        XCTAssertTrue(openInFolio.waitForExistence(timeout: 30))
        XCTAssertTrue(close.exists)
        screenshot("Web link saved with open and close actions")
        close.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 15), .completed)
        app.terminate()
        app.launch()
        let openPage = app.buttons["Open Page to Import"]
        XCTAssertTrue(openPage.waitForExistence(timeout: 40))
        openPage.tap()
        XCTAssertTrue(app.navigationBars["Import Article"].waitForExistence(timeout: 10))
        assertArticleControlsFit()
        screenshot("User-operated page import")
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertGreaterThan(app.frame.width, app.frame.height)
            assertArticleControlsFit()
            screenshot("Article import actions in phone landscape")
            XCUIDevice.shared.orientation = .portrait
        }
        app.buttons["Close"].tap()
        XCTAssertTrue(app.webViews.links["https://example.invalid/article"].exists)
    }

    func testSystemShareExtensionExtractsArticleAndSavesText() throws {
        let paragraphs = (1...5).map {
            "<p>Paragraph \($0). Extracted offline article prose verified directly inside the Folio iOS share sheet before saving.</p>"
        }.joined()
        let html = "<!doctype html><html><head><meta charset='utf-8'><title>Extracted Share Article</title><meta name='author' content='Tae Kim'><meta property='article:published_time' content='2026-05-04'></head><body><article><h1>Extracted Share Article</h1>\(paragraphs)</article></body></html>"
        let server = try LocalArticleServer(html: html)
        defer { server.stop() }
        app.launchEnvironment["FOLIO_UI_TEST_SHARED_INBOX"] = "1"
        app.launchEnvironment["FOLIO_UI_TEST_SHARE_URL"] = server.url.absoluteString
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        app.buttons["Share File"].tap()
        chooseFolioShareActivity()
        let extract = app.buttons["extract-web-article"]
        XCTAssertTrue(extract.waitForExistence(timeout: 10))
        extract.tap()
        let saveArticle = app.buttons["save-article"]
        XCTAssertTrue(saveArticle.waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["Extracted Share Article"].exists)
        XCTAssertTrue(app.staticTexts["share-extracted-preview"].exists)
        screenshot("Extracted article preview in share sheet")
        saveArticle.tap()
        let openInFolio = app.buttons["open-in-folio"]
        let close = app.buttons["close-share-sheet"]
        XCTAssertTrue(openInFolio.waitForExistence(timeout: 20))
        XCTAssertTrue(close.exists)
        screenshot("Extracted article saved confirmation")
        close.tap()
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 15), .completed)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Extracted Share Article"].waitForExistence(timeout: documentTimeout))
        XCTAssertFalse(app.buttons["Open Page to Import"].exists)
        screenshot("Extracted article opened in Folio")
    }

    func testWebClipShareHeaderFitsPhoneLandscape() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom != .phone, "The phone uses the compact landscape sheet.")
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchEnvironment["FOLIO_UI_TEST_SHARED_INBOX"] = "1"
        app.launchEnvironment["FOLIO_UI_TEST_SHARE_URL"] = "https://example.invalid/article"
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        app.buttons["Share File"].tap()
        chooseFolioShareActivity()
        XCTAssertTrue(app.buttons["save-to-folio"].waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertGreaterThan(app.frame.width, app.frame.height)
        assertShareHeaderFits(expectExtract: true)
        screenshot("Web clip share header in phone landscape")
        let surface = app.otherElements["share-import-surface"]
        surface.buttons["Cancel"].tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: surface)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 10), .completed)
    }

    private func assertArticleControlsFit() {
        let page = app.webViews["web-import-page"]
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        let save = app.buttons["Save Article"]
        XCTAssertTrue(save.exists)
        XCTAssertGreaterThanOrEqual(save.frame.minY - page.frame.maxY, 12,
                                    "Saving an article needs a separate action area below the page.")
        XCTAssertGreaterThanOrEqual(save.frame.minX - page.frame.minX, 16)
        XCTAssertGreaterThanOrEqual(page.frame.maxX - save.frame.maxX, 16)
        XCTAssertGreaterThanOrEqual(save.frame.height, 44)
        let navigation = app.navigationBars["Import Article"]
        let title = navigation.staticTexts["Import Article"]
        let close = navigation.buttons["Close"]
        XCTAssertTrue(title.exists)
        XCTAssertTrue(close.exists)
        XCTAssertFalse(title.frame.intersects(close.frame))
        let geometry = XCTAttachment(string: "Page: \(page.frame)\nSave: \(save.frame)\nClose: \(close.frame)\nTitle: \(title.frame)")
        geometry.name = "Article import action geometry"
        geometry.lifetime = .keepAlways
        add(geometry)
    }

    private func assertShareHeaderFits(expectExtract: Bool = false) {
        let surface = app.otherElements["share-import-surface"]
        XCTAssertTrue(surface.waitForExistence(timeout: 5))
        let title = surface.staticTexts["Save to Folio"]
        let save = surface.buttons["save-to-folio"]
        let cancel = surface.buttons["Cancel"]
        XCTAssertTrue(title.exists)
        XCTAssertTrue(cancel.exists)
        XCTAssertTrue(save.exists)
        var actions = [save, cancel]
        if expectExtract {
            let extract = surface.buttons["extract-web-article"]
            XCTAssertTrue(extract.exists)
            XCTAssertFalse(extract.frame.intersects(save.frame), "Extract and Save Link buttons must not overlap.")
            actions.append(extract)
        }
        for action in actions {
            XCTAssertGreaterThanOrEqual(action.frame.minY - surface.frame.minY, 12,
                                        "Share actions need space below the sheet's top edge.")
            XCTAssertGreaterThanOrEqual(action.frame.minX - surface.frame.minX, 12)
            XCTAssertGreaterThanOrEqual(surface.frame.maxX - action.frame.maxX, 12)
            XCTAssertGreaterThanOrEqual(action.frame.height, 44)
            XCTAssertFalse(action.frame.intersects(title.frame), "Actions must not overlap the sheet title.")
        }
        let geometry = XCTAttachment(string: "Surface: \(surface.frame)\nSave: \(save.frame)\nCancel: \(cancel.frame)\nTitle: \(title.frame)")
        geometry.name = "Web clip share header geometry"
        geometry.lifetime = .keepAlways
        add(geometry)
    }

    private func chooseFolioShareActivity(fromExpandedList: Bool = false) {
        let folio = NSPredicate(format: "label == %@", "Folio")
        let more = NSPredicate(format: "label IN %@", ["More", "更多"])
        func activity(_ predicate: NSPredicate, in container: XCUIElement) -> XCUIElement? {
            let candidates = container.cells.matching(predicate).allElementsBoundByIndex
                + container.cells.containing(predicate).allElementsBoundByIndex
                + container.buttons.matching(predicate).allElementsBoundByIndex
            for item in candidates {
                let icon = item.images["activityImageView"].firstMatch
                if icon.exists && icon.isHittable { return icon }
                if item.isHittable { return item }
            }
            return nil
        }
        func fail(_ message: String) {
            screenshot("Folio share activity did not open")
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "System share sheet hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            XCTFail(message)
        }
        let sheet = app.otherElements["ActivityListView"].firstMatch
        let expandedList = app.otherElements["AppsView"].firstMatch
        let save = app.buttons["save-to-folio"]
        // The remote system service can start after the host sheet is already present.
        guard sheet.cells["shareCell"].firstMatch.waitForExistence(timeout: 60) else {
            fail("The system share sheet did not finish loading its activities.")
            return
        }
        let deadline = Date().addingTimeInterval(30)
        var openedExpandedList = false
        while Date() < deadline {
            if save.exists { return }
            let isExpanded = expandedList.exists
            let container = isExpanded ? expandedList : sheet
            if (!fromExpandedList || isExpanded), let item = activity(folio, in: container) {
                item.tap()
                // Wait for the extension instead of tapping activities behind its loading view.
                if !save.waitForExistence(timeout: 30) {
                    fail("Folio's share extension did not open after selecting its activity.")
                }
                return
            } else if !openedExpandedList && !isExpanded, let item = activity(more, in: sheet) {
                item.tap()
                openedExpandedList = true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        fail("Folio's activity was not available in the system share sheet.")
    }

    private func sample() {
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        let sample = app.buttons["folder-Reading Project"]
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
        XCTAssertTrue(status.waitForExistence(timeout: documentTimeout), "The model must finish rendering.")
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
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

private final class LocalArticleServer: @unchecked Sendable {
    let url: URL
    private let listener: NWListener
    private let queue = DispatchQueue(label: "FolioUITests.LocalArticleServer")

    init(html: String) throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener
        let body = Data(html.utf8)
        let response = Data("HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            else if case .failed = state { ready.signal() }
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global(qos: .userInitiated))
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { _, _, _, _ in
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port?.rawValue else {
            listener.cancel()
            throw NSError(domain: "LocalArticleServer", code: 1)
        }
        url = URL(string: "http://127.0.0.1:\(port)/article")!
    }

    func stop() {
        listener.cancel()
    }
}
