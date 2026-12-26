import ComposableArchitecture
@testable import ElapseRecorder
import Foundation
import XCTest

@MainActor
final class ViewerFeatureScreenshotTests: XCTestCase {
    private let session = UUID()
    private let window = UUID()

    private func frame(_ index: Int, video: URL? = nil) -> ScreenshotRecord {
        ScreenshotRecord(id: UUID(), windowID: window, sessionID: session, capturedAt: Date(timeIntervalSince1970: Double(index)),
                         fileURL: URL(filePath: "/tmp/\(index).heic"), fileSizeBytes: 15,
                         videoURL: video, videoPTSValue: Int64(index * 1001), videoPTSTimescale: 30000)
    }

    private func gallery(_ records: [ScreenshotRecord]) -> ViewerFeature.State {
        var state = ViewerFeature.State()
        state.detail = .screenshots(.init(scope: .session(id: session)))
        state.cadenceSelection = state.frameQuery.map(FrameSelection.query)
        state.apply(.init(frames: records, nextCursor: nil, totalCount: records.count, averageInterval: 1), at: .first)
        return state
    }

    func testPreviewWalksPastGapsAcrossStorageFormatsWithoutChangingExplicitExport() async {
        let video = URL(filePath: "/tmp/preview.mov")
        let first = frame(1)
        let second = frame(2, video: video)
        let third = frame(3, video: video)
        let last = frame(4)
        let selected = [first.id, last.id]
        var state = gallery([first, second, third, last])
        let gap = CaptureUnavailableRecord(id: UUID(), sessionID: session, startedAt: first.capturedAt,
                                           endedAt: second.capturedAt, reason: .windowMinimized)
        state.galleryEntries.insert(.unavailable(gap), at: 1)
        state.selectedScreenshotIDs = Set(selected)
        state.cadenceSelection = .ids(selected)
        state.averageScreenshotInterval = 3
        XCTAssertEqual(state.galleryEntries.selection(from: second.id, through: first.id), [second.id, first.id])
        let images = [QuickLookImage(), QuickLookImage()]
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.videoFrameExtractorClient.temporaryImageFileAtTime = { asset, time in
                XCTAssertEqual(asset, video)
                XCTAssertEqual(time.timescale, 30000)
                XCTAssertTrue([2002, 3003].contains(time.value))
                return time.value == 2002 ? images[0] : images[1]
            }
        }
        await store.send(.quickLookRequested(first)) { $0.preview = .init(frameID: first.id, item: .file(first.fileURL)) }
        await store.send(.quickLookMoved(.previous))
        await store.send(.quickLookMoved(.next)) { $0.preview?.frameID = second.id }
        await store.receive(.previewReady(frameID: second.id, image: images[0])) { $0.preview?.item = .extracted(images[0]) }
        await store.send(.quickLookMoved(.next)) { $0.preview?.frameID = third.id }
        await store.receive(.previewReady(frameID: third.id, image: images[1])) { $0.preview?.item = .extracted(images[1]) }
        await store.send(.quickLookMoved(.next)) { $0.preview = .init(frameID: last.id, item: .file(last.fileURL)) }
        await store.send(.previewReady(frameID: second.id, image: images[0]))
        await store.send(.previewFailed(frameID: third.id, message: "Late decode failure"))
        await store.send(.quickLookMoved(.next))
        await store.send(.quickLookDismissed) { $0.preview = nil }
        XCTAssertEqual(store.state.exportSelection, .ids(selected))
        XCTAssertEqual(store.state.averageScreenshotInterval, 3)
        XCTAssertEqual(store.state.selectedScreenshotIDs, Set(selected))
    }

    func testPreviewLoadsNextAndPreviousPagesWithoutSelectingAnotherFrame() async {
        let first = frame(1)
        let second = frame(2)
        for step in [FrameStep.previous, .next] {
            let from = step == .previous ? second : first
            let destination = step == .previous ? first : second
            var state = gallery([from])
            state.selectedScreenshotIDs = [from.id]
            let cursor = FrameCursor(frame: from)
            let position: FramePagePosition = step == .previous ? .before(cursor) : .after(cursor)
            state.nextFramePage = position
            state.frameTotalCount = 2
            let page = FramePage(frames: [destination], nextCursor: nil)
            let query = FrameQuery(scope: .session(id: session))
            let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
                $0.persistenceClient.framePage = { requested, boundary, _ in
                    XCTAssertEqual(requested, query)
                    XCTAssertEqual(boundary, position)
                    return page
                }
            }
            await store.send(.quickLookRequested(from)) { $0.preview = .init(frameID: from.id, item: .file(from.fileURL)) }
            await store.send(.quickLookMoved(step)) {
                $0.isLoadingFrames = true
                $0.preview?.waitingForPage = step
            }
            await store.receive(.framePageLoaded(query: query, page: page, position: position)) {
                $0.galleryEntries = [.screenshot(first), .screenshot(second)]
                $0.isLoadingFrames = false
                $0.nextFramePage = nil
                $0.preview = .init(frameID: destination.id, item: .file(destination.fileURL))
            }
            await store.send(.quickLookDismissed) { $0.preview = nil }
            XCTAssertEqual(store.state.selectedScreenshotIDs, [from.id])
            XCTAssertEqual(store.state.exportSelection, .query(query))
        }
    }

    func testLoadedSelectionUpdatesCadenceWithTheCountAndIgnoresLateResults() async {
        let first = frame(1)
        var other = frame(2)
        other.windowID = UUID()
        let next = frame(5)
        let last = frame(11)
        let store = TestStore(initialState: gallery([first, other, next, last])) { ViewerFeature() }

        let pair = [first.id, next.id]
        await store.send(.screenshotSelectionChanged(Set(pair))) {
            $0.selectedScreenshotIDs = Set(pair)
            $0.cadenceSelection = .ids(pair)
            $0.averageScreenshotInterval = 4
        }
        let expanded = [first.id, next.id, last.id]
        await store.send(.screenshotSelectionChanged(Set(expanded))) {
            $0.selectedScreenshotIDs = Set(expanded)
            $0.cadenceSelection = .ids(expanded)
            $0.averageScreenshotInterval = 5
        }
        await store.send(.cadenceLoaded(selection: .ids(pair), average: 4))
        let smaller = [next.id, last.id]
        await store.send(.screenshotSelectionChanged(Set(smaller))) {
            $0.selectedScreenshotIDs = Set(smaller)
            $0.cadenceSelection = .ids(smaller)
            $0.averageScreenshotInterval = 6
        }
        let acrossWindows = [first.id, other.id]
        await store.send(.screenshotSelectionChanged(Set(acrossWindows))) {
            $0.selectedScreenshotIDs = Set(acrossWindows)
            $0.cadenceSelection = .ids(acrossWindows)
            $0.averageScreenshotInterval = nil
        }
        XCTAssertEqual(store.state.exportSelection, .ids(acrossWindows))
    }

    func testSelectAllFreezesUnloadedIDsAndKeepsHiddenRowsWhenToggling() async {
        let first = frame(1)
        let second = frame(2)
        let last = frame(4)
        let all = [first.id, second.id, last.id]
        var state = gallery([last])
        state.scopeAverageInterval = 1.5
        state.averageScreenshotInterval = 1.5
        state.frameTotalCount = 3
        state.nextFramePage = .before(FrameCursor(frame: last))
        let query = FrameQuery(scope: .session(id: session))
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.frameIDs = { requested in
                XCTAssertEqual(query, requested)
                return all
            }
            $0.persistenceClient.framesByID = { ids in
                XCTAssertEqual(ids, [first.id, second.id])
                return [first, second]
            }
        }
        await store.send(.selectAllScreenshots) { $0.isResolvingSelection = true }
        XCTAssertNil(store.state.exportSelection)
        await store.receive(.selectionResolved(query, all)) {
            $0.isResolvingSelection = false
            $0.selectedScreenshotIDs = Set(all)
            $0.cadenceSelection = .ids(all)
        }
        let remaining = [first.id, second.id]
        await store.send(.screenshotSelectionChanged(Set(remaining))) {
            $0.selectedScreenshotIDs = Set(remaining)
            $0.cadenceSelection = .ids(remaining)
        }
        await store.receive(.cadenceLoaded(selection: .ids(remaining), average: 1)) { $0.averageScreenshotInterval = 1 }
        XCTAssertEqual(store.state.exportSelection, .ids(remaining))
        await store.send(.screenshotSelectionChanged([])) {
            $0.selectedScreenshotIDs = []
            $0.cadenceSelection = .query(query)
            $0.averageScreenshotInterval = 1.5
        }
        XCTAssertEqual(store.state.exportSelection, .query(query))
    }

    func testFailedOffPageIntervalDoesNotLeaveThePreviousValueOrChangeExportScope() async {
        let first = frame(1)
        let last = frame(4)
        let hidden = UUID()
        var state = gallery([last])
        state.frameTotalCount = 3
        state.selectedScreenshotIDs = [first.id, hidden, last.id]
        state.cadenceSelection = .ids([first.id, hidden, last.id])
        let failure = CocoaError(.fileReadUnknown)
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.framesByID = { _ in throw failure }
        }
        let pair = [first.id, last.id]
        await store.send(.screenshotSelectionChanged(Set(pair))) {
            $0.selectedScreenshotIDs = Set(pair)
            $0.cadenceSelection = .ids(pair)
        }
        await store.receive(.cadenceLoaded(selection: .ids(pair), average: nil)) { $0.averageScreenshotInterval = nil }
        await store.receive(.loadingFailed(failure.localizedDescription)) { $0.errorMessage = failure.localizedDescription }
        XCTAssertEqual(store.state.exportSelection, .ids(pair))
    }

    func testTimelineAndGalleryCannotEndEachOthersLoadingState() async {
        let id = session
        var state = gallery([])
        state.isLoadingFrames = true
        let store = TestStore(initialState: state) { ViewerFeature() }
        let query = FrameQuery(scope: .session(id: id))
        await store.send(.timelineFailed(sessionID: id, message: "Unreadable timeline"))
        XCTAssertTrue(store.state.isLoadingFrames)
        await store.send(.framePageFailed(query: query, message: "Missing frame")) {
            $0.isLoadingFrames = false
            $0.errorMessage = "Missing frame"
        }

        var timeline = ViewerFeature.State()
        timeline.detail = .timeline(sessionID: id)
        timeline.isLoadingTimeline = true
        let loading = TestStore(initialState: timeline) { ViewerFeature() }
        await loading.send(.framePageFailed(query: query, message: "Late frame"))
        await loading.send(.timelineFailed(sessionID: UUID(), message: "Out of date"))
        await loading.send(.timelineFailed(sessionID: id, message: "Unreadable timeline")) {
            $0.isLoadingTimeline = false
            $0.errorMessage = "Unreadable timeline"
        }
        XCTAssertEqual(loading.state.selectedSessionID, id)
    }
}
