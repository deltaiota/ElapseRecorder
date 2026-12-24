@testable import ElapseRecorder
import Foundation
import SwiftUI
import XCTest

@MainActor
final class LibraryPresentationTests: XCTestCase {
    func testStaleDismissalCannotReenableTheWindowBehindAnotherDialog() {
        let presentation = LibraryPresentation()
        let storage = presentation.isPresented(.storage)
        let whitelist = presentation.isPresented(.whitelist)
        storage.wrappedValue = true
        whitelist.wrappedValue = true
        storage.wrappedValue = false
        XCTAssertTrue(presentation.isShowingDialog)
        XCTAssertTrue(whitelist.wrappedValue)
        XCTAssertFalse(storage.wrappedValue)
        whitelist.wrappedValue = false
        XCTAssertFalse(presentation.isShowingDialog)
    }

    func testColumnNavigationSkipsHiddenAndUnavailableListsInBothDirections() {
        let presentation = LibraryPresentation()
        let gallery: [LibraryPresentation.Column] = [.apps, .sessions, .screenshots]
        presentation.focusedColumn = .sessions
        XCTAssertTrue(presentation.moveFocus(backwards: false, among: gallery))
        XCTAssertEqual(presentation.focusRequest, .screenshots)
        presentation.focusedColumn = .screenshots
        XCTAssertTrue(presentation.moveFocus(backwards: false, among: gallery))
        XCTAssertEqual(presentation.focusRequest, .apps)
        presentation.focusedColumn = .apps
        XCTAssertTrue(presentation.moveFocus(backwards: true, among: [.apps, .sessions]))
        XCTAssertEqual(presentation.focusRequest, .sessions)
        XCTAssertFalse(presentation.moveFocus(backwards: false, among: [.apps]))
    }

    func testRestoringFromALargerMonitorLeavesBothWorkspaceColumnsUsable() {
        let available = CGSize(width: 1080, height: 605)
        let size = LibraryLayout.constrainedContentSize(
            CGSize(width: 1930, height: 850), minimum: LibraryLayout.expandedMinimumSize, available: available
        )
        XCTAssertEqual(size, available)
        let details = LibraryLayout.constrainedDetailWidth(1100, availableContentWidth: size.width)
        XCTAssertGreaterThanOrEqual(size.width - details - 1, LibraryLayout.compactMinimumSize.width)
        XCTAssertGreaterThanOrEqual(details - LibraryLayout.timelineMinimumWidth - 1, LibraryLayout.galleryMinimumWidth)
        XCTAssertLessThanOrEqual(LibraryLayout.expandedMinimumSize.width, 1080)
    }

    func testInvalidSizesDoNotMakeWindowOrTimelineUnreachable() {
        let minimum = LibraryLayout.compactMinimumSize
        let available = CGSize(width: 1280, height: 720)
        let size = LibraryLayout.constrainedContentSize(
            CGSize(width: CGFloat.nan, height: -5), minimum: minimum, available: available
        )
        XCTAssertEqual(size, minimum)
        XCTAssertEqual(LibraryLayout.constrainedTimelineWidth(.infinity), LibraryLayout.timelineDefaultWidth)
        XCTAssertEqual(LibraryLayout.constrainedTimelineWidth(80), LibraryLayout.timelineMinimumWidth)
        XCTAssertEqual(LibraryLayout.constrainedTimelineWidth(1500), LibraryLayout.timelineMaximumWidth)
    }
}
