import ComposableArchitecture
@testable import ElapseRecorder
import Foundation
import XCTest

final class AppFeatureWhitelistTests: XCTestCase {
    @MainActor
    func testAddingAndRemovingWhitelistEntryPersistsNormalizedChanges() async {
        let savedConfigs = LockIsolated([[WhitelistedAppConfig]]())
        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.whitelistConfigurationClient.save = { configs in
                savedConfigs.withValue { $0.append(configs) }
            }
        }

        let expectedConfig = WhitelistedAppConfig(
            bundleIdentifier: "com.example.CaptureMe",
            displayName: "Capture Me",
            captureInterval: 3,
            isEnabled: true
        )

        var submitted = expectedConfig
        submitted.displayName = "  Capture Me  "
        await store.send(.addWhitelistConfigsButtonTapped([submitted])) {
            $0.whitelistConfigs = [expectedConfig]
        }
        await store.receive(.captureEngine(.whitelistUpdated([expectedConfig])))
        await store.finish()

        await store.send(.removeWhitelistButtonTapped(expectedConfig.bundleIdentifier)) {
            $0.whitelistConfigs = []
        }
        await store.receive(.captureEngine(.whitelistUpdated([])))
        await store.finish()

        XCTAssertEqual(savedConfigs.value, [[expectedConfig], []])
    }

    @MainActor
    func testAddingRunningApplicationUsesCurrentRunningAppMetadata() async {
        let savedConfigs = LockIsolated([[WhitelistedAppConfig]]())
        let application = RunningApplication(
            bundleIdentifier: "com.example.RunningApp",
            displayName: "Running App",
            processIdentifier: 42
        )
        var state = AppFeature.State()
        state.defaultCaptureInterval = 7

        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.whitelistConfigurationClient.save = { configs in
                savedConfigs.withValue { $0.append(configs) }
            }
        }
        await store.send(.captureEngine(.runningApplicationRegistered(application))) {
            $0.captureEngine.runningApplications = [application.id: application]
        }

        let expectedConfig = WhitelistedAppConfig(
            bundleIdentifier: application.bundleIdentifier,
            displayName: application.displayName,
            captureInterval: 7,
            isEnabled: true
        )

        await store.send(.addRunningApplicationButtonTapped(application.bundleIdentifier)) {
            $0.whitelistConfigs = [expectedConfig]
        }
        await store.receive(.captureEngine(.whitelistUpdated([expectedConfig])))
        await store.finish()

        XCTAssertEqual(savedConfigs.value, [[expectedConfig]])
    }

    @MainActor
    func testAddingMultipleWhitelistConfigsPersistsChanges() async {
        let savedConfigs = LockIsolated([[WhitelistedAppConfig]]())
        let firstConfig = WhitelistedAppConfig(
            bundleIdentifier: "com.example.FirstApp",
            displayName: "First App",
            captureInterval: 5,
            isEnabled: true
        )
        let secondConfig = WhitelistedAppConfig(
            bundleIdentifier: "com.example.SecondApp",
            displayName: "Second App",
            captureInterval: 9,
            isEnabled: true
        )

        let store = TestStore(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.whitelistConfigurationClient.save = { configs in
                savedConfigs.withValue { $0.append(configs) }
            }
        }

        await store.send(.addWhitelistConfigsButtonTapped([firstConfig, secondConfig])) {
            $0.whitelistConfigs = [firstConfig, secondConfig]
        }
        await store.receive(.captureEngine(.whitelistUpdated([firstConfig, secondConfig])))
        await store.finish()

        XCTAssertEqual(savedConfigs.value, [[firstConfig, secondConfig]])
    }

    @MainActor
    func testWhitelistEnableAndIntervalChangesPersistAndUpdateCaptureEngine() async {
        let savedConfigs = LockIsolated([[WhitelistedAppConfig]]())
        let config = WhitelistedAppConfig(
            bundleIdentifier: "com.example.ToggleApp",
            displayName: "Toggle App",
            captureInterval: 5,
            isEnabled: true
        )
        var state = AppFeature.State()
        state.whitelistConfigs = [config]

        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.whitelistConfigurationClient.save = { configs in
                savedConfigs.withValue { $0.append(configs) }
            }
        }

        let disabledConfig = WhitelistedAppConfig(
            bundleIdentifier: config.bundleIdentifier,
            displayName: config.displayName,
            captureInterval: 5,
            isEnabled: false
        )
        await store.send(.whitelistEnabledChanged(config.bundleIdentifier, false)) {
            $0.whitelistConfigs = [disabledConfig]
        }
        await store.receive(.captureEngine(.whitelistUpdated([disabledConfig])))
        await store.finish()

        let updatedConfig = WhitelistedAppConfig(
            bundleIdentifier: config.bundleIdentifier,
            displayName: config.displayName,
            captureInterval: 12,
            isEnabled: false
        )
        await store.send(.whitelistIntervalChanged(config.bundleIdentifier, 12)) {
            $0.whitelistConfigs = [updatedConfig]
        }
        await store.receive(.captureEngine(.whitelistUpdated([updatedConfig])))
        await store.finish()

        XCTAssertEqual(savedConfigs.value, [[disabledConfig], [updatedConfig]])
    }

    @MainActor
    func testViewerAppWhitelistActionsPersistChanges() async {
        let savedConfigs = LockIsolated([[WhitelistedAppConfig]]())
        let config = WhitelistedAppConfig(
            bundleIdentifier: "com.example.ViewerApp",
            displayName: "Viewer App",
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
        var state = AppFeature.State()
        state.whitelistConfigs = [config]
        state.defaultCaptureInterval = 9
        let applied = LockIsolated([[WhitelistedAppConfig]]())
        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.whitelistConfigurationClient.save = { configs in
                savedConfigs.withValue { $0.append(configs) }
            }
            $0.recordingServiceClient.applyWhitelist = { configs in
                applied.withValue { $0.append(configs) }
            }
        }

        await store.send(.removeWhitelistButtonTapped(app.id)) { $0.whitelistConfigs = [] }
        await store.receive(.captureEngine(.whitelistUpdated([])))
        await store.finish()

        let readdedConfig = WhitelistedAppConfig(
            bundleIdentifier: app.bundleIdentifier,
            displayName: app.displayName,
            captureInterval: 9,
            isEnabled: true
        )
        await store.send(.addViewerAppToWhitelistButtonTapped(app)) { $0.whitelistConfigs = [readdedConfig] }
        await store.receive(.captureEngine(.whitelistUpdated([readdedConfig])))
        await store.finish()
        XCTAssertEqual(savedConfigs.value, [[], [readdedConfig]])
        XCTAssertEqual(applied.value, [[], [readdedConfig]])
    }
}
