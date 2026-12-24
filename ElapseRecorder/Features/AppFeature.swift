import ComposableArchitecture
import Foundation

struct AppFeature: Reducer {
    @ObservableState
    struct State: Equatable {
        var captureEngine = CaptureEngineFeature.State()
        var viewer = ViewerFeature.State()
        var hasStarted = false
        var whitelistConfigs: [WhitelistedAppConfig] = []
        var defaultCaptureInterval: TimeInterval = 5
        var whitelistError: String?
        var captureRootError: String?
    }

    @CasePathable
    enum Action: Equatable {
        case task
        case captureEngine(CaptureEngineFeature.Action)
        case viewer(ViewerFeature.Action)
        case addRunningApplicationButtonTapped(String)
        case addWhitelistConfigsButtonTapped([WhitelistedAppConfig])
        case removeWhitelistButtonTapped(String)
        case whitelistEnabledChanged(String, Bool)
        case whitelistIntervalChanged(String, Double)
        case whitelistCaptureModeChanged(String, CaptureMode)
        case revealCaptureRootButtonTapped
        case captureRootRevealFailed(String)
        case addViewerAppToWhitelistButtonTapped(AppCaptureSummary)
        case appRemovalPrepared(String)
        case savedWhitelistLoaded([WhitelistedAppConfig])
        case whitelistSaveFailed(String)
    }

    @Dependency(\.fileRevealClient) private var fileReveal
    @Dependency(\.fileStorageClient) private var fileStorage
    @Dependency(\.whitelistConfigurationClient) private var whitelistConfiguration

    var body: some Reducer<State, Action> {
        Scope(\.captureEngine, action: \.captureEngine) {
            CaptureEngineFeature()
        }

        Scope(\.viewer, action: \.viewer) {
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
                    .send(.viewer(.storage(.maintenanceRequested))),
                    .run { send in
                        do {
                            try await send(.savedWhitelistLoaded(await whitelistConfiguration.load()))
                        } catch {
                            await send(.whitelistSaveFailed(error.localizedDescription))
                        }
                    }
                )

            case let .captureEngine(.recordingServiceEvent(.sessionClosed(handle, _))):
                let update: ViewerFeature.Action = state.viewer.storage.operation == .waitingForSessionEnd(handle)
                    ? .storage(.appRemovalPrepared(handle.bundleIdentifier, waitingFor: nil))
                    : .refresh
                return .merge(.send(.viewer(update)), .send(.viewer(.storage(.maintenanceRequested))))

            case let .captureEngine(.recordingServiceEvent(.frameCommitted(handle, record))):
                return .send(.viewer(.captureScreenshotRecorded(record, bundleIdentifier: handle.bundleIdentifier)))

            case let .captureEngine(.recordingServiceEvent(.segmentCommitted(handle, _, frameIDs, _))):
                return .send(.viewer(.segmentCommitted(handle: handle, frameIDs: frameIDs)))

            case let .captureEngine(.recordingServiceEvent(.captureUnavailableRecorded(_, record))):
                return .send(.viewer(.captureUnavailableRecorded(record)))

            case .captureEngine(.recordingServiceEvent(.sessionOpened)):
                return .send(.viewer(.refresh))

            case let .viewer(.appsLoaded(apps)):
                // An app with no recordings still has a selectable capture inspector.
                if let selected = state.viewer.selectedBundleIdentifier,
                   !apps.contains(where: { $0.id == selected }),
                   !state.whitelistConfigs.contains(where: { $0.id == selected })
                {
                    state.viewer.clearSelection()
                }
                return .none

            case let .addRunningApplicationButtonTapped(bundleIdentifier):
                guard let application = state.captureEngine.runningApplications[bundleIdentifier] else {
                    return .none
                }
                let existing = state.whitelistConfigs.first { $0.bundleIdentifier == bundleIdentifier }
                state.upsertWhitelistConfig(
                    WhitelistedAppConfig(
                        bundleIdentifier: application.bundleIdentifier,
                        displayName: existing?.displayName ?? application.displayName,
                        captureInterval: existing?.captureInterval ?? state.defaultCaptureInterval,
                        isEnabled: true
                    )
                )
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .addWhitelistConfigsButtonTapped(configs):
                guard !configs.isEmpty else { return .none }
                state.setWhitelistConfigs(state.whitelistConfigs + configs)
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

            case let .addViewerAppToWhitelistButtonTapped(app):
                state.upsertWhitelistConfig(
                    WhitelistedAppConfig(
                        bundleIdentifier: app.bundleIdentifier,
                        displayName: app.displayName,
                        captureInterval: state.defaultCaptureInterval,
                        isEnabled: true
                    )
                )
                state.whitelistError = nil
                return persistWhitelist(state.whitelistConfigs)

            case let .viewer(.storage(.delegate(.prepareAppRemoval(bundleIdentifier)))):
                guard state.whitelistConfigs.contains(where: { $0.id == bundleIdentifier }) else {
                    return .send(.appRemovalPrepared(bundleIdentifier))
                }
                let remaining = state.whitelistConfigs.filter { $0.id != bundleIdentifier }
                return .run { [whitelistConfiguration] send in
                    do {
                        try await whitelistConfiguration.save(remaining)
                        await send(.appRemovalPrepared(bundleIdentifier))
                    } catch {
                        await send(.viewer(.storage(.failed(error.localizedDescription))))
                    }
                }

            case let .appRemovalPrepared(bundleIdentifier):
                state.whitelistConfigs.removeAll { $0.id == bundleIdentifier }
                state.whitelistError = nil
                let handle = state.captureEngine.activeSessions[bundleIdentifier]?.handle
                // Register the exact run we are waiting for before asking the service to stop it.
                return .concatenate(
                    .send(.viewer(.storage(.appRemovalPrepared(bundleIdentifier, waitingFor: handle)))),
                    .send(.captureEngine(.whitelistUpdated(state.whitelistConfigs)))
                )

            case .captureEngine, .viewer:
                return .none

            case let .savedWhitelistLoaded(configs):
                state.setWhitelistConfigs(configs)
                if let first = state.whitelistConfigs.first { state.defaultCaptureInterval = first.captureInterval }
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
}

extension AppFeature.State {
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
