import ComposableArchitecture
import CoreGraphics
@testable import ElapseRecorder
import Foundation
import XCTest

final class ViewerFeatureExportTests: XCTestCase {
    @MainActor
    private func library(_ frames: [ExportFrame]) -> (state: ViewerFeature.State, persistence: PersistenceClient) {
        let sessionID = UUID()
        let windowID = UUID()
        let query = FrameQuery(scope: .session(id: sessionID))
        let records = frames.map { frame in
            ScreenshotRecord(
                id: UUID(), windowID: windowID, sessionID: sessionID, capturedAt: frame.capturedAt,
                fileURL: frame.url, fileSizeBytes: 1, pixelWidth: frame.pixelWidth, pixelHeight: frame.pixelHeight,
                perceptualHash: frame.perceptualHash, videoURL: frame.videoURL, videoFrameIndex: frame.videoFrameIndex,
                videoPTSValue: frame.videoPTSValue, videoPTSTimescale: frame.videoPTSTimescale
            )
        }
        let frozen = FrameQuery(scope: query.scope, through: records.last.map(FrameCursor.init(frame:)))
        var state = ViewerFeature.State()
        state.selectedSessionID = sessionID
        state.frameQuery = query
        state.frameTotalCount = records.count
        var persistence = PersistenceClient.unimplemented
        persistence.frameQuerySnapshot = { requested in
            XCTAssertEqual(requested, query)
            return FrameQuerySnapshot(selection: .query(frozen), count: records.count)
        }
        persistence.framePage = { requested, _, _ in
            XCTAssertEqual(requested, frozen, "Subsequent passes must not incorporate newly recorded frames")
            return FramePage(frames: records, nextCursor: nil)
        }
        return (state, persistence)
    }

    @MainActor
    func testExportTimelapseChoosesDestinationEncodesAndReveals() async {
        let frames = [
            ExportFrame(url: URL(filePath: "/tmp/a.heic"), pixelWidth: 800, pixelHeight: 600),
            ExportFrame(url: URL(filePath: "/tmp/b.heic"), pixelWidth: 800, pixelHeight: 600),
        ]
        let destination = URL(filePath: "/tmp/out.mp4")
        let revealed = LockIsolated<URL?>(nil)
        let saved = LockIsolated<ExportPreset?>(nil)
        let startedAt = Date(timeIntervalSince1970: 1000)
        let options = ExportOptions(codec: .hevc, container: .mov, framesPerSecond: 35, interpolationFrames: 3,
                                    maxOutputDimension: 1440, timestampOverlay: true)
        // 2 source frames + 3 crossfades between them = 5 output frames.
        let totalFrames = 5
        let fixture = library(frames)
        let store = TestStore(initialState: fixture.state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient = fixture.persistence
            $0.date = .constant(startedAt)
            $0.exportPanelClient.present = { _, hashes, isSelection in
                XCTAssertEqual(hashes.count, frames.count)
                XCTAssertFalse(isSelection)
                return ExportSelection(destinationURL: destination, options: options)
            }
            $0.exportPanelClient.remember = { saved.setValue($0) }
            $0.timelapseExportClient.export = { request, progress in
                let actualFrames = try await request.source.stream().reduce(into: [ExportFrame]()) { $0.append($1) }
                XCTAssertEqual(actualFrames, frames)
                XCTAssertEqual(request.destinationURL, destination)
                XCTAssertEqual(request.codec, .hevc)
                XCTAssertEqual(request.container, .mov)
                XCTAssertEqual(request.framesPerSecond, 35)
                XCTAssertNil(saved.value)
                XCTAssertEqual(request.interpolationFrames, 3)
                XCTAssertEqual(request.outputFrameCount, totalFrames)
                await progress(TimelapseExportProgress(emittedFrames: 2, totalFrames: totalFrames))
                await progress(TimelapseExportProgress(emittedFrames: 5, totalFrames: totalFrames))
            }
            $0.fileRevealClient.reveal = { url in revealed.setValue(url) }
        }

        await store.send(.exportButtonTapped) {
            $0.export.phase = .preparing
        }
        await store.receive(.export(.panelOpened)) { $0.export.phase = .choosingDestination }
        await store.receive(.export(.panelConfirmed)) { $0.export.phase = .preparing }
        await store.receive(\.export.started) {
            $0.export.phase = .encoding(.init(options: options, totalFrames: totalFrames, emittedFrames: 0, startedAt: startedAt))
        }
        for count in [2, 5] {
            await store.receive(\.export.progressed) {
                $0.export.phase = .encoding(.init(options: options, totalFrames: totalFrames, emittedFrames: count, startedAt: startedAt))
            }
        }
        await store.receive(.export(.finished)) { $0.export.phase = nil }
        await store.finish()
        XCTAssertEqual(revealed.value, destination)
        guard let preset = saved.value else { return XCTFail("Finished export did not save its preset") }
        let next = ExportAccessoryModel(frameHashes: [1, 2, 3], preset: preset)
        XCTAssertEqual(next.format, .movHEVC)
        XCTAssertEqual(next.resolutionCap, 1440)
        XCTAssertEqual(next.fpsChoice, .frameRate)
        XCTAssertEqual(next.framesPerSecond, 35)
        XCTAssertFalse(next.showsTimestamp)
        XCTAssertEqual(next.interpolationFrames, 0)
    }

    private static func makeImage() -> CGImage {
        let context = CGContext(
            data: nil,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        return context.makeImage()!
    }

    @MainActor
    func testExportTimelapseCancelledWhenNoDestinationChosen() async {
        let fixture = library([ExportFrame(url: URL(filePath: "/tmp/a.heic"))])
        let store = TestStore(initialState: fixture.state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient = fixture.persistence
            $0.exportPanelClient.present = { _, _, _ in nil }
            $0.fileRevealClient.reveal = { _ in XCTFail("A cancelled panel has no export to reveal") }
        }

        await store.send(.exportButtonTapped) {
            $0.export.phase = .preparing
        }
        await store.receive(.export(.panelOpened)) { $0.export.phase = .choosingDestination }
        await store.receive(.export(.finished)) { $0.export.phase = nil }
    }

    @MainActor
    func testExportCancelButtonCancelsInFlightExport() async {
        let startedAt = Date(timeIntervalSince1970: 2000)
        let options = ExportOptions(codec: .h264, container: .mp4, framesPerSecond: 24, interpolationFrames: 0)
        let fixture = library([ExportFrame(url: URL(filePath: "/tmp/a.heic")), ExportFrame(url: URL(filePath: "/tmp/b.heic"))])
        let store = TestStore(initialState: fixture.state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient = fixture.persistence
            $0.date = .constant(startedAt)
            $0.exportPanelClient.present = { _, _, _ in
                ExportSelection(destinationURL: URL(filePath: "/tmp/out.mp4"), options: options)
            }
            $0.timelapseExportClient.export = { _, progress in
                await progress(TimelapseExportProgress(emittedFrames: 1, totalFrames: 2))
                try await Task.never()
            }
            $0.fileRevealClient.reveal = { _ in XCTFail("Cancelled export was revealed") }
        }

        await store.send(.exportButtonTapped) {
            $0.export.phase = .preparing
        }
        await store.receive(.export(.panelOpened)) { $0.export.phase = .choosingDestination }
        await store.receive(.export(.panelConfirmed)) { $0.export.phase = .preparing }
        await store.receive(\.export.started) {
            $0.export.phase = .encoding(.init(options: options, totalFrames: 2, emittedFrames: 0, startedAt: startedAt))
        }
        await store.receive(\.export.progressed) {
            $0.export.phase = .encoding(.init(options: options, totalFrames: 2, emittedFrames: 1, startedAt: startedAt))
        }
        await store.send(.export(.cancelButtonTapped)) { $0.export.phase = nil }
        await store.finish()
    }

    @MainActor
    func testCancelWhileReadingSnapshotDoesNotPresentPanel() async {
        let started = expectation(description: "Reading the full session")
        var initial = ViewerFeature.State()
        initial.frameQuery = FrameQuery(scope: .session(id: UUID()))
        initial.frameTotalCount = 2
        let store = TestStore(initialState: initial) { ViewerFeature() } withDependencies: {
            $0.fileRevealClient.reveal = { _ in XCTFail("Cancelling preparation revealed a file") }
            $0.persistenceClient.frameQuerySnapshot = { query in
                started.fulfill()
                try await Task.sleep(for: .seconds(30))
                return FrameQuerySnapshot(selection: .query(query), count: 2)
            }
        }
        await store.send(.exportButtonTapped) {
            $0.export.phase = .preparing
        }
        await fulfillment(of: [started], timeout: 1)
        await store.send(.exportButtonTapped)
        await store.send(.storageRequested(.integritySweep))
        await store.send(.export(.cancelButtonTapped)) { $0.export.phase = nil }
        await store.finish()
    }

    @MainActor
    func testExplicitSelectionCanCancelWhileResolvingUnknownHashes() async {
        let started = expectation(description: "Resolving first unknown hash")
        let frames = (0 ..< 2).map { index in
            ScreenshotRecord(id: UUID(), windowID: UUID(), sessionID: UUID(), capturedAt: .distantPast,
                             fileURL: URL(filePath: "/tmp/\(index).heic"), fileSizeBytes: 1)
        }
        var initial = ViewerFeature.State()
        initial.selectedScreenshotIDs = Set(frames.map(\.id))
        initial.cadenceSelection = .ids(frames.map(\.id))
        let store = TestStore(initialState: initial) { ViewerFeature() } withDependencies: {
            $0.fileRevealClient.reveal = { _ in XCTFail("Cancelling hash resolution revealed a file") }
            $0.persistenceClient.framesByID = { _ in frames }
            $0.exportPanelClient.present = { _, hashes, isSelection in
                XCTAssertTrue(isSelection)
                XCTAssertEqual(hashes, [0, 0])
                var options = ExportOptions.default
                options.skipSimilarFrames = true
                return ExportSelection(destinationURL: URL(filePath: "/tmp/out.mp4"), options: options)
            }
            $0.thumbnailClient.thumbnail = { _, _ in
                started.fulfill()
                try await Task.sleep(for: .seconds(30))
                return Self.makeImage()
            }
        }
        await store.send(.exportButtonTapped) { $0.export.phase = .preparing }
        await store.receive(.export(.panelOpened)) { $0.export.phase = .choosingDestination }
        await store.receive(.export(.panelConfirmed)) { $0.export.phase = .preparing }
        await fulfillment(of: [started], timeout: 1)
        await store.send(.export(.cancelButtonTapped)) { $0.export.phase = nil }
        await store.finish()
    }

    @MainActor
    func testFailedExportDoesNotRememberSettingsOrRevealDestination() async {
        let fixture = library([ExportFrame(url: URL(filePath: "/tmp/input.heic"))])
        let store = TestStore(initialState: fixture.state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient = fixture.persistence
            $0.date = .constant(.distantPast)
            $0.exportPanelClient.present = { _, _, _ in
                ExportSelection(destinationURL: URL(filePath: "/tmp/out.mp4"), options: .default)
            }
            $0.timelapseExportClient.export = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
            $0.exportPanelClient.remember = { _ in XCTFail("A failed export replaced the preset") }
            $0.fileRevealClient.reveal = { _ in XCTFail("A failed export was revealed") }
        }
        store.exhaustivity = .off
        await store.send(.exportButtonTapped)
        await store.receive(\.export.failed)
        XCTAssertFalse(store.state.isMediaBusy)
        XCTAssertEqual(store.state.errorMessage, CocoaError(.fileWriteOutOfSpace).localizedDescription)
    }

    @MainActor
    func testExportDoesNotReadWhileMovingOrPresentForAnEmptySnapshot() async {
        var state = ViewerFeature.State()
        state.frameQuery = FrameQuery(scope: .app(bundleIdentifier: "editor"))
        state.frameTotalCount = 1
        state.storage.operation = .movingCaptures(0.5)
        let store = TestStore(initialState: state) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.frameQuerySnapshot = { query in
                FrameQuerySnapshot(selection: .query(query), count: 0)
            }
            $0.exportPanelClient.present = { _, _, _ in XCTFail("No frames available"); return nil }
            $0.fileRevealClient.reveal = { _ in XCTFail("An empty snapshot cannot produce a movie") }
        }
        await store.send(.exportButtonTapped)
        await store.send(.storage(.failed("Move failed"))) {
            $0.storage.operation = nil
            $0.storage.feedback = .failure("Move failed")
        }
        await store.send(.exportButtonTapped) { $0.export.phase = .preparing }
        await store.receive(.export(.finished)) { $0.export.phase = nil }
    }

    @MainActor
    func testAccessoryConvertsInclusiveUserRangeForEveryFormat() {
        let model = ExportAccessoryModel(frameHashes: Array(repeating: 0, count: 501), isSelection: true)
        let url = URL(filePath: "/tmp/out.mp4")
        model.trimEnabled = true
        XCTAssertNil(model.selection(destinationURL: url).options.trimRange)
        model.trimStart = 484
        model.trimEnd = 501
        model.framesPerSecond = 35
        model.interpolationFrames = 1
        XCTAssertEqual(model.estimate.frameCount, 35)
        for (format, container, codec) in [(ExportFormat.mp4H264, TimelapseVideoContainer.mp4, TimelapseVideoCodec.h264),
                                           (.movH264, .mov, .h264), (.movHEVC, .mov, .hevc)]
        {
            model.format = format
            let output = model.selection(destinationURL: url).options
            XCTAssertEqual(output.container, container)
            XCTAssertEqual(output.codec, codec)
            XCTAssertEqual(output.trimRange, 483 ... 500)
            XCTAssertEqual(output.framesPerSecond, 35)
        }
        model.trimStart = 1
        model.trimEnd = 1
        XCTAssertEqual(model.selection(destinationURL: url).options.trimRange, 0 ... 0)
        XCTAssertEqual(model.estimate.frameCount, 1)
        model.trimEnabled = false
        XCTAssertNil(model.selection(destinationURL: url).options.trimRange)
        XCTAssertEqual(model.estimate.frameCount, 1001)
    }

    @MainActor
    func testExportEstimateTrimsBeforeFilteringAndKeepsUnknownHashes() {
        let model = ExportAccessoryModel(frameHashes: [1, 1, 255, 255, 1, 0, 1, 0, 0])
        model.skipSimilarFrames = true
        model.trimEnabled = true
        model.trimStart = 2
        model.trimEnd = 5
        model.interpolationFrames = 2
        model.fpsChoice = .targetDuration
        model.targetDurationSeconds = 1
        XCTAssertEqual(model.estimate.frameCount, 7) // 1, 255, 1 and two dissolves per gap.
        XCTAssertEqual(model.estimate.framesPerSecond, 7)

        model.trimEnd = 9
        XCTAssertEqual(model.estimate.frameCount, 19) // Unknown hashes also break the comparison chain.
        model.trimStart = 12
        model.trimEnd = 2
        XCTAssertEqual(model.estimate.frameCount, 1)
        XCTAssertEqual(model.selection(destinationURL: URL(filePath: "/tmp/out.mp4")).options.trimRange, 8 ... 8)
    }

    func testExportIgnoresMissingFilesOutsideTrimAndFiltersResolvedZeroHashes() async throws {
        let hashes: [UInt64] = [0, 0, 0, 255, 0]
        let frames = hashes.enumerated().map { index, hash in
            ExportFrame(url: URL(filePath: "/tmp/\(index).heic"), perceptualHash: hash)
        }
        let source = TimelapseExportRequest(
            frames: frames, destinationURL: URL(filePath: "/tmp/out.mp4"), codec: .h264,
            container: .mp4, framesPerSecond: 24, interpolationFrames: 0
        ).source
        let options = ExportOptions(
            codec: .h264, container: .mp4, framesPerSecond: 24, interpolationFrames: 0,
            trimRange: 1 ... 3, skipSimilarFrames: true
        )
        let selected = try await ExportFrameStreams.filtered(source: source, storedHashes: hashes, options: options) { frame in
            guard frame == frames[1] || frame == frames[2] else { throw TimelapseExportError.unreadableImage(frame.url) }
            return 0
        }
        XCTAssertEqual(selected.count, 2)
        for _ in 0 ..< 2 {
            var output: [ExportFrame] = []
            for try await frame in selected.stream() { output.append(frame) }
            XCTAssertEqual(output, [frames[1], frames[3]])
        }
    }

    @MainActor
    func testExportAppliesTrimAndSkipSimilar() async {
        let frames = (0 ..< 5).map { index in
            ExportFrame(
                url: URL(filePath: "/tmp/\(index).heic"),
                pixelWidth: 100,
                pixelHeight: 100,
                perceptualHash: [1, 1, 255, 255, 1][index]
            )
        }
        // Trim to indices 1...4 → [1,255,255,1]; then skip-similar keeps 1,255,1 → frames 1,2,4.
        let options = ExportOptions(
            codec: .h264, container: .mp4, framesPerSecond: 24, interpolationFrames: 0,
            trimRange: 1 ... 4, skipSimilarFrames: true
        )
        let encodedFrames = LockIsolated<[ExportFrame]>([])
        let saved = LockIsolated<ExportPreset?>(nil)

        let fixture = library(frames)
        let store = TestStore(initialState: fixture.state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient = fixture.persistence
            $0.date = .constant(Date(timeIntervalSince1970: 0))
            $0.exportPanelClient.remember = { saved.setValue($0) }
            $0.exportPanelClient.present = { _, _, _ in
                ExportSelection(destinationURL: URL(filePath: "/tmp/out.mp4"), options: options)
            }
            $0.timelapseExportClient.export = { request, _ in
                let collected = try await request.source.stream().reduce(into: [ExportFrame]()) { $0.append($1) }
                encodedFrames.setValue(collected)
            }
            $0.fileRevealClient.reveal = { _ in }
        }
        store.exhaustivity = .off

        await store.send(.exportButtonTapped).finish()
        await store.skipReceivedActions()

        XCTAssertEqual(encodedFrames.value.map(\.url.lastPathComponent), ["1.heic", "2.heic", "4.heic"])
        guard let preset = saved.value else { return XCTFail("Missing preset") }
        let next = ExportAccessoryModel(frameHashes: [1, 1, 1], preset: preset)
        XCTAssertFalse(next.trimEnabled)
        XCTAssertFalse(next.skipSimilarFrames)
        XCTAssertEqual(next.estimate.frameCount, 3)
    }

    @MainActor
    func testExportResolvesSegmentHashesBeforeSkippingSimilarFrames() async {
        let videoURL = URL(filePath: "/tmp/compacted.mov")
        let frames = (0 ..< 5).map { (index: Int) in
            ExportFrame(
                url: URL(filePath: "/tmp/deleted-\(index).heic"),
                pixelWidth: 100,
                pixelHeight: 100,
                perceptualHash: 0,
                videoURL: videoURL,
                videoFrameIndex: index,
                videoPTSValue: Int64(index),
                videoPTSTimescale: 30
            )
        }
        let model = ExportAccessoryModel(frameHashes: frames.map(\.perceptualHash))
        model.skipSimilarFrames = true
        model.interpolationFrames = 1
        model.fpsChoice = .targetDuration
        model.targetDurationSeconds = 1
        let selection = model.selection(destinationURL: URL(filePath: "/tmp/out.mp4"))
        XCTAssertEqual(selection.options.framesPerSecond, 9)
        let hashes = LockIsolated<[UInt64]>([1, 1, 255, 255, 1])
        let saved = LockIsolated<ExportPreset?>(nil)
        let encodedFrames = LockIsolated<[ExportFrame]>([])

        let fixture = library(frames)
        let store = TestStore(initialState: fixture.state) {
            ViewerFeature()
        } withDependencies: {
            $0.persistenceClient = fixture.persistence
            $0.date = .constant(Date(timeIntervalSince1970: 0))
            $0.exportPanelClient.present = { _, _, _ in selection }
            $0.exportPanelClient.remember = { saved.setValue($0) }
            $0.thumbnailClient.thumbnail = { _, _ in Self.makeImage() }
            $0.perceptualHashClient.hash = { _ in
                hashes.withValue { $0.removeFirst() }
            }
            $0.timelapseExportClient.export = { request, _ in
                XCTAssertEqual(request.framesPerSecond, 5) // Three kept frames plus two dissolves in one second.
                XCTAssertEqual(request.outputFrameCount, 5)
                let collected = try await request.source.stream().reduce(into: [ExportFrame]()) { $0.append($1) }
                encodedFrames.setValue(collected)
            }
            $0.fileRevealClient.reveal = { _ in }
        }
        store.exhaustivity = .off

        await store.send(.exportButtonTapped).finish()
        await store.skipReceivedActions()

        XCTAssertEqual(encodedFrames.value.map(\.videoFrameIndex), [0, 2, 4])
        guard let preset = saved.value else { return XCTFail("Missing target-duration preset") }
        let next = ExportAccessoryModel(frameHashes: [1, 2, 3], preset: preset)
        XCTAssertEqual(next.fpsChoice, .targetDuration)
        XCTAssertEqual(next.targetDurationSeconds, 1)
        XCTAssertEqual(next.estimate.framesPerSecond, 3)
    }
}
