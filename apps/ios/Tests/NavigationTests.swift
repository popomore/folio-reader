import Foundation
import XCTest
@testable import Folio

@MainActor
final class NavigationTests: XCTestCase {
    func testRecentPeriodsFollowLocalMidnightAcrossDaylightSaving() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 0, minute: 5)))
        XCTAssertEqual(RecentPeriod(opened: now, now: now, calendar: calendar), .today)
        XCTAssertEqual(RecentPeriod(opened: now.addingTimeInterval(-600), now: now, calendar: calendar), .yesterday)
        XCTAssertEqual(RecentPeriod(opened: now.addingTimeInterval(-86400), now: now, calendar: calendar), .earlier)
    }

    func testBackThenExpansionPreservesTheVisibleDocumentAndItsHeading() {
        let folder = SavedFolder(id: UUID(), name: "Project", bookmark: Data())
        let root = LibraryRoute.folder(FolderLocation(folder: folder, path: ""))
        let first = FileSelection(folder: folder, path: "first.md", fragment: "详情")
        let second = FileSelection(folder: folder, path: "second.md")
        var navigation = LibraryNavigation(routes: [root])
        navigation.open(first, compact: true)
        navigation.open(second, compact: true)
        navigation.routes.removeLast()
        navigation.adapt(toCompact: false)
        XCTAssertEqual(navigation.selected, first)
        XCTAssertEqual(navigation.routes, [root])
        navigation.adapt(toCompact: true)
        XCTAssertEqual(navigation.routes.last, .file(first))
        XCTAssertEqual(navigation.selected?.fragment, "详情")
    }

    func testReturningToTheFolderClearsTheCompactDocumentSelection() {
        let folder = SavedFolder(id: UUID(), name: "Project", bookmark: Data())
        var navigation = LibraryNavigation(routes: [.folder(FolderLocation(folder: folder, path: ""))])
        navigation.open(FileSelection(folder: folder, path: "note.md"), compact: true)
        navigation.routes.removeLast()
        navigation.synchronizeCompactSelection()
        XCTAssertNil(navigation.selected)
        navigation.adapt(toCompact: false)
        XCTAssertNil(navigation.selected)
        navigation.adapt(toCompact: true)
        XCTAssertEqual(navigation.routes.count, 1)
    }

    func testSingleRootNavigationPreservesInboxAndRecentRoutesAcrossSizeChanges() {
        let folder = SavedFolder(id: UUID(), name: "Project", bookmark: Data())
        let first = FileSelection(folder: folder, path: "first.md", fragment: "chapter")
        var navigation = LibraryNavigation(routes: [.inbox])
        navigation.open(first, compact: true)
        XCTAssertEqual(navigation.routes, [.inbox, .file(first)])
        navigation.adapt(toCompact: false)
        XCTAssertEqual(navigation.routes, [.inbox])
        XCTAssertEqual(navigation.selected, first)
        navigation.routes = [.recent]
        navigation.adapt(toCompact: true)
        XCTAssertEqual(navigation.routes, [.recent, .file(first)])
        XCTAssertEqual(navigation.selected?.fragment, "chapter")
    }
}
