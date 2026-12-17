import ComposableArchitecture
import Foundation

struct AppFeature: Reducer {
    @ObservableState
    struct State: Equatable {
        var captureEngine = CaptureEngineFeature.State()
        var viewer = ViewerFeature.State()
        var hasStarted = false
        /// Correlates the service event with the compatibility screenshotRecorded action emitted
        /// by CaptureEngineFeature, including recovery frames whose session is no longer active.
        var committedFrameBundleIdentifiers: [UUID: String] = [:]
        var whitelistConfigs: [WhitelistedAppConfig] = []
        var draftBundleIdentifier = "com.apple.TextEdit"
        var draftDisplayName = "TextEdit"
        var draftIntervalSeconds = 5.0
        var whitelistError: String?
        var captureRootError: String?
    }

    @CasePathable
    enum Action: Equatable {
        case task
        case captureEngine(CaptureEngineFeature.Action)
        case viewer(ViewerFeature.Action)
        case maintenanceRequested
        case maintenanceFinished(deletedSessionCount: Int)
        case maintenanceFailed(String)
        case draftBundleIdentifierChanged(String)
        case draftDisplayNameChanged(String)
        case draftIntervalSecondsChanged(Double)
        case addDraftWhitelistButtonTapped
        case addRunningApplicationButtonTapped(String)
        case addWhitelistConfigsButtonTapped([WhitelistedAppConfig])
        case removeWhitelistButtonTapped(String)
        case whitelistEnabledChanged(String, Bool)
        case whitelistIntervalChanged(String, Double)
        case whitelistCaptureModeChanged(String, CaptureMode)
        case requestCapturePermissionButtonTapped
        case revealCaptureRootButtonTapped
        case captureRootRevealFailed(String)
        case refreshRunningApplicationsButtonTapped
        case refreshViewerButtonTapped
        case removeViewerAppFromWhitelistButtonTapped(AppCaptureSummary)
        case addViewerAppToWhitelistButtonTapped(AppCaptureSummary)
        case deleteViewerAppButtonTapped(AppCaptureSummary)
        case appRemovalPrepared(String)
        case savedWhitelistLoaded([WhitelistedAppConfig])
        case whitelistSaveFailed(String)
    }

    @Dependency(\.fileRevealClient) private var fileReveal
    @Dependency(\.fileStorageClient) private var fileStorage
    @Dependency(\.persistenceClient) private var persistence
    @Dependency(\.storageCoordinatorClient) private var storageCoordinator
    @Dependency(\.maintenanceServiceClient) private var maintenance
    @Dependency(\.capturePreferencesClient) private var preferences
    @Dependency(\.dateClient) private var date
    @Dependency(\.whitelistConfigurationClient) private var whitelistConfiguration

    var body: some Reducer<State, Action> {
        Scope(state: \.captureEngine, action: \.captureEngine) {
            CaptureEngineFeature()
        }

        Scope(state: \.viewer, action: \.viewer) {
            ViewerFeature()
        }

        Reduce { state, action in
            switch action {
            case .task:
                guard !state.hasStarted else { return .none }
                state.hasStarted = true

                let whitelistConfiguration = whitelistConfiguration
                return .merge(
                    .send(.captureEngine(.task)),
                    .send(.viewer(.task)),
                    .send(.maintenanceRequested),
                    .run { send in
                        do {
                            try await send(.savedWhitelistLoaded(await whitelistConfiguration.load()))
                        } catch {
                            await send(.whitelistSaveFailed(error.localizedDescription))
                        }
                    }
                )

            case let .captureEngine(.sessionClosed(bundleIdentifier)):
                if state.viewer.storageOperation == .waitingForSessionEnd(bundleIdentifier) {
                    state.viewer.storageOperation = .deletingApp
                    return .merge(deleteAppCaptures(bundleIdentifier), .send(.maintenanceRequested))
                }
                return .merge(.send(.viewer(.refresh)), .send(.maintenanceRequested))

            case let .captureEngine(.recordingServiceEvent(.frameCommitted(handle, record))):
                state.committedFrameBundleIdentifiers[record.id] = handle.bundleIdentifier
                return .none

            case let .captureEngine(.recordingServiceEvent(.segmentCommitted(handle, _, frameIDs, _))):
                return .send(.viewer(.segmentCommitted(handle: handle, frameIDs: frameIDs)))

            case let .captureEngine(.screenshotRecorded(record)):
                let bundleIdentifier = state.committedFrameBundleIdentifiers.removeValue(forKey: record.id)
                    ?? state.captureEngine.activeSessions.first(where: {
                        $0.value.session.id == record.sessionID
                    })?.key
                guard let bundleIdentifier else { return .none }
                return .send(.viewer(.captureScreenshotRecorded(record, bundleIdentifier: bundleIdentifier)))

            case let .captureEngine(.captureUnavailableRecorded(record)):
                return .send(.viewer(.captureUnavailableRecorded(record)))

            case .captureEngine(.sessionOpened):
                return .send(.viewer(.refresh))

            case .maintenanceRequested:
                let maintenance = maintenance
                let environment = MaintenanceEnvironment(
                    persistence: persistence,
                    fileStorage: fileStorage,
                    storageCoordinator: storageCoordinator
                )
                let policyProvider = preferences.retentionPolicy
                let policy = policyProvider()
                let now = date.now()
                return .run { send in
                    await maintenance.startDailyRetention(environment, policyProvider)
                    do {
                        try await maintenance.recover(environment)
                        let count = try await maintenance.enforceRetention(policy, now, environment)
                        await send(.maintenanceFinished(deletedSessionCount: count))
                    } catch {
                        await send(.maintenanceFailed(error.localizedDescription))
                    }
                }

            case let .maintenanceFinished(deletedSessionCount):
                return deletedSessionCount > 0 ? .send(.viewer(.refresh)) : .none

            case let .maintenanceFailed(message):
                return .send(.viewer(.loadingFailed(message)))

            case let .viewer(.appsLoaded(apps)):
                // An app with no recordings still has a selectable capture inspector.
                if let selected = state.viewer.selectedBundleIdentifier,
                   !apps.contains(where: { $0.id == selected }),
                   !state.whitelistConfigs.contains(where: { $0.id == selected })
                {
                    state.viewer.clearSelection()
                }
                return .none

            case .captureEngine, .viewer:
                return .none

            case let .draftBundleIdentifierChanged(bundleIdentifier):
                state.draftBundleIdentifier = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
                return .none

            case let .draftDisplayNameChanged(displayName):
                state.draftDisplayName = displayName
                return .none

            case let .draftIntervalSecondsChanged(interval):
                state.draftIntervalSeconds = interval.sanitizedCaptureInterval
                return .none

            case .addDraftWhitelistButtonTapped:
                guard state.canAddDraftWhitelist else { return .none }
                state.upsertWhitelistConfig(state.draftWhitelistedAppConfig)
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .addRunningApplicationButtonTapped(bundleIdentifier):
                guard let application = state.captureEngine.runningApplications[bundleIdentifier] else {
                    return .none
                }
                let existing = state.whitelistConfigs.first { $0.bundleIdentifier == bundleIdentifier }
                state.upsertWhitelistConfig(
                    WhitelistedAppConfig(
                        bundleIdentifier: application.bundleIdentifier,
                        displayName: existing?.displayName ?? application.displayName,
                        captureInterval: existing?.captureInterval ?? state.draftIntervalSeconds,
                        isEnabled: true
                    )
                )
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .addWhitelistConfigsButtonTapped(configs):
                guard !configs.isEmpty else { return .none }
                for config in configs {
                    state.upsertWhitelistConfig(config)
                }
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .removeWhitelistButtonTapped(bundleIdentifier):
                state.whitelistConfigs.removeAll { $0.bundleIdentifier == bundleIdentifier }
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .whitelistEnabledChanged(bundleIdentifier, isEnabled):
                state.updateWhitelistConfig(bundleIdentifier) {
                    $0.isEnabled = isEnabled
                }
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .whitelistIntervalChanged(bundleIdentifier, interval):
                state.updateWhitelistConfig(bundleIdentifier) {
                    $0.captureInterval = interval.sanitizedCaptureInterval
                }
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .whitelistCaptureModeChanged(bundleIdentifier, captureMode):
                state.updateWhitelistConfig(bundleIdentifier) {
                    $0.captureMode = captureMode
                    $0.isEnabled = captureMode == .auto
                }
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case .requestCapturePermissionButtonTapped:
                return .send(.captureEngine(.requestPermissionButtonTapped))

            case .revealCaptureRootButtonTapped:
                state.captureRootError = nil
                let fileReveal = fileReveal
                let fileStorage = fileStorage
                return .run { send in
                    do {
                        try await fileReveal.reveal(fileStorage.captureRoot())
                    } catch {
                        await send(.captureRootRevealFailed(error.localizedDescription))
                    }
                }

            case let .captureRootRevealFailed(message):
                state.captureRootError = message
                return .none

            case .refreshRunningApplicationsButtonTapped:
                return .send(.captureEngine(.refreshRunningApplications))

            case .refreshViewerButtonTapped:
                return .send(.viewer(.refresh))

            case let .removeViewerAppFromWhitelistButtonTapped(app):
                state.whitelistConfigs.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .addViewerAppToWhitelistButtonTapped(app):
                state.upsertWhitelistConfig(
                    WhitelistedAppConfig(
                        bundleIdentifier: app.bundleIdentifier,
                        displayName: app.displayName,
                        captureInterval: state.draftIntervalSeconds,
                        isEnabled: true
                    )
                )
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .deleteViewerAppButtonTapped(app):
                guard !state.viewer.isExporting, state.viewer.storageOperation == nil else { return .none }
                state.viewer.storageOperation = .deletingApp
                guard state.whitelistConfigs.contains(where: { $0.id == app.id }) else {
                    return .send(.appRemovalPrepared(app.id))
                }
                let remaining = state.whitelistConfigs.filter { $0.id != app.id }
                let whitelistConfiguration = whitelistConfiguration
                return .run { send in
                    do {
                        try await whitelistConfiguration.save(remaining)
                        await send(.appRemovalPrepared(app.id))
                    } catch {
                        await send(.viewer(.storageOperationFailed(error.localizedDescription)))
                    }
                }

            case let .appRemovalPrepared(bundleIdentifier):
                state.whitelistConfigs.removeAll { $0.id == bundleIdentifier }
                state.whitelistError = nil
                let stop = Effect<Action>.send(.captureEngine(.whitelistUpdated(state.whitelistConfigs)))
                // The close event follows the last in-flight capture, spool flush and database close.
                // Taking a maintenance lease before then would block the very flush we need.
                if state.captureEngine.activeSessions[bundleIdentifier] != nil {
                    state.viewer.storageOperation = .waitingForSessionEnd(bundleIdentifier)
                    return stop
                }
                return .merge(stop, deleteAppCaptures(bundleIdentifier))

            case let .savedWhitelistLoaded(configs):
                state.setWhitelistConfigs(configs)
                if let config = state.whitelistConfigs.first {
                    state.draftBundleIdentifier = config.bundleIdentifier
                    state.draftDisplayName = config.displayName
                    state.draftIntervalSeconds = config.captureInterval
                }
                return .send(.captureEngine(.whitelistUpdated(state.whitelistConfigs)))

            case let .whitelistSaveFailed(message):
                state.whitelistError = message
                return .none
            }
        }
    }

    private func persistWhitelist(_ configs: [WhitelistedAppConfig]) -> Effect<Action> {
        let whitelistConfiguration = whitelistConfiguration
        return .merge(
            .send(.captureEngine(.whitelistUpdated(configs))),
            .run { send in
                do {
                    try await whitelistConfiguration.save(configs)
                } catch {
                    await send(.whitelistSaveFailed(error.localizedDescription))
                }
            }
        )
    }

    private func deleteAppCaptures(_ bundleIdentifier: String) -> Effect<Action> {
        let maintenance = maintenance
        let environment = MaintenanceEnvironment(persistence: persistence, fileStorage: fileStorage, storageCoordinator: storageCoordinator)
        return .run { send in
            do {
                let count = try await maintenance.deleteBefore(.distantFuture, [bundleIdentifier], environment)
                await send(.viewer(.bulkDeleteFinished(deletedSessionCount: count)))
            } catch {
                await send(.viewer(.storageOperationFailed(error.localizedDescription)))
            }
        }
    }
}

extension AppFeature.State {
    var draftWhitelistedAppConfig: WhitelistedAppConfig {
        WhitelistedAppConfig(
            bundleIdentifier: draftBundleIdentifier,
            displayName: draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? draftBundleIdentifier
                : draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            captureInterval: draftIntervalSeconds,
            isEnabled: true
        )
    }

    var canAddDraftWhitelist: Bool {
        !draftBundleIdentifier.isEmpty
    }

    mutating func setWhitelistConfigs(_ configs: [WhitelistedAppConfig]) {
        whitelistConfigs = Self.normalizedWhitelistConfigs(configs)
    }

    mutating func upsertWhitelistConfig(_ config: WhitelistedAppConfig) {
        let normalized = Self.normalizedWhitelistConfigs([config])
        guard let config = normalized.first else { return }

        if let index = whitelistConfigs.firstIndex(where: { $0.bundleIdentifier == config.bundleIdentifier }) {
            whitelistConfigs[index] = config
        } else {
            whitelistConfigs.append(config)
        }
        setWhitelistConfigs(whitelistConfigs)
    }

    mutating func updateWhitelistConfig(
        _ bundleIdentifier: String,
        _ update: (inout WhitelistedAppConfig) -> Void
    ) {
        guard let index = whitelistConfigs.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) else {
            return
        }

        update(&whitelistConfigs[index])
        setWhitelistConfigs(whitelistConfigs)
    }

    private static func normalizedWhitelistConfigs(_ configs: [WhitelistedAppConfig]) -> [WhitelistedAppConfig] {
        var order: [String] = []
        var configsByBundleIdentifier: [String: WhitelistedAppConfig] = [:]

        for config in configs {
            let bundleIdentifier = config.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !bundleIdentifier.isEmpty else { continue }

            if configsByBundleIdentifier[bundleIdentifier] == nil {
                order.append(bundleIdentifier)
            }

            configsByBundleIdentifier[bundleIdentifier] = WhitelistedAppConfig(
                bundleIdentifier: bundleIdentifier,
                displayName: config.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? bundleIdentifier
                    : config.displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                captureInterval: config.captureInterval.sanitizedCaptureInterval,
                captureMode: config.captureMode,
                isEnabled: config.isEnabled
            )
        }

        return order.compactMap { configsByBundleIdentifier[$0] }
    }
}

extension TimeInterval {
    var sanitizedCaptureInterval: TimeInterval {
        min(3600, max(1, self))
    }
}
