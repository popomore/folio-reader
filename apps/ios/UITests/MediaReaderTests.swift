import UIKit
import XCTest

@MainActor
final class MediaReaderTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchEnvironment["FOLIO_UI_TEST_LIBRARY"] = UUID().uuidString
        app.launch()
        if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        let project = app.buttons["folder-Reading Project"]
        XCTAssertTrue(project.waitForExistence(timeout: 10))
        project.tap()
        open("Media")
    }

    func testAudioStartsPausedAndOffersPlayAgainAtEnd() {
        open("Media/Silence.m4a")
        let play = checkPlayButton("Play Audio")
        play.tap()
        XCTAssertTrue(play.waitForNonExistence(timeout: 2))
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        XCTAssertTrue(play.isHittable)
    }

    func testVideoStartsPausedAndResetsAfterLeavingPlayback() {
        open("Media/Sample.mp4")
        let play = checkPlayButton("Play Video")
        play.tap()
        XCTAssertTrue(play.waitForNonExistence(timeout: 2))
        if UIDevice.current.userInterfaceIdiom == .phone {
            app.navigationBars.buttons["BackButton"].firstMatch.tap()
        } else {
            if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
            open("Media/Silence.m4a")
            _ = checkPlayButton("Play Audio")
            if app.buttons["Show Sidebar"].exists { app.buttons["Show Sidebar"].tap() }
        }
        open("Media/Sample.mp4")
        _ = checkPlayButton("Play Video")
    }

    private func open(_ path: String) {
        let entry = app.descendants(matching: .any).matching(identifier: "file:\(path)").firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10))
        entry.tap()
    }

    private func checkPlayButton(_ label: String) -> XCUIElement {
        let play = app.buttons["media-play"]
        XCTAssertTrue(play.waitForExistence(timeout: 10))
        XCTAssertEqual(play.label, label)
        XCTAssertTrue(play.isHittable)
        XCTAssertFalse(app.buttons["Pause"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "\(label) before playback"
        attachment.lifetime = .keepAlways
        add(attachment)
        return play
    }
}
