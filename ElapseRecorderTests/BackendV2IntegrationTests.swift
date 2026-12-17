import CoreGraphics
@testable import ElapseRecorder
import Foundation
import GRDB
import XCTest

final class BackendV2IntegrationTests: XCTestCase {
    @MainActor
    func testCapturedFramesAutomaticallyBecomeVerifiedHEVCSegment() async throws {
        let harness = try await makeHarness()
        var events = await harness.storage.events().makeAsyncIterator()
        for index in 0 ..< 3 {
            let capturedAt = Date(timeIntervalSince1970: 100 + Double(index))
            let envelope = CapturedFrameEnvelope(
                id: UUID(),
                handle: harness.handle,
                cycleSequence: Int64(index + 1),
                scheduledOffsetNanoseconds: Int64(index) * 1_000_000_000,
                requestStartedAt: capturedAt,
                completedAt: capturedAt,
                window: CapturedWindowMetadata(
                    windowID: harness.window.id,
                    systemWindowID: harness.window.systemWindowID,
                    displayNumber: harness.window.displayNumber,
                    title: harness.window.label
                ),
                image: ImmutableCapturedImage(Self.makeImage(index: index)),
                encodingOptions: CaptureEncodingOptions(format: .heic, heicQuality: 0.82),
                perceptualHash: UInt64(index + 1)
            )
            let result = await harness.storage.enqueue(envelope)
            XCTAssertEqual(result, .accepted(frameID: envelope.id))
        }

        let segmentURL = try await Self.nextSegmentURL(events: &events)
        let frames = try await harness.persistence.screenshotsForWindow(harness.window.id)
        XCTAssertEqual(frames.count, 3)
        XCTAssertTrue(frames.allSatisfy { $0.videoURL == segmentURL })
        XCTAssertEqual(frames.compactMap(\.videoFrameIndex), [0, 1, 2])
        XCTAssertEqual(frames.compactMap(\.videoPTSValue), [0, 1, 2])
        XCTAssertTrue(frames.allSatisfy { $0.videoPTSTimescale == 30 })
        XCTAssertTrue(frames.allSatisfy { FileManager.default.fileExists(atPath: $0.fileURL.path) })

        let first = try await FrameReader.shared.image(for: frames[0].frameSource)
        let last = try await FrameReader.shared.image(for: frames[2].frameSource)
        XCTAssertEqual(first.width, 320)
        XCTAssertEqual(first.height, 200)
        XCTAssertEqual(last.width, 320)
        XCTAssertEqual(last.height, 200)
        // The encoded image must retain the red top and blue bottom of the source.
        var halves = [UInt8](repeating: 0, count: 8)
        halves.withUnsafeMutableBytes { bytes in
            let context = CGContext(
                data: bytes.baseAddress, width: 1, height: 2, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            )!
            context.draw(first, in: CGRect(x: 0, y: 0, width: 1, height: 2))
        }
        XCTAssertGreaterThan(Int(halves[0]) - Int(halves[2]), 100)
        XCTAssertGreaterThan(Int(halves[6]) - Int(halves[4]), 100)

        try await harness.storage.flushSession(harness.handle)
        try await harness.persistence.closeSession(harness.handle.sessionID, Date(timeIntervalSince1970: 103))
        XCTAssertTrue(FileManager.default.fileExists(atPath: segmentURL.path))
    }

    @MainActor
    func testMoveRebasesOpenFramesQueuedSegmentsAndCommittedMovies() async throws {
        let harness = try await makeHarness()
        let storage = harness.storage
        await storage.setCompactionSuspended(true)
        var events = await storage.events().makeAsyncIterator()
        let frame = CapturedFrameEnvelope(
            handle: harness.handle, cycleSequence: 1, scheduledOffsetNanoseconds: 0,
            requestStartedAt: .now, completedAt: .now,
            window: CapturedWindowMetadata(windowID: harness.window.id, systemWindowID: 7, displayNumber: 1, title: nil),
            image: ImmutableCapturedImage(Self.makeImage(index: 1)), encodingOptions: .defaultValue
        )
        _ = await storage.enqueue(frame)
        guard case let .frameCommitted(stored) = await events.next() else { return XCTFail("Missing frame") }
        var files = try Self.fileStorage(root: harness.root)
        let location = harness.root.appending(path: "Moved", directoryHint: .isDirectory)
        files.selectCaptureRoot = { _ in }
        let environment = MaintenanceEnvironment(persistence: harness.persistence, fileStorage: files, storageCoordinator: storage)
        let service = MaintenanceService()
        func move(to target: URL) async throws {
            let remaining = try await service.changeCaptureLocation(target, moveExisting: true, environment: environment) { _ in }
            XCTAssertEqual(remaining, 0)
        }
        try await move(to: location)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stored.spoolURL.path))
        // Creating a job validates that the in-memory accumulator and the persisted spool agree.
        try await storage.flushSession(harness.handle)
        let next = harness.root.appending(path: "Next", directoryHint: .isDirectory)
        try await move(to: next)
        let jobs = try await harness.persistence.recoverSegmentJobs(.now)
        let job = try XCTUnwrap(jobs.first?.manifest)
        XCTAssertTrue(job.partialURL.path.hasPrefix(next.path + "/"))
        XCTAssertTrue(job.finalURL.path.hasPrefix(next.path + "/"))
        XCTAssertTrue(try XCTUnwrap(job.frames.first).spoolURL.path.hasPrefix(next.path + "/"))
        await storage.setCompactionSuspended(false)
        let originalMovie = try await Self.nextSegmentURL(events: &events)
        XCTAssertEqual(originalMovie, job.finalURL)
        try await move(to: location)
        let pending = try await harness.persistence.pendingSegmentCleanups()
        let movedSpool = try XCTUnwrap(pending.first?.spoolURLs.first)
        XCTAssertTrue(movedSpool.path.hasPrefix(location.path + "/"))
        await storage.recover()
        XCTAssertFalse(FileManager.default.fileExists(atPath: movedSpool.path))
        try await move(to: next)
        let records = try await harness.persistence.framesByID([frame.id])
        let record = try XCTUnwrap(records.first)
        XCTAssertTrue(record.fileURL.path.hasPrefix(next.path + "/"))
        XCTAssertTrue(try XCTUnwrap(record.videoURL).path.hasPrefix(next.path + "/"))
        XCTAssertEqual(record.videoPTSValue, 0)
        let image = try await FrameReader.shared.image(for: record.frameSource)
        XCTAssertEqual(image.width, 320)
        XCTAssertEqual(image.height, 200)

        let time = FramePresentationTime(value: 0, timescale: 30)
        let movie = try XCTUnwrap(record.videoURL)
        var preview: QuickLookImage? = try await VideoFrameExtractorClient.liveValue.temporaryImageFileAtTime(movie, time)
        let previewURL = try XCTUnwrap(preview?.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: previewURL.path))
        preview = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: previewURL.path))

        // Simulate a migrated record without dimensions whose original image has been removed.
        var exportFrame = ExportFrame(record: record)
        exportFrame.pixelWidth = 0
        exportFrame.pixelHeight = 0
        let result = harness.root.appending(path: "relocated.mp4")
        let request = TimelapseExportRequest(frames: [exportFrame], destinationURL: result, codec: .h264,
                                             container: .mp4, framesPerSecond: 12, interpolationFrames: 0)
        try await TimelapseEncoder.encode(request) { _ in }
        let exported = try await FrameReader.shared.image(for: .videoFrame(video: result, presentationTime: time))
        XCTAssertEqual(exported.width, 320)
        XCTAssertEqual(exported.height, 200)
        XCTAssertTrue(FileManager.default.fileExists(atPath: movie.path))
    }

    private struct Harness {
        var root: URL
        var persistence: PersistenceClient
        var storage: StorageCoordinatorClient
        var handle: RecordingSessionHandle
        var window: MonitoredWindow
    }

    @MainActor
    private func makeHarness() async throws -> Harness {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "backend-v2-smoke-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let database = try ElapseDatabase(url: root.appending(path: "library.sqlite"))
        addTeardownBlock {
            try database.pool.close()
            try FileManager.default.removeItem(at: root)
        }
        let persistence = PersistenceClient.live(database: database)
        let files = try Self.fileStorage(root: root)
        let configuration = StorageCoordinatorConfiguration(
            queueCapacity: 4,
            maximumSpoolBytes: 64 * 1024 * 1024,
            minimumFreeDiskBytes: 0,
            segmentTarget: SegmentTarget(maximumFrames: 3, maximumDuration: 60, maximumBytes: 64 * 1024 * 1024),
            mediaTimescale: 30,
            leaseDuration: 60,
            recoveryBatchSize: 100
        )
        let storage = StorageCoordinatorClient.live(environment: StorageCoordinator.Environment(
            configuration: configuration,
            persistence: persistence,
            fileStorage: files,
            imageEncoder: .liveValue,
            segmentWriter: .liveValue,
            segmentQuality: { 0.65 },
            now: Date.init,
            makeID: UUID.init
        ))
        let session = CaptureSession(
            id: UUID(),
            bundleIdentifier: "com.example.BackendSmoke",
            displayName: "Backend Smoke",
            processIdentifier: 42,
            startedAt: Date(timeIntervalSince1970: 100)
        )
        let window = MonitoredWindow(
            id: UUID(),
            sessionID: session.id,
            systemWindowID: 7,
            displayNumber: 1,
            label: "Canvas",
            firstSeenAt: Date(timeIntervalSince1970: 100),
            lastSeenAt: Date(timeIntervalSince1970: 102)
        )
        try await persistence.openSession(session)
        try await persistence.upsertWindow(window)
        return Harness(
            root: root,
            persistence: persistence,
            storage: storage,
            handle: RecordingSessionHandle(
                sessionID: session.id,
                bundleIdentifier: session.bundleIdentifier,
                processIdentifier: session.processIdentifier,
                generation: 1
            ),
            window: window
        )
    }

    private static func fileStorage(root: URL) throws -> FileStorageClient {
        var files = FileStorageClient.liveValue
        files.captureRoot = { root }
        files.spoolFrameURL = { _, windowID, frameID, format in
            let directory = root.appending(path: "spool/\(windowID.uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return directory.appending(path: "\(frameID.uuidString).\(format.fileExtension)")
        }
        files.segmentAssetURLs = { _, assetID in
            let directory = root.appending(path: "segments", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return (
                directory.appending(path: "\(assetID.uuidString).partial.mov"),
                directory.appending(path: "\(assetID.uuidString).mov")
            )
        }
        files.availableCapacity = { Int64.max }
        files.probeWritable = {}
        return files
    }

    private static func nextSegmentURL(
        events: inout AsyncStream<StorageCoordinatorEvent>.AsyncIterator
    ) async throws -> URL {
        while let event = await events.next() {
            switch event {
            case let .segmentCommitted(_, _, _, url):
                return url
            case let .storageDegraded(reason):
                throw IntegrationTestError.storageDegraded(String(describing: reason))
            default:
                continue
            }
        }
        throw IntegrationTestError.missingSegmentCommit
    }

    private static func makeImage(index: Int) -> CGImage {
        let context = CGContext(
            data: nil,
            width: 320,
            height: 200,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(
            red: CGFloat(index) / 3,
            green: 0.35,
            blue: 0.8,
            alpha: 1
        ))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 100, width: 320, height: 100))
        return context.makeImage()!
    }
}

private enum IntegrationTestError: Error {
    case missingSegmentCommit
    case storageDegraded(String)
}
