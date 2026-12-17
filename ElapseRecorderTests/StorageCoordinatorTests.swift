import ComposableArchitecture
import CoreGraphics
@testable import ElapseRecorder
import Foundation
import XCTest

final class StorageCoordinatorTests: XCTestCase {
    func testQueueBackpressureIsExplicitAndHardBounded() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let gate = SuspensionGate()
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(queueCapacity: 1),
            imageEncoder: ImageEncodingClient { _, _ in
                await gate.wait()
                return Data("heic".utf8)
            }
        )
        var events = await client.events().makeAsyncIterator()
        let first = envelope(id: UUID(), sessionID: UUID())
        let second = envelope(id: UUID(), sessionID: first.handle.sessionID)

        let firstResult = await client.enqueue(first)
        let secondResult = await client.enqueue(second)
        XCTAssertEqual(firstResult, .accepted(frameID: first.id))
        XCTAssertEqual(secondResult, .backpressured(capacity: 1))
        await gate.open()
        _ = try await nextCommittedFrame(&events)
    }

    func testStorageResumesAfterCaptureRootBecomesWritable() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = directory.appending(path: "captures", directoryHint: .notDirectory)
        let original = Data("not a directory".utf8)
        try original.write(to: root)
        let client = makeClient(directory: root, repository: StorageRepositoryDouble())
        let frame = envelope(id: UUID(), sessionID: UUID())
        let degraded = expectation(description: "Capture paused after spool write failure")
        let resumed = expectation(description: "Capture resumed after a successful write probe")
        let events = await client.events()
        let observer = Task {
            for await event in events {
                switch event {
                case let .storageDegraded(.spoolWriteFailed(frameID, _)) where frameID == frame.id:
                    degraded.fulfill()
                case .storageResumed:
                    resumed.fulfill()
                    return
                default:
                    continue
                }
            }
        }
        defer { observer.cancel() }

        _ = await client.enqueue(frame)
        await fulfillment(of: [degraded], timeout: 5)
        XCTAssertThrowsError(try FileStorageClient.probeWritable(in: root))
        XCTAssertEqual(try Data(contentsOf: root), original)
        try FileManager.default.removeItem(at: root)

        await fulfillment(of: [resumed], timeout: 5)
        let healthDirectory = root.appending(path: ".health", directoryHint: .isDirectory)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: healthDirectory.path), [])
    }

    func testFlushSealsShortSessionAndDefersSpoolCleanupUntilRecovery() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 100)
        )
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())

        let enqueueResult = await client.enqueue(frame)
        XCTAssertEqual(enqueueResult, .accepted(frameID: frame.id))
        let stored = try await nextCommittedFrame(&events)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.spoolURL.path))

        try await client.flushSession(frame.handle)
        _ = try await nextCommittedSegment(&events)

        let commits = await repository.commits()
        XCTAssertEqual(commits.count, 1)
        XCTAssertEqual(commits[0].frameCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: commits[0].finalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.spoolURL.path))
        await client.recover()
        XCTAssertFalse(FileManager.default.fileExists(atPath: stored.spoolURL.path))
    }

    func testCleanupKeepsOriginalsUntilTheEntireVerifiedMovieIsAvailable() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let storage = makeClient(directory: directory, repository: repository, configuration: Self.configuration(maximumFrames: 1))
        var events = await storage.events().makeAsyncIterator()
        _ = await storage.enqueue(envelope(id: UUID(), sessionID: UUID()))
        let frame = try await nextCommittedFrame(&events)
        let movie = try await nextCommittedSegment(&events)
        let original = try Data(contentsOf: movie)
        try FileManager.default.removeItem(at: movie)
        await storage.recover()
        XCTAssertTrue(FileManager.default.fileExists(atPath: frame.spoolURL.path))
        try original.prefix(1).write(to: movie)
        await storage.recover()
        XCTAssertTrue(FileManager.default.fileExists(atPath: frame.spoolURL.path))
        let other = directory.appending(path: "other.mov")
        try original.write(to: other)
        try FileManager.default.removeItem(at: movie)
        try FileManager.default.createSymbolicLink(at: movie, withDestinationURL: other)
        await storage.recover()
        XCTAssertTrue(FileManager.default.fileExists(atPath: frame.spoolURL.path))
        try FileManager.default.removeItem(at: movie)
        try original.write(to: movie)
        await storage.recover()
        XCTAssertFalse(FileManager.default.fileExists(atPath: frame.spoolURL.path))
        XCTAssertEqual(try Data(contentsOf: movie), original)
    }

    func testThresholdAutomaticallyPublishesVideoWithoutManualCompaction() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 1)
        )
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())

        let enqueueResult = await client.enqueue(frame)
        XCTAssertEqual(enqueueResult, .accepted(frameID: frame.id))
        let segmentURL = try await nextCommittedSegment(&events)

        XCTAssertTrue(FileManager.default.fileExists(atPath: segmentURL.path))
        let commits = await repository.commits()
        XCTAssertEqual(commits.count, 1)
    }

    func testPNGRemainsLosslessStandaloneOnThresholdAndFlush() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 1, maximumSpoolBytes: 1),
            imageEncoder: ImageEncodingClient { _, options in
                XCTAssertEqual(options.format, .png)
                return Data("png".utf8)
            }
        )
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID(), format: .png)

        let enqueueResult = await client.enqueue(frame)
        XCTAssertEqual(enqueueResult, .accepted(frameID: frame.id))
        let stored = try await nextCommittedFrame(&events)
        try await client.flushSession(frame.handle)

        XCTAssertEqual(stored.format, .png)
        XCTAssertEqual(stored.spoolURL.pathExtension, "png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.spoolURL.path))
        let commits = await repository.commits()
        XCTAssertTrue(commits.isEmpty)
    }

    func testCommitFailureNeverDeletesPublishedVideoOrAuthoritativeSpool() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble(commitFails: true)
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 1)
        )
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())

        let enqueueResult = await client.enqueue(frame)
        XCTAssertEqual(enqueueResult, .accepted(frameID: frame.id))
        let stored = try await nextCommittedFrame(&events)
        let failure = try await nextSegmentFailure(&events)
        let recoveredManifest = await repository.manifest(id: failure)
        let manifest = try XCTUnwrap(recoveredManifest)

        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.finalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.spoolURL.path))
    }

    func testRecoveryAdoptsPublishedSegmentOnceAndNeverDeletesCommittedVideo() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let handle = RecordingSessionHandle(
            sessionID: UUID(),
            bundleIdentifier: "com.example.Test",
            processIdentifier: 42,
            generation: 1
        )
        let frameID = UUID()
        let spoolURL = directory.appending(path: "\(frameID).heic")
        try Data("heic".utf8).write(to: spoolURL)
        let registration = SpoolFrameRegistration(
            id: frameID,
            sessionID: handle.sessionID,
            windowID: UUID(),
            bundleIdentifier: handle.bundleIdentifier,
            processIdentifier: handle.processIdentifier,
            generation: handle.generation,
            cycleSequence: 1,
            scheduledOffsetNanoseconds: 0,
            requestStartedAt: Date(timeIntervalSince1970: 1),
            completedAt: Date(timeIntervalSince1970: 2),
            spoolURL: spoolURL,
            format: .heic,
            pixelWidth: 2,
            pixelHeight: 2,
            perceptualHash: 0
        )
        await repository.insert(StoredSpoolFrame(registration: registration, byteCount: 4))
        let assetID = UUID()
        let manifest = SegmentJobManifest(
            jobID: UUID(),
            assetID: assetID,
            handle: handle,
            windowID: registration.windowID,
            partialURL: directory.appending(path: "\(assetID).partial.mov"),
            finalURL: directory.appending(path: "\(assetID).mov"),
            canvasWidth: 2,
            canvasHeight: 2,
            frames: [.init(frameID: frameID, spoolURL: spoolURL, ptsValue: 0, ptsTimescale: 30)],
            createdAt: Date(timeIntervalSince1970: 3)
        )
        try Data("movie".utf8).write(to: manifest.finalURL)
        await repository.insert(manifest)
        let client = makeClient(directory: directory, repository: repository)

        await client.recover()
        try await waitUntil { await repository.commits().count == 1 }
        await client.recover()

        let commitCount = await repository.commits().count
        XCTAssertEqual(commitCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.finalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: spoolURL.path))
    }

    func testRecoveryReturnsBeforeRecoveredSegmentEncodingCompletes() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let writerProbe = BlockingSegmentWriterProbe()
        let writer = SegmentVideoWriterClient(
            writeAndVerify: { manifest, _ in try await writerProbe.write(manifest) },
            verifyPublished: { manifest in Self.verification(for: manifest) }
        )
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 100),
            segmentWriter: writer
        )
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())
        _ = await client.enqueue(frame)
        _ = try await nextCommittedFrame(&events)

        let recoveryReturned = expectation(description: "Recovery returns before encoding the backlog")
        let recovery = Task {
            await client.recover()
            recoveryReturned.fulfill()
        }
        try await waitUntil { await writerProbe.attemptCount == 1 }
        await fulfillment(of: [recoveryReturned], timeout: 0.5)

        await writerProbe.allowCompletion()
        await recovery.value
        _ = try await nextCommittedSegment(&events)
    }

    func testForegroundSuspensionDefersSegmentEncodingUntilResumed() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 1)
        )
        await client.setCompactionSuspended(true)
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())

        let enqueueResult = await client.enqueue(frame)
        XCTAssertEqual(enqueueResult, .accepted(frameID: frame.id))
        _ = try await nextCommittedFrame(&events)
        try await Task.sleep(for: .milliseconds(50))
        let suspendedCommits = await repository.commits()
        XCTAssertTrue(suspendedCommits.isEmpty)

        await client.setCompactionSuspended(false)
        _ = try await nextCommittedSegment(&events)
        let resumedCommits = await repository.commits()
        XCTAssertEqual(resumedCommits.first?.frameCount, 1)
    }

    func testForegroundSuspensionCancelsInFlightSegmentEncodingAndRetriesLater() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let writerProbe = CancellableSegmentWriterProbe()
        let writer = SegmentVideoWriterClient(
            writeAndVerify: { manifest, _ in try await writerProbe.write(manifest) },
            verifyPublished: { manifest in Self.verification(for: manifest) }
        )
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 1),
            segmentWriter: writer
        )
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())

        _ = await client.enqueue(frame)
        _ = try await nextCommittedFrame(&events)
        try await waitUntil { await writerProbe.attemptCount == 1 }

        await client.setCompactionSuspended(true)
        try await waitUntil {
            let cancellationCount = await writerProbe.cancellationCount
            let hasActiveLease = await repository.hasActiveLease
            return cancellationCount == 1 && !hasActiveLease
        }
        let suspendedCommits = await repository.commits()
        XCTAssertTrue(suspendedCommits.isEmpty)

        await writerProbe.allowCompletion()
        await client.setCompactionSuspended(false)
        _ = try await nextCommittedSegment(&events)
        let attemptCount = await writerProbe.attemptCount
        XCTAssertEqual(attemptCount, 2)
    }

    func testVerificationCancellationPreservesPublishedFinalAndSpool() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let verificationProbe = CancellableVerificationProbe()
        let writer = SegmentVideoWriterClient(
            writeAndVerify: { manifest, _ in
                try Data("movie".utf8).write(to: manifest.partialURL)
                return Self.verification(for: manifest)
            },
            verifyPublished: { manifest in try await verificationProbe.verify(manifest) }
        )
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 1),
            segmentWriter: writer
        )
        await client.setCompactionSuspended(true)
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())

        _ = await client.enqueue(frame)
        let stored = try await nextCommittedFrame(&events)
        let recoveredManifest = await repository.firstManifest
        let manifest = try XCTUnwrap(recoveredManifest)
        try Data("movie".utf8).write(to: manifest.finalURL)

        await client.setCompactionSuspended(false)
        try await waitUntil { await verificationProbe.attemptCount == 1 }
        await client.setCompactionSuspended(true)
        try await waitUntil {
            let cancellationCount = await verificationProbe.cancellationCount
            let hasActiveLease = await repository.hasActiveLease
            return cancellationCount == 1 && !hasActiveLease
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: manifest.finalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: stored.spoolURL.path))

        await verificationProbe.allowCompletion()
        await client.setCompactionSuspended(false)
        let committedURL = try await nextCommittedSegment(&events)
        let attemptCount = await verificationProbe.attemptCount
        XCTAssertEqual(committedURL, manifest.finalURL)
        XCTAssertEqual(attemptCount, 2)
    }

    func testHealthProbesCoalesceWhileProbeIsInFlight() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = StorageRepositoryDouble()
        let encodingProbe = FailingImageEncoderProbe()
        let healthProbe = HealthProbeGate()
        let client = makeClient(
            directory: directory,
            repository: repository,
            imageEncoder: ImageEncodingClient { _, _ in
                try await encodingProbe.encode()
            },
            probeWritable: { await healthProbe.probe() }
        )
        let resumed = expectation(description: "Storage resumes after the coalesced probe")
        let events = await client.events()
        let observer = Task {
            for await event in events where event == .storageResumed {
                resumed.fulfill()
                return
            }
        }
        defer { observer.cancel() }

        _ = await client.enqueue(envelope(id: UUID(), sessionID: UUID()))
        try await waitUntil { await healthProbe.callCount == 1 }
        _ = await client.enqueue(envelope(id: UUID(), sessionID: UUID()))
        try await waitUntil { await encodingProbe.callCount == 2 }

        try await Task.sleep(for: .milliseconds(1500))
        let blockedCallCount = await healthProbe.callCount
        let blockedMaximum = await healthProbe.maximumConcurrentCount
        XCTAssertEqual(blockedCallCount, 1)
        XCTAssertEqual(blockedMaximum, 1)

        await healthProbe.open()
        await fulfillment(of: [resumed], timeout: 5)
        let completedCallCount = await healthProbe.callCount
        let completedMaximum = await healthProbe.maximumConcurrentCount
        XCTAssertEqual(completedCallCount, 2)
        XCTAssertEqual(completedMaximum, 1)
    }

    func testConcurrentRecoveryCoalescesAndMaintenanceWaitsForCompletion() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recoveryGate = SuspensionGate()
        let repository = StorageRepositoryDouble(recoveryGate: recoveryGate)
        let client = makeClient(directory: directory, repository: repository)
        let firstRecovery = Task { await client.recover() }
        try await waitUntil { await repository.recoveryCallCount == 1 }

        let secondRecovery = Task { await client.recover() }
        let leaseProbe = MaintenanceLeaseProbe()
        let maintenance = Task {
            let lease = await client.beginMaintenance()
            await leaseProbe.store(lease)
            return lease
        }
        try await Task.sleep(for: .milliseconds(50))

        let blockedRecoveryCallCount = await repository.recoveryCallCount
        let blockedLease = await leaseProbe.lease
        XCTAssertEqual(blockedRecoveryCallCount, 1)
        XCTAssertNil(blockedLease)

        await recoveryGate.open()
        await firstRecovery.value
        await secondRecovery.value
        let lease = await maintenance.value
        let completedRecoveryCallCount = await repository.recoveryCallCount
        XCTAssertEqual(completedRecoveryCallCount, 1)
        try await client.endMaintenance(lease)
    }

    func testMaintenanceWaitsForFlushManifestCreation() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let creationGate = SuspensionGate()
        let repository = StorageRepositoryDouble(createGate: creationGate)
        let client = makeClient(
            directory: directory,
            repository: repository,
            configuration: Self.configuration(maximumFrames: 100)
        )
        await client.setCompactionSuspended(true)
        var events = await client.events().makeAsyncIterator()
        let frame = envelope(id: UUID(), sessionID: UUID())
        _ = await client.enqueue(frame)
        _ = try await nextCommittedFrame(&events)

        let flush = Task { try await client.flushSession(frame.handle) }
        try await waitUntil { await repository.createCallCount == 1 }
        let leaseProbe = MaintenanceLeaseProbe()
        let maintenance = Task {
            let lease = await client.beginMaintenance()
            await leaseProbe.store(lease)
            return lease
        }
        try await Task.sleep(for: .milliseconds(50))
        let blockedLease = await leaseProbe.lease
        XCTAssertNil(blockedLease)

        await creationGate.open()
        try await flush.value
        let lease = await maintenance.value
        let jobCount = await repository.jobCount
        let commits = await repository.commits()
        XCTAssertEqual(jobCount, 1)
        XCTAssertTrue(commits.isEmpty)
        try await client.endMaintenance(lease)
        await client.setCompactionSuspended(false)
        _ = try await nextCommittedSegment(&events)
    }

    private func makeClient(
        directory: URL,
        repository: StorageRepositoryDouble,
        configuration: StorageCoordinatorConfiguration = StorageCoordinatorTests.configuration(),
        imageEncoder: ImageEncodingClient = ImageEncodingClient { _, _ in Data("heic".utf8) },
        segmentWriter: SegmentVideoWriterClient? = nil,
        probeWritable: (@Sendable () async throws -> Void)? = nil
    ) -> StorageCoordinatorClient {
        var persistence = PersistenceClient.unimplemented
        persistence.registerSpoolFrame = { try await repository.register($0) }
        persistence.markSpoolFrameReady = { try await repository.markReady(id: $0, byteCount: $1) }
        persistence.failSpoolFrame = { try await repository.failFrame(id: $0, message: $1) }
        persistence.recoverSpoolFrames = { await repository.recoverFrames(limit: $0) }
        persistence.pendingSpoolFrames = { await repository.pendingFrames(limit: $0) }
        persistence.spoolByteCount = { await repository.spoolByteCount() }
        persistence.createSegmentJob = { try await repository.create($0) }
        persistence.leaseSegmentJob = { await repository.lease(workerID: $0, now: $1, duration: $2) }
        persistence.markSegmentJobPublished = { try await repository.markPublished($0) }
        persistence.commitSegmentJob = { try await repository.commit($0) }
        persistence.failSegmentJob = { await repository.failJob(id: $0, workerID: $1, message: $2, retryAt: $3, finalByteCount: $4) }
        persistence.requeueSegmentJob = { try await repository.requeue(id: $0, workerID: $1) }
        persistence.recoverSegmentJobs = { await repository.recoverJobs(now: $0) }
        persistence.pendingSegmentCleanups = { await repository.pendingCleanups() }
        persistence.completeSegmentCleanup = { await repository.completeCleanup($0) }

        var files = FileStorageClient.liveValue
        files.spoolFrameURL = { _, windowID, frameID, format in
            let folder = directory.appending(path: "spool/\(windowID)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder.appending(path: "\(frameID).\(format.fileExtension)")
        }
        files.segmentAssetURLs = { _, assetID in
            (
                directory.appending(path: "\(assetID).partial.mov"),
                directory.appending(path: "\(assetID).mov")
            )
        }
        files.availableCapacity = { Int64.max }
        files.probeWritable = probeWritable ?? { try FileStorageClient.probeWritable(in: directory) }

        let defaultWriter = SegmentVideoWriterClient(
            writeAndVerify: { manifest, _ in
                try Data("movie".utf8).write(to: manifest.partialURL)
                return SegmentWriteVerification(
                    byteCount: 5,
                    sampleCount: manifest.frames.count,
                    canvasWidth: manifest.canvasWidth,
                    canvasHeight: manifest.canvasHeight
                )
            },
            verifyPublished: { manifest in
                SegmentWriteVerification(
                    byteCount: 5,
                    sampleCount: manifest.frames.count,
                    canvasWidth: manifest.canvasWidth,
                    canvasHeight: manifest.canvasHeight
                )
            }
        )
        return StorageCoordinatorClient.live(environment: StorageCoordinator.Environment(
            configuration: configuration,
            persistence: persistence,
            fileStorage: files,
            imageEncoder: imageEncoder,
            segmentWriter: segmentWriter ?? defaultWriter,
            segmentQuality: { 0.65 },
            now: { Date(timeIntervalSince1970: 100) },
            makeID: { UUID() }
        ))
    }

    fileprivate static func verification(for manifest: SegmentJobManifest) -> SegmentWriteVerification {
        SegmentWriteVerification(
            byteCount: 5,
            sampleCount: manifest.frames.count,
            canvasWidth: manifest.canvasWidth,
            canvasHeight: manifest.canvasHeight
        )
    }

    private func waitUntil(
        _ predicate: @escaping @Sendable () async -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while clock.now < deadline {
            if await predicate() {
                return
            }
            try await clock.sleep(for: .milliseconds(1))
        }
        throw StorageTestError.missingEvent
    }

    private static func configuration(
        queueCapacity: Int = 4,
        maximumFrames: Int = 10,
        maximumSpoolBytes: Int = 1024
    ) -> StorageCoordinatorConfiguration {
        StorageCoordinatorConfiguration(
            queueCapacity: queueCapacity,
            maximumSpoolBytes: maximumSpoolBytes,
            minimumFreeDiskBytes: 0,
            segmentTarget: SegmentTarget(
                maximumFrames: maximumFrames,
                maximumDuration: 60,
                maximumBytes: 1024
            ),
            mediaTimescale: 30,
            leaseDuration: 60,
            recoveryBatchSize: 100
        )
    }

    private func envelope(
        id: UUID,
        sessionID: UUID,
        format: CaptureImageFormat = .heic
    ) -> CapturedFrameEnvelope {
        let image = makeImage()
        return CapturedFrameEnvelope(
            id: id,
            handle: RecordingSessionHandle(
                sessionID: sessionID,
                bundleIdentifier: "com.example.Test",
                processIdentifier: 42,
                generation: 1
            ),
            cycleSequence: 1,
            scheduledOffsetNanoseconds: 0,
            requestStartedAt: Date(timeIntervalSince1970: 1),
            completedAt: Date(timeIntervalSince1970: 2),
            window: CapturedWindowMetadata(
                windowID: UUID(),
                systemWindowID: 7,
                displayNumber: 1,
                title: "Test"
            ),
            image: ImmutableCapturedImage(image),
            encodingOptions: CaptureEncodingOptions(format: format, heicQuality: 0.82)
        )
    }

    private func makeImage() -> CGImage {
        let context = CGContext(
            data: nil,
            width: 2,
            height: 2,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        return context.makeImage()!
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "storage-tests-\(UUID())")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func nextCommittedFrame(
        _ events: inout AsyncStream<StorageCoordinatorEvent>.AsyncIterator
    ) async throws -> StoredSpoolFrame {
        while let event = await events.next() {
            if case let .frameCommitted(frame) = event { return frame }
        }
        throw StorageTestError.missingEvent
    }

    private func nextCommittedSegment(
        _ events: inout AsyncStream<StorageCoordinatorEvent>.AsyncIterator
    ) async throws -> URL {
        while let event = await events.next() {
            if case let .segmentCommitted(_, _, _, url) = event { return url }
        }
        throw StorageTestError.missingEvent
    }

    private func nextSegmentFailure(
        _ events: inout AsyncStream<StorageCoordinatorEvent>.AsyncIterator
    ) async throws -> UUID {
        while let event = await events.next() {
            if case let .storageDegraded(.segmentFailed(jobID, _)) = event { return jobID }
        }
        throw StorageTestError.missingEvent
    }
}

private enum StorageTestError: Error {
    case forcedCommitFailure
    case forcedEncodingFailure
    case missingEvent
    case missingRegistration
}

private actor SuspensionGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters.removeAll()
    }
}

private actor HealthProbeGate {
    private let gate = SuspensionGate()
    private(set) var callCount = 0
    private(set) var maximumConcurrentCount = 0
    private var activeCount = 0

    func probe() async {
        callCount += 1
        activeCount += 1
        maximumConcurrentCount = max(maximumConcurrentCount, activeCount)
        await gate.wait()
        activeCount -= 1
    }

    func open() async {
        await gate.open()
    }
}

private actor MaintenanceLeaseProbe {
    private(set) var lease: StorageMaintenanceLease?

    func store(_ lease: StorageMaintenanceLease) {
        self.lease = lease
    }
}

private actor FailingImageEncoderProbe {
    private(set) var callCount = 0

    func encode() throws -> Data {
        callCount += 1
        throw StorageTestError.forcedEncodingFailure
    }
}

private actor CancellableSegmentWriterProbe {
    private(set) var attemptCount = 0
    private(set) var cancellationCount = 0
    private var shouldBlock = true

    func write(_ manifest: SegmentJobManifest) async throws -> SegmentWriteVerification {
        attemptCount += 1
        if shouldBlock {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch is CancellationError {
                cancellationCount += 1
                throw CancellationError()
            }
        }
        try Data("movie".utf8).write(to: manifest.partialURL)
        return StorageCoordinatorTests.verification(for: manifest)
    }

    func allowCompletion() {
        shouldBlock = false
    }
}

private actor BlockingSegmentWriterProbe {
    private let gate = SuspensionGate()
    private(set) var attemptCount = 0

    func write(_ manifest: SegmentJobManifest) async throws -> SegmentWriteVerification {
        attemptCount += 1
        await gate.wait()
        try Data("movie".utf8).write(to: manifest.partialURL)
        return StorageCoordinatorTests.verification(for: manifest)
    }

    func allowCompletion() async {
        await gate.open()
    }
}

private actor CancellableVerificationProbe {
    private(set) var attemptCount = 0
    private(set) var cancellationCount = 0
    private var shouldBlock = true

    func verify(_ manifest: SegmentJobManifest) async throws -> SegmentWriteVerification {
        attemptCount += 1
        if shouldBlock {
            do {
                try await Task.sleep(for: .seconds(60))
            } catch is CancellationError {
                cancellationCount += 1
                throw CancellationError()
            }
        }
        return StorageCoordinatorTests.verification(for: manifest)
    }

    func allowCompletion() {
        shouldBlock = false
    }
}

private actor StorageRepositoryDouble {
    private var registrations: [UUID: SpoolFrameRegistration] = [:]
    private var frames: [UUID: StoredSpoolFrame] = [:]
    private var jobs: [UUID: SegmentJobManifest] = [:]
    private var leases: [UUID: UUID] = [:]
    private var committedJobIDs = Set<UUID>()
    private var published = Set<UUID>()
    private var pendingCleanupJobs: [UUID: SegmentCleanupManifest] = [:]
    private var committed: [SegmentJobCommit] = []
    private var failedJobs = Set<UUID>()
    private let commitFails: Bool
    private let recoveryGate: SuspensionGate?
    private let createGate: SuspensionGate?
    private(set) var recoveryCallCount = 0
    private(set) var createCallCount = 0

    init(
        commitFails: Bool = false,
        recoveryGate: SuspensionGate? = nil,
        createGate: SuspensionGate? = nil
    ) {
        self.commitFails = commitFails
        self.recoveryGate = recoveryGate
        self.createGate = createGate
    }

    func register(_ registration: SpoolFrameRegistration) throws {
        registrations[registration.id] = registration
    }

    func markReady(id: UUID, byteCount: Int) throws -> StoredSpoolFrame {
        guard let registration = registrations[id] else { throw StorageTestError.missingRegistration }
        let frame = StoredSpoolFrame(registration: registration, byteCount: byteCount)
        frames[id] = frame
        return frame
    }

    func failFrame(id: UUID, message _: String) throws {
        registrations[id] = nil
    }

    func recoverFrames(limit _: Int) async -> [SpoolFrameRecoveryItem] {
        recoveryCallCount += 1
        if let recoveryGate {
            await recoveryGate.wait()
        }
        return []
    }

    func pendingFrames(limit: Int) -> [StoredSpoolFrame] {
        let jobFrameIDs = Set(jobs.values.flatMap { $0.frames.map(\.frameID) })
        return Array(frames.values.filter { !jobFrameIDs.contains($0.id) }.prefix(limit))
    }

    func spoolByteCount() -> Int {
        frames.values.reduce(0) { $0 + $1.byteCount }
    }

    func create(_ manifest: SegmentJobManifest) async throws {
        createCallCount += 1
        if let createGate {
            await createGate.wait()
        }
        jobs[manifest.jobID] = manifest
    }

    func lease(workerID: UUID, now: Date, duration: TimeInterval) -> SegmentJobLease? {
        guard let manifest = jobs.values
            .filter({ !failedJobs.contains($0.jobID) && !committedJobIDs.contains($0.jobID) })
            .sorted(by: { $0.createdAt < $1.createdAt })
            .first,
            leases[manifest.jobID] == nil
        else { return nil }
        leases[manifest.jobID] = workerID
        return SegmentJobLease(
            manifest: manifest,
            workerID: workerID,
            expiresAt: now.addingTimeInterval(duration)
        )
    }

    func markPublished(_ publication: SegmentJobCommit) throws {
        guard leases[publication.jobID] == publication.workerID else { throw StorageTestError.forcedCommitFailure }
        published.insert(publication.jobID)
    }

    func commit(_ commit: SegmentJobCommit) throws -> [URL] {
        if commitFails { throw StorageTestError.forcedCommitFailure }
        guard published.contains(commit.jobID), let manifest = jobs[commit.jobID] else { return [] }
        leases[commit.jobID] = nil
        committedJobIDs.insert(commit.jobID)
        failedJobs.remove(commit.jobID)
        committed.append(commit)
        let urls = manifest.frames.map(\.spoolURL)
        pendingCleanupJobs[commit.jobID] = SegmentCleanupManifest(
            jobID: commit.jobID, finalURL: commit.finalURL, verifiedBytes: commit.byteCount, spoolURLs: urls
        )
        return urls
    }

    func failJob(id: UUID, workerID _: UUID, message _: String, retryAt _: Date, finalByteCount _: Int) {
        leases[id] = nil
        failedJobs.insert(id)
    }

    func requeue(id: UUID, workerID: UUID) throws {
        guard leases[id] == workerID else { throw StorageTestError.forcedCommitFailure }
        leases[id] = nil
        published.remove(id)
        failedJobs.remove(id)
    }

    var hasActiveLease: Bool {
        !leases.isEmpty
    }

    func recoverJobs(now _: Date) -> [SegmentRecoveryItem] {
        leases.removeAll()
        failedJobs.removeAll()
        return jobs.values.map { SegmentRecoveryItem(manifest: $0, state: .queued, workerID: nil) }
    }

    func pendingCleanups() -> [SegmentCleanupManifest] {
        Array(pendingCleanupJobs.values)
    }

    func completeCleanup(_ jobID: UUID) {
        guard let manifest = jobs.removeValue(forKey: jobID) else { return }
        committedJobIDs.remove(jobID)
        pendingCleanupJobs[jobID] = nil
        published.remove(jobID)
        for frame in manifest.frames {
            frames[frame.frameID] = nil
        }
    }

    func insert(_ frame: StoredSpoolFrame) {
        registrations[frame.id] = frame.registration
        frames[frame.id] = frame
    }

    func insert(_ manifest: SegmentJobManifest) {
        jobs[manifest.jobID] = manifest
    }

    func manifest(id: UUID) -> SegmentJobManifest? {
        jobs[id]
    }

    var firstManifest: SegmentJobManifest? {
        jobs.values.first
    }

    var jobCount: Int {
        jobs.count
    }

    func commits() -> [SegmentJobCommit] {
        committed
    }
}
