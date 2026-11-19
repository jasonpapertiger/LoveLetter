import XCTest
@testable import LoveLetter

/// Sharing the window's width: the email keeps 450pt plus margins; the list gives first, then the sidebar.
final class PaneLayoutTests: XCTestCase {
    func testWideWindowKeepsEverything() {
        let layout = PaneLayout.compute(width: 1440, sidebarWanted: true)
        XCTAssertFalse(layout.sidebarAutoHidden)
        XCTAssertEqual(layout.listWidth, PaneLayout.listMax)
        XCTAssertEqual(layout.readingMargin, PaneLayout.marginMax)
    }

    func testListNarrowsBeforeTheSidebarGoes() {
        let layout = PaneLayout.compute(width: 1050, sidebarWanted: true)
        XCTAssertFalse(layout.sidebarAutoHidden)
        XCTAssertLessThan(layout.listWidth, PaneLayout.listMax)
        XCTAssertGreaterThanOrEqual(layout.listWidth, PaneLayout.listMin)
        XCTAssertGreaterThanOrEqual(layout.paneWidth - 2 * layout.readingMargin, PaneLayout.readingMin - 0.5)
    }

    func testSidebarStepsAsideWhenThereIsNoRoomAndComesBack() {
        XCTAssertTrue(PaneLayout.compute(width: 900, sidebarWanted: true).sidebarAutoHidden)
        XCTAssertFalse(PaneLayout.compute(width: 1200, sidebarWanted: true).sidebarAutoHidden)
        XCTAssertFalse(PaneLayout.compute(width: 900, sidebarWanted: false).sidebarAutoHidden, "already hidden by you")
    }

    func testMinimumWindowStillFitsTheEmail() {
        let layout = PaneLayout.compute(width: PaneLayout.windowMin, sidebarWanted: true)
        XCTAssertTrue(layout.sidebarAutoHidden)
        XCTAssertEqual(layout.listWidth, PaneLayout.listMin)
        XCTAssertEqual(layout.readingMargin, PaneLayout.marginMin)
        XCTAssertEqual(layout.paneWidth - 2 * layout.readingMargin, PaneLayout.readingMin, accuracy: 0.5)
    }

    /// An open message's reveal clips only at its bottom: a header icon's hover square reaching above the message
    /// (or beside it) isn't cut off.
    func testCollapsibleClipsOnlyAtTheBottom() {
        let rect = CGRect(x: 0, y: 0, width: 400, height: 120)
        let clip = BottomClip(bleed: Theme.chromeIconBox).path(in: rect).boundingRect
        XCTAssertEqual(clip.maxY, rect.maxY, "the bottom edge is where the content ends")
        XCTAssertLessThanOrEqual(clip.minY, rect.minY - Theme.chromeIconBox / 2, "room above for a hover square")
        XCTAssertLessThan(clip.minX, rect.minX)
        XCTAssertGreaterThan(clip.maxX, rect.maxX)
    }
}
