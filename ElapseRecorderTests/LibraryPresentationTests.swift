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

    func testTabAndShiftTabKeepBothListsReachableAndSkipHiddenDetailPages() {
        var viewer = ViewerFeature.State()
        let presentation = LibraryPresentation()
        let session = CaptureSessionSummary(id: UUID(), bundleIdentifier: "paint", displayName: "Paint", startedAt: .distantPast,
                                            endedAt: nil, windowCount: 1, screenshotCount: 1)
        let frame = ScreenshotRecord(
            id: UUID(), windowID: UUID(), sessionID: session.id, capturedAt: .distantPast,
            fileURL: URL(filePath: "/tmp/preview.png"), fileSizeBytes: 1
        )
        func check(_ from: LibraryPresentation.Column, _ to: LibraryPresentation.Column, backwards: Bool = false) {
            presentation.focusedColumn = from
            XCTAssertTrue(presentation.moveFocus(in: viewer, backwards: backwards))
            XCTAssertEqual(presentation.focusRequest, to)
            presentation.focusedColumn = to
            XCTAssertNil(presentation.focusRequest)
        }
        XCTAssertFalse(presentation.moveFocus(in: viewer))
        viewer.sessions = [session]
        check(.apps, .sessions)
        check(.sessions, .apps)
        XCTAssertFalse(presentation.focusDetail(in: viewer))
        viewer.detail = .timeline(sessionID: session.id)
        // The session action is available even before the timeline finishes loading.
        check(.sessions, .timeline)
        check(.timeline, .sessions, backwards: true)
        viewer.sessions[0].screenshotCount = 0
        check(.sessions, .apps)
        viewer.sessionTimeline = SessionTimeline(
            sessionID: session.id, startedAt: .distantPast, endedAt: nil,
            lanes: [.init(windowID: frame.windowID, displayNumber: 1, systemWindowID: 1, bornAt: .distantPast,
                          diedAt: .distantPast, segments: [], screenshotCount: 1)], unavailableSpans: []
        )
        check(.sessions, .timeline)
        check(.timeline, .apps)
        check(.apps, .timeline, backwards: true)
        check(.timeline, .sessions, backwards: true)
        viewer.sessions[0] = session
        viewer.detail = .screenshots(.init(scope: .session(id: session.id)))
        check(.sessions, .apps)
        viewer.galleryEntries = [.screenshot(frame)]
        check(.apps, .sessions)
        check(.sessions, .screenshots)
        check(.screenshots, .apps)
        check(.apps, .screenshots, backwards: true)
        check(.screenshots, .sessions, backwards: true)
        check(.sessions, .apps, backwards: true)
    }

    func testRestoringOnAnotherScreenKeepsTheWholeWindowReachable() {
        let screen = CGRect(x: -1080, y: 45, width: 1080, height: 605)
        let oversized = CGRect(x: 800, y: 50, width: 1930, height: 850)
        XCTAssertEqual(LibraryLayout.fittedFrame(oversized, in: screen), screen)
        let saved = CGRect(x: -1040, y: 55, width: 970, height: 540)
        XCTAssertEqual(LibraryLayout.fittedFrame(saved, in: screen), saved)
        let twoColumns = CGRect(x: -860, y: 55, width: 860, height: 540)
        let restored = LibraryLayout.fittedFrame(twoColumns, in: screen)
        XCTAssertTrue(screen.contains(restored))
        XCTAssertGreaterThan(restored.width - LibraryLayout.sidebarWidth - LibraryLayout.sessionsWidth, 360)
        XCTAssertEqual(restored.height, twoColumns.height)
        let smallScreen = CGRect(x: 300, y: 30, width: 510, height: 420)
        XCTAssertEqual(LibraryLayout.fittedFrame(saved, in: smallScreen), smallScreen)
    }
}
