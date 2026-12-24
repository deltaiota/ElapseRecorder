import ComposableArchitecture
import Foundation

struct StorageFeature: Reducer {
    enum Request: Equatable {
        case changeLocation(URL?, moveExisting: Bool)
        case integritySweep
        case bulkDelete(before: Date, bundleIdentifiers: Set<String>)
        case enforceRetention
        case deleteSession(CaptureSessionSummary)
        case deleteApp(String)
    }

    enum Operation: Equatable {
        case integritySweep
        case waitingForSessionEnd(RecordingSessionHandle)
        case deletingApp
        case deletingSession
        case bulkDelete
        case retention
        case changeLocation
        case movingCaptures(Double?)
    }

    enum Feedback: Equatable {
        case integrity(StorageIntegrityResult)
        case sessionsRemoved(Int)
        case moved(remainingOriginals: Int)
        case failure(String)
    }

    @ObservableState
    struct State: Equatable {
        var operation: Operation?
        var feedback: Feedback?
    }

    @CasePathable
    enum Action: Equatable {
        case presented
        case maintenanceRequested
        case appRemovalPrepared(String, waitingFor: RecordingSessionHandle?)
        case moveProgress(Double)
        case locationChanged(remainingOriginals: Int)
        case integritySweepFinished(StorageIntegrityResult)
        case sessionsRemoved(Int)
        case sessionDeleted(UUID)
        case failed(String)
        case delegate(Delegate)
    }

    enum Delegate: Equatable {
        case prepareAppRemoval(String)
        case refresh
        case capturesMoved
        case sessionDeleted(UUID)
        case deletionFailed(String)
        case maintenanceFailed(String)
    }

    @Dependency(\.persistenceClient) private var persistence
    @Dependency(\.fileStorageClient) private var fileStorage
    @Dependency(\.storageCoordinatorClient) private var storageCoordinator
    @Dependency(\.maintenanceServiceClient) private var maintenance
    @Dependency(\.capturePreferencesClient) private var preferences
    @Dependency(\.date) private var date

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .presented:
                state.feedback = nil
                return .none

            case .maintenanceRequested:
                let policyProvider = preferences.retentionPolicy
                let policy = policyProvider()
                let now = date.now
                // Automatic maintenance is serialized by the service and never owns the sheet's operation.
                return perform { maintenance, environment, send in
                    await maintenance.startDailyRetention(environment, policyProvider)
                    try await maintenance.recover(environment)
                    let count = try await maintenance.enforceRetention(policy, now, environment)
                    if count > 0 { await send(.delegate(.refresh)) }
                } onFailure: { .delegate(.maintenanceFailed($0)) }

            case let .appRemovalPrepared(bundleIdentifier, handle):
                // Taking a maintenance lease before the last capture flush would block that flush.
                if let handle {
                    state.operation = .waitingForSessionEnd(handle)
                    return .none
                }
                state.operation = .deletingApp
                return deleteBefore(.distantFuture, bundleIdentifiers: [bundleIdentifier])

            case let .moveProgress(fraction):
                state.operation = .movingCaptures(fraction)
                return .none

            case let .locationChanged(remaining):
                defer { state.operation = nil }
                guard case .movingCaptures = state.operation else { return .none }
                state.feedback = .moved(remainingOriginals: remaining)
                return .send(.delegate(.capturesMoved))

            case let .integritySweepFinished(result):
                state.operation = nil
                state.feedback = .integrity(result)
                return .send(.delegate(.refresh))

            case let .sessionsRemoved(count):
                let removingApp = state.operation == .deletingApp
                state.operation = nil
                state.feedback = removingApp ? nil : .sessionsRemoved(count)
                return removingApp || count > 0 ? .send(.delegate(.refresh)) : .none

            case let .sessionDeleted(id):
                state.operation = nil
                return .send(.delegate(.sessionDeleted(id)))

            case let .failed(message):
                defer { state.operation = nil }
                if state.operation == .deletingApp || state.operation == .deletingSession {
                    return .send(.delegate(.deletionFailed(message)))
                }
                state.feedback = .failure(message)
                return .none

            case .delegate:
                return .none
            }
        }
    }

    func start(_ request: Request, state: inout State) -> Effect<Action> {
        switch request {
        case let .deleteApp(bundleIdentifier):
            state.operation = .deletingApp
            return .send(.delegate(.prepareAppRemoval(bundleIdentifier)))

        case let .deleteSession(session):
            state.operation = .deletingSession
            return perform { maintenance, environment, send in
                _ = try await maintenance.deleteSessions([session.id], environment)
                await send(.sessionDeleted(session.id))
            }

        case let .changeLocation(directory, moveExisting):
            state.operation = moveExisting ? .movingCaptures(nil) : .changeLocation
            state.feedback = nil
            return perform { maintenance, environment, send in
                let remaining = try await maintenance.changeCaptureLocation(directory, moveExisting, environment) { fraction in
                    await send(.moveProgress(fraction))
                }
                await send(.locationChanged(remainingOriginals: remaining))
            }

        case .integritySweep:
            state.operation = .integritySweep
            state.feedback = nil
            return perform { maintenance, environment, send in
                try await send(.integritySweepFinished(await maintenance.integritySweep(environment)))
            }

        case let .bulkDelete(cutoff, bundleIdentifiers):
            guard !bundleIdentifiers.isEmpty else { return .none }
            state.operation = .bulkDelete
            state.feedback = nil
            return deleteBefore(cutoff, bundleIdentifiers: bundleIdentifiers)

        case .enforceRetention:
            let policy = preferences.retentionPolicy()
            guard policy.hasAnyLimit else { return .none }
            state.operation = .retention
            state.feedback = nil
            let now = date.now
            return perform { maintenance, environment, send in
                let count = try await maintenance.enforceRetention(policy, now, environment)
                await send(.sessionsRemoved(count))
            }
        }
    }

    private func deleteBefore(_ cutoff: Date, bundleIdentifiers: Set<String>) -> Effect<Action> {
        perform { maintenance, environment, send in
            let count = try await maintenance.deleteBefore(cutoff, bundleIdentifiers, environment)
            await send(.sessionsRemoved(count))
        }
    }

    private func perform(
        _ operation: @escaping @Sendable (MaintenanceServiceClient, MaintenanceEnvironment, Send<Action>) async throws -> Void,
        onFailure: @escaping @Sendable (String) -> Action = { .failed($0) }
    ) -> Effect<Action> {
        let maintenance = maintenance
        let environment = MaintenanceEnvironment(persistence: persistence, fileStorage: fileStorage, storageCoordinator: storageCoordinator)
        return .run { send in
            do {
                try await operation(maintenance, environment, send)
            } catch {
                await send(onFailure(error.localizedDescription))
            }
        }
    }
}
