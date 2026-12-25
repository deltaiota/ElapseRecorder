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

    func testFocusFollowsTheVisiblePageWithoutFocusingTheListBehindIt() {
        var viewer = ViewerFeature.State()
        let presentation = LibraryPresentation()
        let session = CaptureSessionSummary(id: UUID(), bundleIdentifier: "paint", displayName: "Paint", startedAt: .distantPast,
                                            endedAt: nil, windowCount: 1, screenshotCount: 1)
        viewer.sessions = [session]
        presentation.focusedColumn = .apps
        XCTAssertTrue(presentation.moveFocus(in: viewer))
        XCTAssertEqual(presentation.focusRequest, .sessions)
        presentation.focusedColumn = .sessions
        XCTAssertTrue(presentation.moveFocus(in: viewer))
        XCTAssertEqual(presentation.focusRequest, .apps)
        presentation.focusedColumn = .apps

        viewer.frameQuery = FrameQuery(scope: .session(id: session.id))
        XCTAssertFalse(presentation.moveFocus(in: viewer))
        XCTAssertNil(presentation.focusRequest)
        let frame = ScreenshotRecord(
            id: UUID(), windowID: UUID(), sessionID: session.id, capturedAt: .distantPast,
            fileURL: URL(filePath: "/tmp/preview.png"), fileSizeBytes: 1
        )
        viewer.galleryEntries = [.screenshot(frame)]
        XCTAssertTrue(presentation.moveFocus(in: viewer))
        XCTAssertEqual(presentation.focusRequest, .screenshots)
        presentation.focusedColumn = .screenshots
        XCTAssertTrue(presentation.moveFocus(in: viewer))
        XCTAssertEqual(presentation.focusRequest, .apps)
    }

    func testRestoringOnAnotherScreenKeepsTheWholeWindowReachable() {
        let screen = CGRect(x: -1080, y: 45, width: 1080, height: 605)
        let oversized = CGRect(x: 800, y: 50, width: 1930, height: 850)
        XCTAssertEqual(LibraryLayout.fittedFrame(oversized, in: screen), screen)
        let saved = CGRect(x: -860, y: 55, width: 740, height: 540)
        XCTAssertEqual(LibraryLayout.fittedFrame(saved, in: screen), saved)
        let smallScreen = CGRect(x: 300, y: 30, width: 510, height: 420)
        XCTAssertEqual(LibraryLayout.fittedFrame(saved, in: smallScreen), smallScreen)
    }
}
