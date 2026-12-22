import ComposableArchitecture
import CoreGraphics
@testable import ElapseRecorder
import Foundation
import XCTest

final class ViewerFeatureLibraryTests: XCTestCase {
    @MainActor
    func testOnlySelectedAppResponseEndsSessionLoading() async {
        var state = ViewerFeature.State()
        state.selectedBundleIdentifier = "previous"
        state.sessions = [.init(id: UUID(), bundleIdentifier: "previous", displayName: "Previous", startedAt: .distantPast,
                                endedAt: nil, windowCount: 1, screenshotCount: 1)]
        state.selectedSessionID = state.sessions[0].id
        state.isLoading = true
        let results = AsyncStream<[CaptureSessionSummary]>.makeStream()
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.sessions = { _ in
                for await sessions in results.stream { return sessions }
                return []
            }
        }
        await store.send(.appSelected("current")) {
            $0.selectedBundleIdentifier = "current"
            $0.selectedSessionID = nil
            $0.isLoading = false
            $0.sessions = []
            $0.isLoadingSessions = true
        }
        await store.send(.appsLoaded([]))
        await store.send(.sessionsLoaded(bundleIdentifier: "previous", sessions: state.sessions, refreshing: nil))
        await store.send(.sessionsFailed(bundleIdentifier: "previous", message: "Stale error"))
        results.continuation.yield([])
        results.continuation.finish()
        await store.receive(.sessionsLoaded(bundleIdentifier: "current", sessions: [], refreshing: nil)) {
            $0.isLoadingSessions = false
        }
    }

    @MainActor
    func testDeselectingCancelsSessionLoadAndFailureClearsPlaceholder() async {
        let failure = CocoaError(.fileReadNoPermission)
        let store = TestStore(initialState: ViewerFeature.State()) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.sessions = { id in
                if id == "slow" { try await Task.sleep(for: .seconds(30)) }
                throw failure
            }
        }
        await store.send(.appSelected("slow")) {
            $0.selectedBundleIdentifier = "slow"
            $0.isLoadingSessions = true
        }
        await store.send(.appSelected(nil)) {
            $0.selectedBundleIdentifier = nil
            $0.isLoadingSessions = false
        }
        await store.finish()
        await store.send(.appSelected("unreadable")) {
            $0.selectedBundleIdentifier = "unreadable"
            $0.isLoadingSessions = true
        }
        await store.receive(.sessionsFailed(bundleIdentifier: "unreadable", message: failure.localizedDescription)) {
            $0.isLoadingSessions = false
            $0.errorMessage = failure.localizedDescription
        }
    }

    @MainActor
    func testCaptureScreenshotUpdatesVisibleStateIncrementally() async {
        let bundleIdentifier = "com.example.ArtApp"
        let sessionID = UUID()
        let windowID = UUID()
        let segmentID = UUID()
        let startedAt = Date(timeIntervalSince1970: 100)
        let previousCapture = Date(timeIntervalSince1970: 110)
        let capturedAt = Date(timeIntervalSince1970: 112)
        let record = ScreenshotRecord(
            id: UUID(),
            windowID: windowID,
            sessionID: sessionID,
            capturedAt: capturedAt,
            fileURL: URL(filePath: "/tmp/frame.heic"),
            fileSizeBytes: 5
        )

        var state = ViewerFeature.State()
        state.apps = [
            AppCaptureSummary(
                bundleIdentifier: bundleIdentifier,
                displayName: "Art App",
                sessionCount: 1,
                screenshotCount: 10,
                lastCapturedAt: previousCapture,
                sizeBytes: 100,
                totalActiveDuration: 10
            ),
        ]
        state.sessions = [
            CaptureSessionSummary(
                id: sessionID,
                bundleIdentifier: bundleIdentifier,
                displayName: "Art App",
                startedAt: startedAt,
                endedAt: nil,
                windowCount: 1,
                screenshotCount: 10,
                sizeBytes: 100
            ),
        ]
        state.windows = [
            WindowCaptureSummary(
                id: windowID,
                displayNumber: 1,
                label: "Canvas",
                firstSeenAt: startedAt,
                lastSeenAt: previousCapture,
                screenshotCount: 10
            ),
        ]
        state.selectedBundleIdentifier = bundleIdentifier
        state.selectedSessionID = sessionID
        state.selectedWindowID = windowID
        state.sessionTimeline = SessionTimeline(
            sessionID: sessionID,
            startedAt: startedAt,
            endedAt: nil,
            lanes: [
                WindowLane(
                    windowID: windowID,
                    displayNumber: 1,
                    systemWindowID: 1,
                    bornAt: startedAt,
                    diedAt: previousCapture,
                    segments: [
                        WindowTitleSegment(
                            id: segmentID,
                            title: "Canvas",
                            startedAt: startedAt,
                            endedAt: Date(timeIntervalSince1970: 200),
                            screenshotCount: 10
                        ),
                    ],
                    screenshotCount: 10
                ),
            ],
            unavailableSpans: []
        )

        let store = TestStore(initialState: state) {
            ViewerFeature()
        }

        await store.send(.captureScreenshotRecorded(record, bundleIdentifier: bundleIdentifier)) {
            $0.apps[0].screenshotCount = 11
            $0.apps[0].lastCapturedAt = capturedAt
            $0.apps[0].sizeBytes = 105
            $0.apps[0].totalActiveDuration = 12
            $0.sessions[0].screenshotCount = 11
            $0.sessions[0].sizeBytes = 105
            $0.windows[0].screenshotCount = 11
            $0.windowTimelineEntries = [.screenshot(record)]
            $0.sessionTimeline?.lanes[0].diedAt = capturedAt
            $0.sessionTimeline?.lanes[0].segments[0].screenshotCount = 11
            $0.sessionTimeline?.lanes[0].screenshotCount = 11
        }
    }

    @MainActor
    func testSingleTitlePopulatesGalleryWithoutReplacingTimelineOrOverridingClearedScope() async throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000601"))
        let windowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000602"))
        let window = WindowCaptureSummary(
            id: windowID,
            displayNumber: 1,
            label: "Canvas",
            firstSeenAt: Date(timeIntervalSince1970: 100),
            lastSeenAt: Date(timeIntervalSince1970: 200),
            screenshotCount: 1
        )
        let timeline = SessionTimeline(
            sessionID: sessionID,
            startedAt: Date(timeIntervalSince1970: 100),
            endedAt: nil,
            lanes: [
                WindowLane(
                    windowID: windowID,
                    displayNumber: 1,
                    systemWindowID: 5,
                    bornAt: Date(timeIntervalSince1970: 100),
                    diedAt: Date(timeIntervalSince1970: 200),
                    segments: [
                        WindowTitleSegment(
                            id: windowID,
                            title: "Canvas",
                            startedAt: Date(timeIntervalSince1970: 100),
                            endedAt: Date(timeIntervalSince1970: 200),
                            screenshotCount: 1
                        ),
                    ],
                    screenshotCount: 1
                ),
            ],
            unavailableSpans: []
        )
        var state = ViewerFeature.State()
        state.selectedBundleIdentifier = "com.example.ArtApp"

        let store = TestStore(initialState: state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient.windows = { _ in [window] }
            $0.persistenceClient.sessionTimeline = { _ in timeline }
            $0.persistenceClient.framePage = { query, _, _ in
                XCTAssertEqual(query.scope, .window(sessionID: sessionID, windowID: windowID))
                XCTAssertNil(query.capturedAt)
                return FramePage(frames: [], nextCursor: nil, totalCount: 1)
            }
        }
        store.exhaustivity = .off
        await store.send(.sessionListSelectionChanged(.session(id: sessionID))).finish()
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.windows, [window])
        XCTAssertEqual(store.state.frameTotalCount, 1)
        XCTAssertEqual(store.state.windowPickerSelection, .window(id: windowID))
        XCTAssertEqual(store.state.sessionTimeline, timeline)

        await store.send(.windowPickerSelectionChanged(nil))
        await store.send(.sessionTimelineLoaded(timeline))
        XCTAssertEqual(store.state.sessionTimeline, timeline)
        XCTAssertNil(store.state.frameQuery)
    }

    @MainActor
    func testSessionGalleryCombinesWindowFramesAndPreservesExplicitExportScope() async {
        let app = "art"
        let session = UUID()
        let query = FrameQuery(scope: .session(id: session))
        let windows = [UUID(), UUID()]
        let start = Date(timeIntervalSince1970: 100)
        let frames = (0 ..< 3).map { index in
            ScreenshotRecord(id: UUID(), windowID: windows[index % 2], sessionID: session,
                             capturedAt: start.addingTimeInterval(Double(index)),
                             fileURL: URL(filePath: "/tmp/\(index).png"), fileSizeBytes: 1)
        }
        let lanes = windows.enumerated().map { index, window in
            WindowLane(windowID: window, displayNumber: index + 1, systemWindowID: index,
                       bornAt: start, diedAt: frames[1].capturedAt, segments: [], screenshotCount: 1)
        }
        var state = ViewerFeature.State()
        state.selectedBundleIdentifier = app
        state.selectedSessionID = session
        state.sessions = [.init(id: session, bundleIdentifier: app, displayName: app, startedAt: start,
                                endedAt: nil, windowCount: 2, screenshotCount: 2)]
        state.apps = [.init(bundleIdentifier: app, displayName: app, sessionCount: 1, screenshotCount: 2, lastCapturedAt: frames[1].capturedAt)]
        state.windows = lanes.map { .init(id: $0.windowID, displayNumber: $0.displayNumber, label: nil, firstSeenAt: start,
                                          lastSeenAt: $0.diedAt, screenshotCount: 1) }
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.framePage = { requested, _, _ in
                XCTAssertEqual(requested, query)
                return FramePage(frames: Array(frames.prefix(2)), nextCursor: nil, totalCount: 2)
            }
            $0.persistenceClient.framesByID = { ids in frames.filter { ids.contains($0.id) } }
        }
        store.exhaustivity = .off
        let timeline = SessionTimeline(sessionID: session, startedAt: start, endedAt: nil, lanes: lanes, unavailableSpans: [])
        await store.send(.sessionTimelineLoaded(timeline))
        XCTAssertNil(store.state.frameQuery)
        await store.send(.windowPickerSelectionChanged(.session))
        await store.receive(\.framePageLoaded)
        XCTAssertEqual(store.state.sessionTimeline, timeline)
        await store.send(.captureScreenshotRecorded(frames[2], bundleIdentifier: app))
        XCTAssertEqual(store.state.windowTimelineEntries.map(\.id), frames.map(\.id))
        XCTAssertEqual(store.state.frameTotalCount, 3)
        XCTAssertEqual(store.state.exportSelection, .query(query))
        await store.send(.screenshotSelectionChanged([frames[1].id]))
        XCTAssertEqual(store.state.exportSelection, .query(query))
        await store.send(.screenshotSelectionChanged([frames[2].id, frames[0].id]))
        await store.receive(\.cadenceLoaded)
        XCTAssertEqual(store.state.exportSelection, .ids([frames[0].id, frames[2].id]))
        await store.send(.windowPickerSelectionChanged(nil))
        XCTAssertEqual(store.state.sessionTimeline?.lanes[0].screenshotCount, 2)
        XCTAssertNil(store.state.exportSelection)
        XCTAssertTrue(store.state.selectedScreenshotIDs.isEmpty)
    }

    @MainActor
    func testLiveFrameUpdatesPagedCountAndLaterPageDoesNotDuplicate() async throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000680"))
        let windowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000681"))
        let existing = try ScreenshotRecord(
            id: XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000682")),
            windowID: windowID,
            sessionID: sessionID,
            capturedAt: Date(timeIntervalSince1970: 1),
            fileURL: URL(filePath: "/tmp/existing.heic"),
            fileSizeBytes: 10
        )
        let live = try ScreenshotRecord(
            id: XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000683")),
            windowID: windowID,
            sessionID: sessionID,
            capturedAt: Date(timeIntervalSince1970: 2),
            fileURL: URL(filePath: "/tmp/live.heic"),
            fileSizeBytes: 10
        )
        let query = FrameQuery(scope: .window(sessionID: sessionID, windowID: windowID))
        var state = ViewerFeature.State()
        state.selectedBundleIdentifier = "com.example.App"
        state.selectedSessionID = sessionID
        state.sessions = [CaptureSessionSummary(
            id: sessionID,
            bundleIdentifier: "com.example.App",
            displayName: "App",
            startedAt: Date(timeIntervalSince1970: 0),
            endedAt: nil,
            windowCount: 1,
            screenshotCount: 1
        )]
        state.windows = [WindowCaptureSummary(
            id: windowID,
            displayNumber: 1,
            label: nil,
            firstSeenAt: Date(timeIntervalSince1970: 0),
            lastSeenAt: Date(timeIntervalSince1970: 1),
            screenshotCount: 1
        )]
        state.selectedWindowID = windowID
        state.frameQuery = query
        state.apps = [.init(bundleIdentifier: "com.example.App", displayName: "App", sessionCount: 1, screenshotCount: 1, lastCapturedAt: existing.capturedAt)]
        state.windowTimelineEntries = [.screenshot(existing)]
        state.frameTotalCount = 1

        let store = TestStore(initialState: state) { ViewerFeature() }
        store.exhaustivity = .off
        await store.send(.captureScreenshotRecorded(live, bundleIdentifier: "com.example.App"))
        XCTAssertEqual(store.state.frameTotalCount, 2)
        XCTAssertEqual(store.state.windowTimelineEntries.map(\.id), [existing.id, live.id])

        await store.send(.framePageLoaded(
            query: query,
            page: FramePage(frames: [live], nextCursor: nil),
            position: .after(FrameCursor(frame: existing))
        ))
        XCTAssertEqual(store.state.windowTimelineEntries.map(\.id), [existing.id, live.id])
    }

    @MainActor
    func testOldSessionAndWindowResponsesCannotReplaceANewSelection() async {
        let current = UUID()
        let previous = UUID()
        var state = ViewerFeature.State()
        state.selectedBundleIdentifier = "current"
        state.selectedSessionID = current
        state.selectedWindowID = UUID()
        state.sessions = [.init(id: current, bundleIdentifier: "current", displayName: "Current", startedAt: .distantPast,
                                endedAt: nil, windowCount: 1, screenshotCount: 10)]
        state.isLoading = true
        let store = TestStore(initialState: state) { ViewerFeature() }
        await store.send(.sessionsLoaded(bundleIdentifier: "previous", sessions: [], refreshing: previous))
        await store.send(.windowsLoaded(sessionID: previous, windows: []))
        await store.send(.sessionTimelineLoaded(.init(sessionID: previous, startedAt: .distantPast, endedAt: nil, lanes: [], unavailableSpans: [])))
        await store.send(.framePageFailed(query: .init(scope: .session(id: previous)), message: "Previous session failed"))
        XCTAssertEqual(store.state.selectedSessionID, current)
        XCTAssertEqual(store.state.selectedWindowID, state.selectedWindowID)
        XCTAssertTrue(store.state.isLoading)
    }

    @MainActor
    func testLatestSkipsUnloadedPagesAndBackfillsChronologicallyWithoutChangingExportScope() async {
        let app = "editor"
        let session = UUID()
        let window = UUID()
        let query = FrameQuery(scope: .app(bundleIdentifier: app))
        let frames = (0 ..< 6).map { index in
            ScreenshotRecord(id: UUID(), windowID: window, sessionID: session, capturedAt: Date(timeIntervalSince1970: Double(index)),
                             fileURL: URL(filePath: "/tmp/\(index).png"), fileSizeBytes: 2)
        }
        var state = ViewerFeature.State()
        state.selectedBundleIdentifier = app
        state.apps = [.init(bundleIdentifier: app, displayName: app, sessionCount: 1, screenshotCount: 5, lastCapturedAt: frames[4].capturedAt)]
        state.sessions = [.init(id: session, bundleIdentifier: app, displayName: app, startedAt: frames[0].capturedAt,
                                endedAt: nil, windowCount: 1, screenshotCount: 5)]
        state.isShowingFlatGallery = true
        state.frameQuery = query
        state.cadenceSelection = .query(query)
        state.apply(.init(frames: Array(frames.prefix(2)), nextCursor: .init(frame: frames[1]), totalCount: 5, averageInterval: 1), at: .first)
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.framePage = { requested, position, _ in
                XCTAssertEqual(requested, query)
                switch position {
                case .latest:
                    return FramePage(frames: Array(frames.suffix(2)), nextCursor: .init(frame: frames[4]), totalCount: 6, averageInterval: 1)
                case let .before(cursor):
                    XCTAssertEqual(cursor.id, frames[4].id)
                    return FramePage(frames: Array(frames.prefix(4)), nextCursor: nil)
                default:
                    XCTFail("Jumping to the latest capture must not read all intermediate pages")
                    return .empty
                }
            }
        }
        store.exhaustivity = .off
        await store.send(.captureScreenshotRecorded(frames[5], bundleIdentifier: app))
        XCTAssertEqual(store.state.flatTimelineEntries.map(\.id), frames.prefix(2).map(\.id))
        XCTAssertEqual(store.state.frameTotalCount, 6)
        await store.send(.jumpToLatestRequested)
        await store.receive(\.framePageLoaded)
        XCTAssertEqual(store.state.flatTimelineEntries.map(\.id), frames.suffix(2).map(\.id))
        XCTAssertEqual(store.state.jumpToLatestTrigger, 1)
        await store.send(.loadMoreFramesRequested)
        await store.receive(\.framePageLoaded)
        XCTAssertEqual(store.state.flatTimelineEntries.map(\.id), frames.map(\.id))
        XCTAssertEqual(store.state.frameTotalCount, 6)
        XCTAssertEqual(store.state.averageScreenshotInterval, 1)
        XCTAssertEqual(store.state.frameQuery, query)
        XCTAssertNil(store.state.nextFramePage)
    }

    @MainActor
    func testCompactionChangesMediaWithoutResettingPageOrSelection() async {
        let handle = RecordingSessionHandle(sessionID: UUID(), bundleIdentifier: "editor", processIdentifier: 1, generation: 1)
        let query = FrameQuery(scope: .app(bundleIdentifier: handle.bundleIdentifier))
        let frame = ScreenshotRecord(id: UUID(), windowID: UUID(), sessionID: handle.sessionID, capturedAt: .distantPast,
                                     fileURL: URL(filePath: "/tmp/frame.heic"), fileSizeBytes: 20)
        let committed = ScreenshotRecord(id: frame.id, windowID: frame.windowID, sessionID: frame.sessionID, capturedAt: frame.capturedAt,
                                         fileURL: frame.fileURL, fileSizeBytes: 6, videoURL: URL(filePath: "/tmp/segment.mov"),
                                         videoFrameIndex: 2, videoPTSValue: 2, videoPTSTimescale: 30)
        var state = ViewerFeature.State()
        state.selectedBundleIdentifier = handle.bundleIdentifier
        state.isShowingFlatGallery = true
        state.frameQuery = query
        state.frameTotalCount = 40000
        state.nextFramePage = .before(.init(frame: frame))
        state.flatTimelineEntries = [.screenshot(frame)]
        state.selectedScreenshotIDs = [frame.id]
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.sessions = { _ in [] }
            $0.persistenceClient.framesByID = { _ in [committed] }
        }
        store.exhaustivity = .off
        await store.send(.segmentCommitted(handle: handle, frameIDs: [frame.id])).finish()
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.flatTimelineEntries, [.screenshot(committed)])
        XCTAssertEqual(store.state.frameTotalCount, 40000)
        XCTAssertEqual(store.state.nextFramePage, state.nextFramePage)
        XCTAssertEqual(store.state.selectedScreenshotIDs, [frame.id])
    }

    @MainActor
    func testDismissingPendingQuickLookKeepsSelectionWithoutReopeningPreview() async {
        let frame = ScreenshotRecord(id: UUID(), windowID: UUID(), sessionID: UUID(), capturedAt: .distantPast,
                                     fileURL: URL(filePath: "/tmp/frame.heic"), fileSizeBytes: 6,
                                     videoURL: URL(filePath: "/tmp/segment.mov"), videoPTSValue: 2, videoPTSTimescale: 30)
        let started = expectation(description: "Extracting the preview")
        let extraction = AsyncStream<Void>.makeStream()
        let store = TestStore(initialState: ViewerFeature.State()) { ViewerFeature() } withDependencies: {
            $0.videoFrameExtractorClient.temporaryImageFileAtTime = { _, _ in
                started.fulfill()
                for await _ in extraction.stream {}
                return QuickLookImage()
            }
        }
        await store.send(.quickLookRequested(frame)) { $0.selectedScreenshotIDs = [frame.id] }
        await fulfillment(of: [started], timeout: 1)
        await store.send(.quickLookURLChanged(nil))
        extraction.continuation.finish()
        await store.finish()
        XCTAssertNil(store.state.quickLookURL)
        XCTAssertEqual(store.state.selectedScreenshotIDs, [frame.id])
    }

    @MainActor
    func testClearingSelectionRestoresFullScopeCadenceAndDismissesOnlyExtractedImages() async {
        let frameID = UUID()
        let otherID = UUID()
        let query = FrameQuery(scope: .app(bundleIdentifier: "paint"))
        var state = ViewerFeature.State()
        state.selectedScreenshotIDs = [frameID, otherID]
        state.cadenceSelection = .ids([frameID, otherID])
        state.frameQuery = query
        state.averageScreenshotInterval = 10
        state.scopeAverageInterval = 2.5
        let store = TestStore(initialState: state) { ViewerFeature() }
        await store.send(.screenshotSelectionChanged([otherID])) {
            $0.selectedScreenshotIDs = [otherID]
            $0.cadenceSelection = .query(query)
            $0.averageScreenshotInterval = 2.5
        }
        let preview = QuickLookImage()
        await store.send(.previewReady(frameID: frameID, image: preview))
        await store.send(.previewReady(frameID: otherID, image: preview)) {
            $0.extractedPreview = preview
            $0.quickLookURL = preview.url
        }
        await store.send(.quickLookURLChanged(nil)) {
            $0.quickLookURL = nil
            $0.extractedPreview = nil
        }
        XCTAssertNil(store.state.extractedPreview)
    }

    @MainActor
    func testDeselectingSessionClearsBothColumnsAndIgnoresLateFrames() async throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000604"))
        let windowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000605"))
        let windowScreenshot = try ScreenshotRecord(
            id: XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000607")),
            windowID: windowID,
            sessionID: sessionID,
            capturedAt: Date(timeIntervalSince1970: 175),
            fileURL: URL(filePath: "/tmp/window.heic"),
            fileSizeBytes: 2048
        )
        var state = ViewerFeature.State()
        state.selectedSessionID = sessionID

        let store = TestStore(initialState: state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient.framePage = { query, _, _ in
                XCTAssertEqual(query, FrameQuery(scope: .window(sessionID: sessionID, windowID: windowID)))
                return FramePage(frames: [windowScreenshot], nextCursor: nil, totalCount: 1)
            }
        }
        store.exhaustivity = .off

        await store.send(.windowPickerSelectionChanged(.window(id: windowID)))
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.windowTimelineEntries, [.screenshot(windowScreenshot)])
        XCTAssertEqual(store.state.frameTotalCount, 1)
        let query = try XCTUnwrap(store.state.frameQuery)
        await store.send(.sessionTimelineLoaded(.init(sessionID: sessionID, startedAt: .distantPast, endedAt: nil, lanes: [], unavailableSpans: [])))
        await store.send(.screenshotSelectionChanged([windowScreenshot.id]))
        await store.send(.sessionListSelectionChanged(nil))
        await store.send(.framePageLoaded(query: query, page: .init(frames: [windowScreenshot], nextCursor: nil), position: .first))
        XCTAssertNil(store.state.sessionTimeline)
        XCTAssertNil(store.state.windowPickerSelection)
        XCTAssertTrue(store.state.windowTimelineEntries.isEmpty)
        XCTAssertTrue(store.state.selectedScreenshotIDs.isEmpty)
        XCTAssertNil(store.state.exportSelection)
    }

    @MainActor
    func testSelectingWindowSegmentFiltersGridToSegmentRange() async throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000620"))
        let windowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000621"))
        let inRange = try ScreenshotRecord(
            id: XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000622")),
            windowID: windowID,
            sessionID: sessionID,
            capturedAt: Date(timeIntervalSince1970: 160),
            fileURL: URL(filePath: "/tmp/in.heic"),
            fileSizeBytes: 10
        )
        let outOfRange = try ScreenshotRecord(
            id: XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000623")),
            windowID: windowID,
            sessionID: sessionID,
            capturedAt: Date(timeIntervalSince1970: 260),
            fileURL: URL(filePath: "/tmp/out.heic"),
            fileSizeBytes: 10
        )
        let segment = try WindowTitleSegment(
            id: XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000624")),
            title: "Untitled",
            startedAt: Date(timeIntervalSince1970: 150),
            endedAt: Date(timeIntervalSince1970: 200),
            screenshotCount: 1
        )
        var state = ViewerFeature.State()
        state.selectedSessionID = sessionID

        let store = TestStore(initialState: state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient.framePage = { query, _, _ in
                XCTAssertEqual(query.scope, .window(sessionID: sessionID, windowID: windowID))
                if let range = query.capturedAt {
                    XCTAssertEqual(range, segment.startedAt ... segment.endedAt)
                    return FramePage(frames: [inRange], nextCursor: nil, totalCount: 1)
                }
                return FramePage(frames: [inRange, outOfRange], nextCursor: nil, totalCount: 2)
            }
        }
        store.exhaustivity = .off

        let lane = WindowLane(windowID: windowID, displayNumber: 1, systemWindowID: 1,
                              bornAt: segment.startedAt, diedAt: outOfRange.capturedAt,
                              segments: [segment, .init(id: UUID(), title: "Updated", startedAt: segment.endedAt,
                                                        endedAt: outOfRange.capturedAt, screenshotCount: 1)], screenshotCount: 2)
        await store.send(.sessionTimelineLoaded(.init(sessionID: sessionID, startedAt: segment.startedAt, endedAt: nil,
                                                      lanes: [lane], unavailableSpans: [])))
        XCTAssertNil(store.state.frameQuery)
        await store.send(.windowSegmentSelected(windowID: windowID, segment: segment))
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.windowTimelineEntries, [.screenshot(inRange)])
        XCTAssertEqual(store.state.sessionTimeline?.lanes, [lane])
        await store.send(.screenshotSelectionChanged([inRange.id]))
        await store.send(.windowSegmentSelected(windowID: windowID, segment: segment))
        XCTAssertEqual(store.state.selectedScreenshotIDs, [inRange.id])

        await store.send(.windowPickerSelectionChanged(.window(id: windowID)))
        await store.skipReceivedActions()
        XCTAssertNil(store.state.selectedSegment)
        XCTAssertTrue(store.state.selectedScreenshotIDs.isEmpty)
        XCTAssertEqual(store.state.sessionTimeline?.lanes, [lane])
        XCTAssertEqual(store.state.windowTimelineEntries, [.screenshot(inRange), .screenshot(outOfRange)])
    }

    @MainActor
    func testWindowPickerSelectingCurrentItemDoesNotReloadScreenshots() async throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000608"))
        let windowID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000609"))
        var state = ViewerFeature.State()
        state.selectedSessionID = sessionID
        state.selectedWindowID = windowID

        state.frameQuery = FrameQuery(scope: .window(sessionID: sessionID, windowID: windowID))
        state.selectedScreenshotIDs = [UUID()]
        let store = TestStore(initialState: state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient.framePage = { _, _, _ in
                XCTFail("Re-selecting or clearing the current scope must not fetch a page")
                return .empty
            }
        }

        await store.send(.windowPickerSelectionChanged(.window(id: windowID)))
        XCTAssertEqual(store.state.selectedScreenshotIDs, state.selectedScreenshotIDs)
        await store.send(.windowPickerSelectionChanged(nil)) {
            $0.selectedWindowID = nil
            $0.selectedScreenshotIDs = []
            $0.frameQuery = nil
        }
        await store.send(.windowPickerSelectionChanged(nil))
    }
}
