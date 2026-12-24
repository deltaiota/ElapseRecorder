import ComposableArchitecture
@testable import ElapseRecorder
import Foundation
import XCTest

final class AppFeatureCaptureEventsTests: XCTestCase {
    @MainActor
    func testDeletingViewerAppRemovesWhitelistFilesAndMetadataThenRefreshes() async {
        let config = WhitelistedAppConfig(
            bundleIdentifier: "com.example.DeleteApp",
            displayName: "Delete App",
            captureInterval: 5,
            isEnabled: true
        )
        let app = AppCaptureSummary(
            bundleIdentifier: config.bundleIdentifier,
            displayName: config.displayName,
            sessionCount: 2,
            screenshotCount: 10,
            lastCapturedAt: Date(timeIntervalSince1970: 100)
        )
        let savedConfigs = LockIsolated([[WhitelistedAppConfig]]())
        let deletedCaptureApps = LockIsolated<Set<String>>([])
        var state = AppFeature.State()
        state.whitelistConfigs = [config]
        state.viewer.apps = [app]
        let applied = LockIsolated([[WhitelistedAppConfig]]())

        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.maintenanceServiceClient.deleteBefore = { cutoff, apps, _ in
                XCTAssertEqual(cutoff, .distantFuture)
                deletedCaptureApps.setValue(apps)
                return 2
            }
            $0.persistenceClient.apps = { [] }
            $0.whitelistConfigurationClient.save = { configs in
                savedConfigs.withValue { $0.append(configs) }
            }
            $0.recordingServiceClient.applyWhitelist = { configs in
                applied.withValue { $0.append(configs) }
            }
        }
        store.exhaustivity = .off

        await store.send(.viewer(.storageRequested(.deleteApp(app.id)))).finish()
        await store.receive(.viewer(.appsLoaded([])))
        XCTAssertEqual(store.state.whitelistConfigs, [])
        XCTAssertTrue(store.state.viewer.apps.isEmpty)
        XCTAssertEqual(applied.value, [[]])

        XCTAssertEqual(savedConfigs.value, [[]])
        XCTAssertEqual(deletedCaptureApps.value, [app.bundleIdentifier])
        XCTAssertNil(store.state.viewer.storage.operation)
    }

    @MainActor
    func testDeleteAllWaitsForMatchingCloseAndCannotRaceAnExport() async {
        let app = AppCaptureSummary(bundleIdentifier: "paint", displayName: "Paint", sessionCount: 1, screenshotCount: 2, lastCapturedAt: nil)
        let config = WhitelistedAppConfig(bundleIdentifier: app.id, displayName: app.displayName, captureInterval: 1, isEnabled: true)
        var state = AppFeature.State()
        state.whitelistConfigs = [config]
        let handle = RecordingSessionHandle(sessionID: UUID(), bundleIdentifier: app.id, processIdentifier: 10, generation: 2)
        state.captureEngine.activeSessions[app.id] = .init(
            handle: handle,
            application: RunningApplication(bundleIdentifier: app.id, displayName: app.displayName, processIdentifier: 10),
            config: config,
            isCaptureInFlight: true,
            captureUnavailableReason: nil,
            pauseReason: nil
        )
        let deleted = LockIsolated<[Set<String>]>([])
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.whitelistConfigurationClient.save = { _ in }
            $0.date = .constant(.distantPast)
            $0.maintenanceServiceClient.deleteBefore = { _, ids, _ in
                deleted.withValue { $0.append(ids) }
                return 1
            }
            $0.persistenceClient.apps = { [] }
        }
        store.exhaustivity = .off
        await store.send(.viewer(.storageRequested(.deleteApp(app.id))))
        await store.receive(.captureEngine(.whitelistUpdated([])))
        let other = RecordingSessionHandle(sessionID: UUID(), bundleIdentifier: "another", processIdentifier: 8, generation: 1)
        let old = RecordingSessionHandle(sessionID: UUID(), bundleIdentifier: app.id, processIdentifier: 9, generation: 1)
        for unrelated in [other, old] {
            await store.send(.captureEngine(.recordingServiceEvent(.sessionClosed(unrelated, endedAt: .distantPast)))).finish()
            XCTAssertTrue(deleted.value.isEmpty)
            XCTAssertEqual(store.state.captureEngine.activeSessions[app.id]?.handle, handle)
        }
        XCTAssertEqual(store.state.viewer.storage.operation, .waitingForSessionEnd(handle))
        await store.send(.captureEngine(.recordingServiceEvent(.sessionClosed(handle, endedAt: .now)))).finish()
        await store.skipReceivedActions()
        XCTAssertEqual(deleted.value, [[app.id]])
        XCTAssertNil(store.state.viewer.storage.operation)

        state.viewer.export.phase = .preparing
        let exporting = TestStore(initialState: state) { AppFeature() }
        await exporting.send(.viewer(.storageRequested(.deleteApp(app.id))))
    }

    @MainActor
    func testWhitelistWriteFailureAbortsAppDeletionAndKeepsSelection() async {
        let app = AppCaptureSummary(bundleIdentifier: "paint", displayName: "Paint", sessionCount: 1, screenshotCount: 2, lastCapturedAt: nil)
        var state = AppFeature.State()
        state.whitelistConfigs = [.init(bundleIdentifier: app.id, displayName: app.displayName, captureInterval: 1, isEnabled: true)]
        state.viewer.selectedBundleIdentifier = app.id
        let failure = CocoaError(.fileWriteNoPermission)
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.whitelistConfigurationClient.save = { _ in throw failure }
            $0.maintenanceServiceClient.deleteBefore = { _, _, _ in XCTFail("Must keep captures"); return 0 }
            $0.persistenceClient.apps = { [] }
            $0.persistenceClient.sessions = { _ in [] }
        }
        store.exhaustivity = .off
        await store.send(.viewer(.storageRequested(.deleteApp(app.id)))).finish()
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.whitelistConfigs, state.whitelistConfigs)
        XCTAssertEqual(store.state.viewer.selectedBundleIdentifier, app.id)
        XCTAssertEqual(store.state.viewer.errorMessage, failure.localizedDescription)
        XCTAssertNil(store.state.viewer.storage.operation)
    }

    @MainActor
    func testRecordedScreenshotUpdatesViewerWithoutFullRefresh() async {
        let application = RunningApplication(
            bundleIdentifier: "com.example.ArtApp",
            displayName: "Art App",
            processIdentifier: 42
        )
        let config = WhitelistedAppConfig(
            bundleIdentifier: application.bundleIdentifier,
            displayName: application.displayName,
            captureInterval: 1,
            isEnabled: true
        )
        let handle = RecordingSessionHandle(
            sessionID: UUID(), bundleIdentifier: application.id, processIdentifier: application.processIdentifier, generation: 1
        )
        let record = ScreenshotRecord(
            id: UUID(),
            windowID: UUID(),
            sessionID: handle.sessionID,
            capturedAt: Date(timeIntervalSince1970: 101),
            fileURL: URL(filePath: "/tmp/frame.heic"),
            fileSizeBytes: 1
        )
        var state = AppFeature.State()
        state.captureEngine.activeSessions[application.id] = .init(
            handle: handle, application: application, config: config, isCaptureInFlight: false,
            captureUnavailableReason: .windowMinimized, pauseReason: nil
        )
        state.viewer.apps = [.init(bundleIdentifier: application.bundleIdentifier, displayName: application.displayName,
                                   sessionCount: 1, screenshotCount: 2, lastCapturedAt: Date(timeIntervalSince1970: 100))]
        let store = TestStore(initialState: state) {
            AppFeature()
        }

        // A delayed disk commit must not clear the live minimized state.
        await store.send(.captureEngine(.recordingServiceEvent(.frameCommitted(handle, record))))
        await store.receive(
            .viewer(.captureScreenshotRecorded(record, bundleIdentifier: application.bundleIdentifier))
        ) {
            $0.viewer.apps[0].screenshotCount = 3
            $0.viewer.apps[0].lastCapturedAt = record.capturedAt
            $0.viewer.apps[0].sizeBytes = record.fileSizeBytes
        }
    }

    @MainActor
    func testRecoveredFrameUpdatesItsAppEvenAfterTheRecordingClosed() async {
        let handle = RecordingSessionHandle(sessionID: UUID(), bundleIdentifier: "recovered", processIdentifier: 7, generation: 1)
        let record = ScreenshotRecord(id: UUID(), windowID: UUID(), sessionID: handle.sessionID, capturedAt: .distantPast,
                                      fileURL: URL(filePath: "/tmp/recovered.heic"), fileSizeBytes: 42)
        var state = AppFeature.State()
        state.viewer.apps = [.init(bundleIdentifier: handle.bundleIdentifier, displayName: "Recovered", sessionCount: 1,
                                   screenshotCount: 2, lastCapturedAt: Date(timeIntervalSince1970: 100))]
        let store = TestStore(initialState: state) { AppFeature() }
        await store.send(.captureEngine(.recordingServiceEvent(.frameCommitted(handle, record))))
        await store.receive(.viewer(.captureScreenshotRecorded(record, bundleIdentifier: handle.bundleIdentifier))) {
            $0.viewer.apps[0].screenshotCount = 3
            $0.viewer.apps[0].sizeBytes = 42
        }
    }

    @MainActor
    func testCaptureSessionEventsRefreshViewerAndRunMaintenance() async {
        let maintenanceRuns = LockIsolated(0)
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.persistenceClient.apps = { [] }
            $0.date = .constant(.distantPast)
            $0.maintenanceServiceClient.recover = { _ in }
            $0.maintenanceServiceClient.enforceRetention = { _, _, _ in
                maintenanceRuns.withValue { $0 += 1 }
                return 0
            }
        }
        store.exhaustivity = .off

        let handle = RecordingSessionHandle(sessionID: UUID(), bundleIdentifier: "com.example.App", processIdentifier: 1, generation: 1)
        await store.send(.captureEngine(.recordingServiceEvent(.sessionClosed(handle, endedAt: .now)))).finish()
        await store.skipReceivedActions()
        XCTAssertEqual(maintenanceRuns.value, 1)
    }
}
