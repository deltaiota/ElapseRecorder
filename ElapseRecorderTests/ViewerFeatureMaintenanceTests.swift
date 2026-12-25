import ComposableArchitecture
import CoreGraphics
@testable import ElapseRecorder
import Foundation
import XCTest

final class ViewerFeatureMaintenanceTests: XCTestCase {
    @MainActor
    func testIntegritySweepPrunesMissingRecordsAndOrphanFiles() async throws {
        let orphanURL = URL(filePath: "/captures/orphan.heic")
        let missingID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-0000000000A2"))

        let deletedRecordIDs = LockIsolated<[UUID]>([])
        let removedFileURLs = LockIsolated<[URL]>([])

        let store = TestStore(initialState: ViewerFeature.State()) {
            ViewerFeature()
        } withDependencies: {
            $0.maintenanceServiceClient.integritySweep = { _ in
                deletedRecordIDs.setValue([missingID])
                removedFileURLs.setValue([orphanURL])
                return StorageIntegrityResult(
                    removedRecordCount: 1,
                    removedFileCount: 1,
                    reclaimedBytes: 20
                )
            }
            $0.persistenceClient.apps = { [] }
        }
        store.exhaustivity = .off

        await store.send(.storageRequested(.integritySweep)) {
            $0.storage.operation = .integritySweep
        }
        await store.skipReceivedActions()

        XCTAssertEqual(deletedRecordIDs.value, [missingID])
        XCTAssertEqual(removedFileURLs.value, [orphanURL])
        XCTAssertEqual(
            store.state.storage.feedback,
            .integrity(StorageIntegrityResult(removedRecordCount: 1, removedFileCount: 1, reclaimedBytes: 20))
        )
        XCTAssertNil(store.state.storage.operation)
    }

    @MainActor
    func testBulkDeleteRemovesMatchingSessionsFilesAndRecords() async throws {
        let sessionID = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-0000000000B1"))
        let scope = Set(["com.example.Paint", "com.example.Draw"])
        let deletedSessionIDs = LockIsolated<[UUID]>([])
        let removedFileURLs = LockIsolated<[URL]>([])

        let store = TestStore(initialState: ViewerFeature.State()) {
            ViewerFeature()
        } withDependencies: {
            $0.maintenanceServiceClient.deleteBefore = { cutoff, bundleIdentifiers, _ in
                XCTAssertEqual(cutoff, Date(timeIntervalSince1970: 500))
                XCTAssertEqual(bundleIdentifiers, scope)
                deletedSessionIDs.setValue([sessionID])
                removedFileURLs.setValue([
                    URL(filePath: "/captures/1.heic"),
                    URL(filePath: "/captures/2.heic"),
                ])
                return 1
            }
            $0.persistenceClient.apps = { [] }
        }
        store.exhaustivity = .off

        await store.send(.storageRequested(.bulkDelete(before: Date(timeIntervalSince1970: 500), bundleIdentifiers: scope))) {
            $0.storage.operation = .bulkDelete
        }
        await store.skipReceivedActions()

        XCTAssertEqual(deletedSessionIDs.value, [sessionID])
        XCTAssertEqual(
            removedFileURLs.value,
            [URL(filePath: "/captures/1.heic"), URL(filePath: "/captures/2.heic")]
        )
        XCTAssertNil(store.state.storage.operation)
        XCTAssertEqual(store.state.storage.feedback, .sessionsRemoved(1))
    }

    @MainActor
    func testRetentionPrunesOldestByCountLimitOnly() async {
        // Three ended sessions, 5 screenshots each = 15 total; cap at 8 → delete the two oldest.
        let sessions: [CaptureSessionSummary] = (0 ..< 3).map { index -> CaptureSessionSummary in
            let id = UUID(uuidString: "00000000-0000-0000-0000-00000000C\(index)0\(index)")!
            return CaptureSessionSummary(
                id: id,
                bundleIdentifier: "com.example.App",
                displayName: "App",
                startedAt: Date(timeIntervalSince1970: TimeInterval(100 + index * 100)),
                endedAt: Date(timeIntervalSince1970: TimeInterval(150 + index * 100)),
                windowCount: 1,
                screenshotCount: 5,
                sizeBytes: 50
            )
        }
        let deleted = LockIsolated<[UUID]>([])

        let store = TestStore(initialState: ViewerFeature.State()) {
            ViewerFeature()
        } withDependencies: {
            $0.date = .constant(Date(timeIntervalSince1970: 10000))
            $0.capturePreferencesClient.retentionPolicy = {
                RetentionPolicy(maxAge: nil, maxTotalBytes: nil, maxScreenshotCount: 8)
            }
            $0.maintenanceServiceClient.enforceRetention = { policy, now, _ in
                let ids = policy.sessionIDsToPrune(
                    snapshot: RetentionSnapshot(
                        endedSessionsOldestFirst: sessions,
                        activeSizeBytes: 0,
                        activeFrameCount: 0
                    ),
                    now: now
                )
                deleted.setValue(ids)
                return ids.count
            }
            $0.persistenceClient.apps = { [] }
        }
        store.exhaustivity = .off

        await store.send(.storageRequested(.enforceRetention)) {
            $0.storage.operation = .retention
        }
        await store.skipReceivedActions()

        // Deleting the two oldest leaves 5 <= 8.
        XCTAssertEqual(deleted.value, [sessions[0].id, sessions[1].id])
        XCTAssertNil(store.state.storage.operation)
        XCTAssertEqual(store.state.storage.feedback, .sessionsRemoved(2))
    }

    @MainActor
    func testRetentionNoOpWhenPolicyDisabled() async {
        let store = TestStore(initialState: ViewerFeature.State()) {
            ViewerFeature()
        } withDependencies: {
            $0.capturePreferencesClient.retentionPolicy = { .none }
        }

        // With no active limits the request is ignored: no state change, no effects.
        await store.send(.storageRequested(.enforceRetention))
    }

    @MainActor
    func testEmptyScopeAndExportNeverStartDestructiveMaintenance() async {
        let store = TestStore(initialState: ViewerFeature.State()) { ViewerFeature() }
        await store.send(.storageRequested(.bulkDelete(before: .distantFuture, bundleIdentifiers: [])))

        var exporting = ViewerFeature.State()
        exporting.export.phase = .choosingDestination
        let busy = TestStore(initialState: exporting) { ViewerFeature() }
        await busy.send(.storageRequested(.changeLocation(nil, moveExisting: true)))
        await busy.send(.storageRequested(.bulkDelete(before: .distantFuture, bundleIdentifiers: ["com.example.Draw"])))
    }

    @MainActor
    func testMoveInvalidatesOldPreviewAndReloadsLibraryOnlyAfterSuccess() async {
        var initial = ViewerFeature.State()
        initial.preview = FramePreview(frameID: UUID(), item: .file(URL(filePath: "/previous/frame.heic")))
        let root = URL(filePath: "/new", directoryHint: .isDirectory)
        let store = TestStore(initialState: initial) { ViewerFeature() } withDependencies: {
            $0.maintenanceServiceClient.changeCaptureLocation = { destination, move, _, progress in
                XCTAssertEqual(destination, root)
                XCTAssertTrue(move)
                await progress(0.5)
                return 1
            }
            $0.persistenceClient.apps = { [] }
        }
        await store.send(.storageRequested(.changeLocation(root, moveExisting: true))) {
            $0.preview = nil
            $0.storage.operation = .movingCaptures(nil)
        }
        await store.receive(.storage(.moveProgress(0.5))) { $0.storage.operation = .movingCaptures(0.5) }
        await store.receive(.storage(.locationChanged(remainingOriginals: 1))) {
            $0.storage.operation = nil
            $0.storage.feedback = .moved(remainingOriginals: 1)
        }
        await store.receive(.storage(.delegate(.capturesMoved)))
        await store.receive(.appsLoaded([]))
    }

    @MainActor
    func testFailedMoveKeepsSourceSelectionAndShowsTheErrorOnlyInStorage() async {
        let selected = UUID()
        var initial = ViewerFeature.State()
        initial.selectedScreenshotIDs = [selected]
        let failure = CocoaError(.fileWriteOutOfSpace)
        let store = TestStore(initialState: initial) { ViewerFeature() } withDependencies: {
            $0.maintenanceServiceClient.changeCaptureLocation = { _, _, _, _ in throw failure }
            $0.persistenceClient.apps = { XCTFail("The original location is still authoritative"); return [] }
        }
        await store.send(.storageRequested(.changeLocation(nil, moveExisting: true))) {
            $0.storage.operation = .movingCaptures(nil)
        }
        await store.receive(.storage(.failed(failure.localizedDescription))) {
            $0.storage.operation = nil
            $0.storage.feedback = .failure(failure.localizedDescription)
        }
        XCTAssertEqual(store.state.selectedScreenshotIDs, [selected])
        XCTAssertNil(store.state.errorMessage)
    }

    @MainActor
    func testRetentionRefreshDoesNotQueryAnAlreadyDeletedSession() async {
        var initial = ViewerFeature.State()
        initial.storage.operation = .retention
        initial.selectedBundleIdentifier = "editor"
        initial.detail = .screenshots(.init(scope: .window(sessionID: UUID(), windowID: UUID())))
        let store = TestStore(initialState: initial) { ViewerFeature() } withDependencies: {
            $0.persistenceClient.apps = { [] }
            $0.persistenceClient.sessions = { _ in [] }
            $0.persistenceClient.windows = { _ in XCTFail("Deleted session"); return [] }
        }
        store.exhaustivity = .off
        await store.send(.storage(.sessionsRemoved(1))).finish()
        await store.skipReceivedActions()
        XCTAssertNil(store.state.selectedSessionID)
        XCTAssertNil(store.state.selectedWindowID)
        XCTAssertNil(store.state.errorMessage)
    }

    @MainActor
    func testBackgroundRecoveryFailureCannotReleaseAPendingAppDeletion() async {
        let handle = RecordingSessionHandle(sessionID: UUID(), bundleIdentifier: "editor", processIdentifier: 3, generation: 1)
        var initial = ViewerFeature.State()
        initial.storage.operation = .waitingForSessionEnd(handle)
        let failure = CocoaError(.fileReadNoSuchFile)
        let store = TestStore(initialState: initial) { ViewerFeature() } withDependencies: {
            $0.date = .constant(.distantPast)
            $0.maintenanceServiceClient.recover = { _ in throw failure }
            $0.persistenceClient.apps = { XCTFail("Failed recovery must not refresh the library"); return [] }
        }
        await store.send(.storage(.maintenanceRequested))
        await store.receive(.storage(.delegate(.maintenanceFailed(failure.localizedDescription)))) {
            $0.errorMessage = failure.localizedDescription
        }
        XCTAssertEqual(store.state.storage.operation, .waitingForSessionEnd(handle))
        XCTAssertNil(store.state.storage.feedback)
    }

    func testRetentionPolicySelectsByAgeAndSize() {
        let now = Date(timeIntervalSince1970: 10000)
        func session(_ number: Int, started: TimeInterval, bytes: Int) -> CaptureSessionSummary {
            CaptureSessionSummary(
                id: UUID(uuidString: "00000000-0000-0000-0000-0000000000D\(number)")!,
                bundleIdentifier: "b", displayName: "b",
                startedAt: Date(timeIntervalSince1970: started), endedAt: Date(timeIntervalSince1970: started + 1),
                windowCount: 1, screenshotCount: 1, sizeBytes: bytes
            )
        }
        let sessions = [
            session(0, started: 1000, bytes: 100), // oldest
            session(1, started: 5000, bytes: 100),
            session(2, started: 9000, bytes: 100), // newest
        ]

        // Age: keep only sessions newer than now-2000s (i.e. started > 8000) → prune 0 and 1.
        let ageOnly = RetentionPolicy(maxAge: 2000, maxTotalBytes: nil, maxScreenshotCount: nil)
        XCTAssertEqual(
            ageOnly.sessionIDsToPrune(endedSessionsOldestFirst: sessions, now: now),
            [sessions[0].id, sessions[1].id]
        )

        // Size: 300 total, cap 150 → delete oldest until <=150 (drop 0 then 1 → 100 left).
        let sizeOnly = RetentionPolicy(maxAge: nil, maxTotalBytes: 150, maxScreenshotCount: nil)
        XCTAssertEqual(
            sizeOnly.sessionIDsToPrune(endedSessionsOldestFirst: sessions, now: now),
            [sessions[0].id, sessions[1].id]
        )

        // No limits → nothing pruned.
        XCTAssertEqual(RetentionPolicy.none.sessionIDsToPrune(endedSessionsOldestFirst: sessions, now: now), [])
    }
}
