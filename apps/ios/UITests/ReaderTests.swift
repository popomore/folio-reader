import XCTest
import UIKit

// Allow cold WebKit and accessibility startup, matching the native renderer checks.
let documentTimeout: TimeInterval = 60

@MainActor
extension XCUIApplication {
    func checkEditingAvailable(_ expected: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let actions = buttons["Document Actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: documentTimeout), file: file, line: line)
        actions.tap()
        let reload = buttons["Reload Document"]
        XCTAssertTrue(reload.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertEqual(buttons["Edit Document"].exists, expected, file: file, line: line)
        // Dismiss the menu outside its bounds without choosing a document action.
        coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).tap()
        XCTAssertTrue(reload.waitForNonExistence(timeout: 5), file: file, line: line)
    }
}

@MainActor
final class ReaderTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_UI_TEST_LIBRARY"] = UUID().uuidString
    }

    func testRecentSearchAndReopen() {
        sample()
        tapFile("Welcome.md")
        let link = app.webViews.links["Field Notes"]
        XCTAssertTrue(link.waitForExistence(timeout: documentTimeout))
        link.tap()
        XCTAssertTrue(app.webViews.staticTexts["Along the shore"].waitForExistence(timeout: documentTimeout))
        app.terminate()
        app.launch()
        let resume = app.buttons["continue-reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 10))
        XCTAssertTrue(resume.label.contains("Field Notes.md"))
        if UIDevice.current.userInterfaceIdiom == .phone {
            XCTAssertTrue(app.staticTexts["Folio"].exists)
            XCTAssertFalse(app.tabBars.firstMatch.exists)
        }
        let openRecent = app.buttons["open-recent"]
        XCTAssertTrue(openRecent.waitForExistence(timeout: 5))
        openRecent.tap()
        let notes = app.buttons["recent-Field Notes.md"]
        let welcome = app.buttons["recent-Welcome.md"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10))
        XCTAssertTrue(welcome.exists)
        XCTAssertTrue(notes.label.contains("On This Device"))
        XCTAssertTrue(app.staticTexts["TODAY"].exists)
        screenshot("Recently Read")
        let search = app.textFields["Search recent"]
        search.tap()
        search.typeText("shoreline")
        XCTAssertTrue(app.staticTexts["No Matching Files"].waitForExistence(timeout: 5))
        XCTAssertFalse(notes.exists)
        app.buttons["Clear Search"].tap()
        search.typeText("field")
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        XCTAssertFalse(welcome.exists)
        notes.tap()
        XCTAssertTrue(app.webViews.staticTexts["Along the shore"].waitForExistence(timeout: documentTimeout))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        screenshot("Field Notes from Recent")
        let share = app.buttons["Share File"]
        XCTAssertTrue(share.isHittable)
        XCTAssertGreaterThanOrEqual(share.frame.width, 44)
        XCTAssertGreaterThanOrEqual(share.frame.height, 44)
        XCTAssertFalse(app.buttons["Edit Document"].exists)
        app.buttons["Reading Appearance"].tap()
        XCTAssertTrue(app.staticTexts["Reading Appearance"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["reset-appearance"].exists)
    }

    func testCreateSubfolderAndMoveFileAndFolder() {
        sample()
        app.buttons["New Folder"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Archive")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(file("Archive").waitForExistence(timeout: 10))
        for path in ["Book.epub", "Notes"] {
            reveal(file(path))
            file(path).press(forDuration: 1)
            app.buttons["Move…"].firstMatch.tap()
            let root = app.buttons["move-root:Reading Project"]
            XCTAssertTrue(root.waitForExistence(timeout: 5))
            root.tap()
            let folder = app.buttons["move-folder:Archive"]
            XCTAssertTrue(folder.waitForExistence(timeout: 5))
            folder.tap()
            let move = app.buttons["Move Here"]
            XCTAssertTrue(move.waitForExistence(timeout: 5))
            move.tap()
            XCTAssertTrue(move.waitForNonExistence(timeout: 10))
            XCTAssertTrue(file(path).waitForNonExistence(timeout: 5))
        }
        tapFile("Archive")
        XCTAssertTrue(file("Archive/Book.epub").waitForExistence(timeout: 5))
        tapFile("Archive/Notes")
        tapFile("Archive/Notes/Field Notes.md")
        XCTAssertTrue(app.webViews.staticTexts["Along the shore"].waitForExistence(timeout: documentTimeout))
    }

    func testMOBIReadableWithoutEditing() {
        sample()
        tapFile("Book.mobi")
        XCTAssertTrue(app.webViews.staticTexts["Harbor Lights"].waitForExistence(timeout: documentTimeout))
        XCTAssertTrue(app.webViews.staticTexts["灯塔亮了，海面铺满星光。"].exists)
        app.checkEditingAvailable(false)
        screenshot("MOBI reading")
    }

    func testEPUBNavigationAndChapterLinks() {
        sample()
        tapFile("Book.epub")
        let first = app.webViews.staticTexts["First chapter"]
        let second = app.webViews.staticTexts["第二章"]
        XCTAssertTrue(first.waitForExistence(timeout: documentTimeout))
        app.checkEditingAvailable(false)
        screenshot("EPUB first chapter")
        let previous = app.buttons["ebook-previous"]
        let next = app.buttons["ebook-next"]
        XCTAssertFalse(previous.isEnabled)
        XCTAssertTrue(next.isHittable)
        app.webViews.links["Continue reading"].tap()
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        XCTAssertFalse(next.isEnabled)
        previous.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        next.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 15))
        app.buttons["ebook-contents"].tap()
        let chapter = app.buttons["First chapter"]
        XCTAssertTrue(chapter.waitForExistence(timeout: 5))
        screenshot("EPUB contents")
        chapter.tap()
        XCTAssertTrue(first.waitForExistence(timeout: 15))
    }

    func testReadAloudMenu() {
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        app.buttons["Document Actions"].tap()
        let read = app.buttons["Read Aloud"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        XCTAssertTrue(read.isEnabled)
        XCTAssertTrue(app.buttons["Chinese Voice"].waitForExistence(timeout: 5))
        app.buttons["Chinese Voice"].tap()
        for voice in ["Lin", "Wei", "Jun"] {
            XCTAssertTrue(app.buttons[voice].waitForExistence(timeout: 5))
        }
    }

    func testReadAloudPlaybackOrDownloadPrompt() {
        sample()
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        app.buttons["Document Actions"].tap()
        let read = app.buttons["Read Aloud"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        read.tap()
        // A fresh simulator must stay offline. With models already installed,
        // exercise the audio controls against the actual native runtime.
        let download = app.alerts.buttons["Download and Read"]
        if download.waitForExistence(timeout: 3) {
            app.alerts.buttons["Cancel"].tap()
            XCTAssertTrue(download.waitForNonExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Stop Reading"].exists)
            return
        }
        let pause = app.buttons["Pause Reading"]
        XCTAssertTrue(pause.waitForExistence(timeout: 15))
        pause.tap()
        let resume = app.buttons["Resume Reading"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        resume.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 5))
        let stop = app.buttons["Stop Reading"]
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 5))
    }

    func testBrowseMarkdownOutlineAndRelativeLink() {
        sample()
        tapFile("Welcome.md")
        let heading = app.webViews.staticTexts["A place for your project files"]
        XCTAssertTrue(heading.waitForExistence(timeout: documentTimeout))
        screenshot("Markdown reader")
        app.buttons["Document Outline"].tap()
        XCTAssertTrue(app.navigationBars["Contents"].waitForExistence(timeout: 5))
        app.buttons["Your next thought"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Your next thought"].waitForExistence(timeout: documentTimeout))
        screenshot("Document outline navigation")
        relaunchSample()
        tapFile("Welcome.md")
        let link = app.webViews.links["Field Notes"]
        XCTAssertTrue(link.waitForExistence(timeout: documentTimeout))
        link.tap()
        XCTAssertTrue(app.webViews.staticTexts["Field Notes"].waitForExistence(timeout: documentTimeout))
        if UIDevice.current.userInterfaceIdiom == .phone {
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
            XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        } else {
            XCUIDevice.shared.orientation = .landscapeLeft
            defer { XCUIDevice.shared.orientation = .portrait }
            let folders = app.navigationBars["Reading Project"].firstMatch
            XCTAssertTrue(folders.waitForExistence(timeout: 5))
            XCTAssertTrue(app.webViews.staticTexts["Field Notes"].exists)
            let reader = app.webViews.firstMatch
            XCTAssertGreaterThanOrEqual(reader.frame.minX, folders.frame.maxX)
            XCTAssertTrue(reader.isHittable)
            let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            landscape.name = "iPad 2-column sidebar preserves the reading page"
            landscape.lifetime = .keepAlways
            add(landscape)
        }
    }

    func testHTMLPreviewSourceAndRelativeLink() {
        sample()
        tapFile("Notes")
        tapFile("Notes/Coast.html")
        let title = app.webViews.staticTexts["Coastal observations"]
        XCTAssertTrue(title.waitForExistence(timeout: documentTimeout))
        app.buttons["Document Actions"].tap()
        app.buttons["Edit Document"].tap()
        let editor = app.textViews["document-source"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertTrue((editor.value as? String)?.contains("./Styles/coast.css?v=2") == true)
        app.buttons["Cancel"].tap()
        let link = app.webViews.links["Read field notes"]
        XCTAssertTrue(link.waitForExistence(timeout: documentTimeout))
        link.tap()
        XCTAssertTrue(app.webViews.staticTexts["Along the shore"].waitForExistence(timeout: documentTimeout))
    }

    func testEditSaveAndReopen() {
        sample()
        notes()
        editDocument()
        let editor = app.textViews["document-source"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("\nSaved from the iOS UI test.\n")
        app.buttons["Save"].tap()
        XCTAssertTrue(preview(containing: "Saved from the iOS UI test.").waitForExistence(timeout: documentTimeout))
        relaunchSample()
        notes()
        XCTAssertTrue(preview(containing: "Saved from the iOS UI test.").waitForExistence(timeout: documentTimeout))
        screenshot("Saved document after relaunch")
    }

    func testCancelProtectsAnUnsavedDraft() {
        sample()
        notes()
        editDocument()
        let editor = app.textViews["document-source"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("\nDo not save this draft.\n")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Keep Editing"].waitForExistence(timeout: 5))
        app.buttons["Keep Editing"].tap()
        XCTAssertTrue((editor.value as? String)?.contains("Do not save this draft.") == true)
        app.buttons["Cancel"].tap()
        app.buttons["Discard Changes"].tap()
        editDocument()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertFalse((editor.value as? String)?.contains("Do not save this draft.") == true)
    }

    func testTablePDFAndImagePreviews() {
        sample()
        tapFile("Data")
        tapFile("Data/reading-list.csv")
        XCTAssertTrue(app.webViews.staticTexts["In progress"].waitForExistence(timeout: documentTimeout))
        screenshot("CSV table")
        relaunchSample()
        tapFile("Reference.pdf")
        XCTAssertTrue(app.descendants(matching: .any)["pdf-preview"].waitForExistence(timeout: 15))
        screenshot("PDF reader")
        relaunchSample()
        tapFile("Images")
        tapFile("Images/folio.png")
        XCTAssertTrue(app.images["folio.png"].waitForExistence(timeout: 15))
        screenshot("Image reader")
    }

    func testLibrarySearchOpensNestedTextMatch() {
        app.launch()
        selectFolders()
        let project = app.buttons["folder-Reading Project"]
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        let search = app.searchFields.firstMatch
        if !search.exists { project.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("lighthouse")
        let match = app.buttons["search:Notes/Field Notes.md"]
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        XCTAssertFalse(project.exists)
        match.tap()
        XCTAssertTrue(app.webViews.staticTexts["Along the shore"].waitForExistence(timeout: documentTimeout))
    }

    func testFolderSearchAndSystemPickerCancellation() {
        sample()
        let search = app.searchFields.firstMatch
        if !search.exists { app.swipeDown() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("field notes")
        XCTAssertTrue(file("Notes/Field Notes.md").waitForExistence(timeout: 5))
        XCTAssertFalse(file("Reference.pdf").exists)
        app.terminate()
        app.launch()
        selectFolders()
        app.buttons["Add"].tap()
        app.buttons["Add Folder"].tap()
        let picker = app.otherElements["Browse View (Picker)"]
        XCTAssertTrue(picker.waitForExistence(timeout: 20))
        screenshot("System folder picker")
        if UIDevice.current.userInterfaceIdiom == .phone {
            let handle = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01))
            let bottom = picker.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))
            handle.press(forDuration: 0.1, thenDragTo: bottom)
        } else {
            XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10))
            app.buttons["Cancel"].tap()
        }
        let dismissed = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: picker)
        wait(for: [dismissed], timeout: 10)
        XCTAssertTrue(app.staticTexts["Reading Project"].firstMatch.waitForExistence(timeout: 5))
    }

    func testReadingSettingsAndDarkAppearance() {
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.buttons["appearance-picker"].tap()
        app.buttons["Dark"].tap()
        let style = app.buttons["reading-style-picker"]
        reveal(style)
        style.tap()
        app.buttons["Editorial"].tap()
        XCTAssertTrue(app.buttons["reading-style-picker"].label.contains("Editorial"))
        screenshot("Dark reading settings")
        app.buttons["Done"].tap()
        selectFolders()
        tap(app.buttons["folder-Reading Project"])
        tapFile("Welcome.md")
        XCTAssertTrue(app.webViews.staticTexts["A place for your project files"].waitForExistence(timeout: documentTimeout))
        screenshot("Dark reader")
    }

    private func sample() {
        app.launch()
        selectFolders()
        tap(app.buttons["folder-Reading Project"])
        XCTAssertTrue(app.navigationBars["Reading Project"].waitForExistence(timeout: 10))
    }

    private func selectFolders() {
        let project = app.buttons["folder-Reading Project"]
        if !project.exists || !project.isHittable {
            if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        }
    }

    private func relaunchSample() { app.terminate(); sample() }

    private func file(_ path: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "file:\(path)").firstMatch
    }

    private func tap(_ element: XCUIElement) {
        reveal(element)
        element.tap()
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<8 {
            let list = app.collectionViews.firstMatch
            let viewport = list.exists ? list.frame.intersection(app.frame) : app.frame
            // A partially visible row can be hittable while its tap point is offscreen.
            if element.exists && element.isHittable && viewport.contains(element.frame) { break }
            if element.exists && element.frame.minY < viewport.minY { app.swipeDown() }
            else { app.swipeUp() }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 5))
    }

    private func tapFile(_ path: String) { tap(file(path)) }

    private func notes() {
        tapFile("Notes")
        tapFile("Notes/Field Notes.md")
    }

    private func editDocument() {
        XCTAssertTrue(app.webViews.staticTexts["Along the shore"].waitForExistence(timeout: documentTimeout))
        app.buttons["Document Actions"].tap()
        let edit = app.buttons["Edit Document"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
    }

    private func preview(containing text: String) -> XCUIElement {
        app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
