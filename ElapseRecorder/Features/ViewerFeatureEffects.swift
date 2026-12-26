import ComposableArchitecture
import Foundation

extension ViewerFeature {
    func refresh(_ state: State) -> Effect<Action> {
        var effects: [Effect<Action>] = [loadApps()]

        if let bundleIdentifier = state.selectedBundleIdentifier {
            // Retention or bulk deletion may have just removed the selected session. Reload
            // its children only after the session list confirms that it still exists.
            effects.append(loadSessions(bundleIdentifier: bundleIdentifier, refreshing: state.selectedSessionID))
            if let query = state.frameQuery, case .app = query.scope {
                effects.append(loadFramePage(query: query, position: .first))
            }
        }

        return .merge(effects)
    }

    func selectSessionListItem(_ selection: State.SessionListSelection?, state: inout State) -> Effect<Action> {
        guard selection != state.sessionListSelection, state.export.phase == nil else { return .none }
        switch selection {
        case .flat:
            guard let app = state.selectedBundleIdentifier else { return .none }
            let query = FrameQuery(scope: .app(bundleIdentifier: app))
            state.setDetail(.screenshots(query))
            return loadFramePage(query: query, position: .first)
        case let .session(id):
            return showTimeline(sessionID: id, state: &state)
        case nil:
            state.setDetail(nil)
            return .none
        }
    }

    func showTimeline(sessionID: UUID, state: inout State) -> Effect<Action> {
        state.setDetail(.timeline(sessionID: sessionID))
        guard state.sessionTimeline == nil else { return .none }
        return loadTimelineGraph(sessionID: sessionID, state: &state)
    }

    func selectWindow(
        _ windowID: UUID?,
        segment: WindowTitleSegment? = nil,
        state: inout State
    ) -> Effect<Action> {
        guard let sessionID = state.selectedSessionID else { return .none }
        let openingGallery = state.frameQuery == nil
        let scope = windowID.map { FrameQuery.Scope.window(sessionID: sessionID, windowID: $0) }
            ?? .session(id: sessionID)
        let query = FrameQuery(
            scope: scope,
            capturedAt: segment.map { $0.startedAt ... $0.endedAt },
            includesEnd: segment?.includesEnd ?? true
        )
        state.setDetail(.screenshots(query), segment: segment)
        let page = loadFramePage(query: query, position: .first)
        return openingGallery ? .merge(page, loadWindows(sessionID: sessionID)) : page
    }

    func loadFramePage(query: FrameQuery, position: FramePagePosition) -> Effect<Action> {
        .run { send in
            do {
                let page = try await persistence.framePage(query, position, 240)
                await send(.framePageLoaded(query: query, page: page, position: position))
            } catch {
                await send(.framePageFailed(query: query, message: error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.page, cancelInFlight: true)
    }

    func loadCadence(selection: FrameSelection) -> Effect<Action> {
        let loader = FramePageLoader(persistence: persistence)
        return .run { send in
            do {
                let average = try await loader.averageInterval(for: selection)
                await send(.cadenceLoaded(selection: selection, average: average))
            } catch {
                guard !Task.isCancelled else { return }
                await send(.cadenceLoaded(selection: selection, average: nil))
                await send(.loadingFailed(error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.cadence, cancelInFlight: true)
    }

    func loadApps() -> Effect<Action> {
        .run { send in
            do {
                let apps = try await persistence.apps()
                await send(.appsLoaded(apps))
            } catch {
                await send(.appsFailed(error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.apps, cancelInFlight: true)
    }

    func loadSessions(bundleIdentifier: String, refreshing: UUID? = nil) -> Effect<Action> {
        .run { send in
            do {
                let sessions = try await persistence.sessions(bundleIdentifier)
                await send(.sessionsLoaded(bundleIdentifier: bundleIdentifier, sessions: sessions, refreshing: refreshing))
            } catch {
                await send(.sessionsFailed(bundleIdentifier: bundleIdentifier, message: error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.sessions, cancelInFlight: true)
    }

    func loadWindows(sessionID: UUID) -> Effect<Action> {
        .run { send in
            do {
                let windows = try await persistence.windows(sessionID)
                await send(.windowsLoaded(sessionID: sessionID, windows: windows))
            } catch {
                await send(.loadingFailed(error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.windows, cancelInFlight: true)
    }

    func loadTimelineGraph(sessionID: UUID, state: inout State) -> Effect<Action> {
        state.isLoadingTimeline = true
        return .run { send in
            do {
                let timeline = try await persistence.sessionTimeline(sessionID)
                await send(.sessionTimelineLoaded(timeline))
            } catch {
                await send(.timelineFailed(sessionID: sessionID, message: error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.timeline, cancelInFlight: true)
    }
}
