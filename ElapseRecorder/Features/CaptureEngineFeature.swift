import ComposableArchitecture
import Foundation

struct CaptureEngineFeature: Reducer {
    @ObservableState
    struct State: Equatable {
        var runningApplications: [String: RunningApplication] = [:]
        var activeSessions: [String: RecordingSessionSnapshot] = [:]
        var permissionStatus: CapturePermissionStatus = .notDetermined
        var lastWorkspaceEvent: WorkspaceEvent?
        var recentDiagnostics: [CaptureDiagnostic] = []
        var storageDegradation: StorageDegradation?
        var schedulerDeadlineMissCount = 0
    }

    enum Action: Equatable {
        case task
        case requestPermissionButtonTapped
        case refreshRunningApplications
        case captureStart(String)
        case captureStop(String)
        case capturePause(String)
        case captureResume(String)
        case whitelistUpdated([WhitelistedAppConfig])
        case runningApplicationRegistered(RunningApplication)
        case recordingServiceEvent(RecordingServiceEvent)
    }

    @Dependency(\.recordingServiceClient) private var recordingService

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .task:
                return .run { [recordingService] send in
                    let events = await recordingService.start()
                    for await event in events {
                        await send(.recordingServiceEvent(event))
                    }
                }
                .cancellable(id: RecordingServiceSubscriptionID(), cancelInFlight: true)

            case .requestPermissionButtonTapped:
                return .run { [recordingService] _ in await recordingService.requestPermission() }

            case .refreshRunningApplications:
                return .run { [recordingService] _ in await recordingService.refreshRunningApplications() }

            case let .captureStart(bundleIdentifier):
                return .run { [recordingService] _ in await recordingService.startCapture(bundleIdentifier) }

            case let .captureStop(bundleIdentifier):
                return .run { [recordingService] _ in await recordingService.stopCapture(bundleIdentifier) }

            case let .capturePause(bundleIdentifier):
                return .run { [recordingService] _ in await recordingService.pauseCapture(bundleIdentifier) }

            case let .captureResume(bundleIdentifier):
                return .run { [recordingService] _ in await recordingService.resumeCapture(bundleIdentifier) }

            case let .whitelistUpdated(configs):
                return .run { [recordingService] _ in await recordingService.applyWhitelist(configs) }

            case let .runningApplicationRegistered(application):
                state.runningApplications[application.bundleIdentifier] = application
                return .run { [recordingService] _ in await recordingService.registerRunningApplication(application) }

            case let .recordingServiceEvent(event):
                state.apply(event)
                return .none
            }
        }
    }
}

private nonisolated struct RecordingServiceSubscriptionID: Hashable {}
