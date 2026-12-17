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
        state.captureEngine.whitelist = [config.bundleIdentifier: config]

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
        }
        store.exhaustivity = .off

        await store.send(.deleteViewerAppButtonTapped(app))
        await store.receive(.captureEngine(.whitelistUpdated([])))
        await store.receive(.viewer(.refresh))
        await store.receive(.viewer(.appsLoaded([])))
        XCTAssertEqual(store.state.whitelistConfigs, [])
        XCTAssertEqual(store.state.captureEngine.whitelist, [:])

        XCTAssertEqual(savedConfigs.value, [[]])
        XCTAssertEqual(deletedCaptureApps.value, [app.bundleIdentifier])
        XCTAssertNil(store.state.viewer.storageOperation)
    }

    @MainActor
    func testDeleteAllWaitsForMatchingCloseAndCannotRaceAnExport() async {
        let app = AppCaptureSummary(bundleIdentifier: "paint", displayName: "Paint", sessionCount: 1, screenshotCount: 2, lastCapturedAt: nil)
        let config = WhitelistedAppConfig(bundleIdentifier: app.id, displayName: app.displayName, captureInterval: 1, isEnabled: true)
        var state = AppFeature.State()
        state.whitelistConfigs = [config]
        state.captureEngine.activeSessions[app.id] = .init(
            application: RunningApplication(bundleIdentifier: app.id, displayName: app.displayName, processIdentifier: 10),
            config: config,
            session: CaptureSession(id: UUID(), bundleIdentifier: app.id, displayName: app.displayName, processIdentifier: 10, startedAt: .now)
        )
        let deleted = LockIsolated<[Set<String>]>([])
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.whitelistConfigurationClient.save = { _ in }
            $0.maintenanceServiceClient.deleteBefore = { _, ids, _ in
                deleted.withValue { $0.append(ids) }
                return 1
            }
            $0.persistenceClient.apps = { [] }
        }
        store.exhaustivity = .off
        await store.send(.deleteViewerAppButtonTapped(app))
        await store.receive(.captureEngine(.whitelistUpdated([])))
        await store.send(.captureEngine(.sessionClosed("another"))).finish()
        XCTAssertTrue(deleted.value.isEmpty)
        XCTAssertEqual(store.state.viewer.storageOperation, .waitingForSessionEnd(app.id))
        await store.send(.captureEngine(.sessionClosed(app.id))).finish()
        await store.skipReceivedActions()
        XCTAssertEqual(deleted.value, [[app.id]])
        XCTAssertNil(store.state.viewer.storageOperation)

        state.viewer.exportPhase = .preparing
        let exporting = TestStore(initialState: state) { AppFeature() }
        await exporting.send(.deleteViewerAppButtonTapped(app))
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
        await store.send(.deleteViewerAppButtonTapped(app)).finish()
        await store.skipReceivedActions()
        XCTAssertEqual(store.state.whitelistConfigs, state.whitelistConfigs)
        XCTAssertEqual(store.state.viewer.selectedBundleIdentifier, app.id)
        XCTAssertEqual(store.state.viewer.errorMessage, failure.localizedDescription)
        XCTAssertNil(store.state.viewer.storageOperation)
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
        let session = CaptureSession(
            id: UUID(),
            bundleIdentifier: application.bundleIdentifier,
            displayName: application.displayName,
            processIdentifier: application.processIdentifier,
            startedAt: Date(timeIntervalSince1970: 100)
        )
        let record = ScreenshotRecord(
            id: UUID(),
            windowID: UUID(),
            sessionID: session.id,
            capturedAt: Date(timeIntervalSince1970: 101),
            fileURL: URL(filePath: "/tmp/frame.heic"),
            fileSizeBytes: 1
        )
        var state = AppFeature.State()
        state.captureEngine.activeSessions[application.bundleIdentifier] = .init(
            application: application,
            config: config,
            session: session
        )
        state.viewer.apps = [.init(bundleIdentifier: application.bundleIdentifier, displayName: application.displayName,
                                   sessionCount: 1, screenshotCount: 2, lastCapturedAt: session.startedAt)]
        let store = TestStore(initialState: state) {
            AppFeature()
        }

        await store.send(.captureEngine(.screenshotRecorded(record)))
        await store.receive(
            .viewer(.captureScreenshotRecorded(record, bundleIdentifier: application.bundleIdentifier))
        ) {
            $0.viewer.apps[0].screenshotCount = 3
            $0.viewer.apps[0].lastCapturedAt = record.capturedAt
            $0.viewer.apps[0].sizeBytes = record.fileSizeBytes
        }
    }

    @MainActor
    func testCaptureSessionEventsRefreshViewerAndRunMaintenance() async {
        let maintenanceRuns = LockIsolated(0)
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.persistenceClient.apps = { [] }
            $0.maintenanceServiceClient.recover = { _ in }
            $0.maintenanceServiceClient.enforceRetention = { _, _, _ in
                maintenanceRuns.withValue { $0 += 1 }
                return 0
            }
        }
        store.exhaustivity = .off

        await store.send(.captureEngine(.sessionClosed("com.example.App")))
        await store.skipReceivedActions()
        XCTAssertEqual(maintenanceRuns.value, 1)
    }
}
