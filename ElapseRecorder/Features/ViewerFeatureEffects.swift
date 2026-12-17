import ComposableArchitecture
import Foundation

extension ViewerFeature {
    func exportEffect(
        suggestedName: String,
        source: @escaping @Sendable () async throws -> ExportFrameStream
    ) -> Effect<Action> {
        let exporter = timelapseExport
        let panel = exportPanel
        let fileReveal = fileReveal
        let thumbnail = thumbnail
        let perceptualHash = perceptualHash
        let maintenance = maintenance

        return .run { send in
            await maintenance.withExportAccess {
                do {
                    let rawSource = try await source()
                    try Task.checkCancellation()
                    guard rawSource.count > 0 else {
                        await send(.exportCancelled)
                        return
                    }
                    let hashes = try await ExportFrameStreams.storedHashes(in: rawSource)
                    await send(.exportPanelOpened)
                    guard let selection = await panel.present(suggestedName, hashes, rawSource.selection.isExplicit) else {
                        await send(.exportCancelled)
                        return
                    }
                    try Task.checkCancellation()
                    await send(.exportPanelConfirmed)
                    let selectedSource = try await ExportFrameStreams.filtered(
                        source: rawSource,
                        storedHashes: hashes,
                        options: selection.options
                    ) { frame in
                        let image = try await thumbnail.thumbnail(frame.frameSource, 64)
                        return perceptualHash.hash(CapturedImage(cgImage: image))
                    }
                    try Task.checkCancellation()
                    guard selectedSource.count > 0 else {
                        await send(.exportCancelled)
                        return
                    }

                    var options = selection.options
                    let outputFrames = TimelapseExportRequest.outputFrameCount(
                        sourceFrames: selectedSource.count, interpolationFrames: options.interpolationFrames
                    )
                    if let seconds = selection.targetDurationSeconds {
                        options.framesPerSecond = ExportSelection.frameRate(outputFrames: outputFrames, targetSeconds: seconds)
                    }
                    let request = TimelapseExportRequest(
                        source: selectedSource,
                        destinationURL: selection.destinationURL,
                        codec: options.codec,
                        container: options.container,
                        framesPerSecond: options.framesPerSecond,
                        interpolationFrames: options.interpolationFrames,
                        maxOutputDimension: options.maxOutputDimension,
                        timestampOverlay: options.timestampOverlay
                    )
                    await send(.exportStarted(options: options, totalFrames: outputFrames))
                    for try await progress in exporter.export(request) {
                        await send(.exportProgressed(progress))
                    }
                    try Task.checkCancellation()
                    panel.remember(ExportPreset(options: options, targetDurationSeconds: selection.targetDurationSeconds))
                    await send(.exportCompleted(selection.destinationURL))
                    await fileReveal.reveal(selection.destinationURL)
                } catch is CancellationError {
                    await send(.exportCancelled)
                } catch {
                    await send(.exportFailed(error.localizedDescription))
                }
            }
        }
        .cancellable(id: CancelID.export)
    }

    func refresh(_ state: State) -> Effect<Action> {
        var effects: [Effect<Action>] = [loadApps()]

        if let bundleIdentifier = state.selectedBundleIdentifier {
            // Retention or bulk deletion may have just removed the selected session. Reload
            // its children only after the session list confirms that it still exists.
            effects.append(loadSessions(bundleIdentifier: bundleIdentifier, refreshing: state.selectedSessionID))
            if state.isShowingFlatGallery, let query = state.frameQuery {
                effects.append(loadFramePage(query: query, position: .first))
            }
        }

        return .merge(effects)
    }

    func selectSession(
        _ sessionID: UUID?,
        state: inout State
    ) -> Effect<Action> {
        state.selectedSessionID = sessionID
        state.selectedWindowID = nil
        state.selectedSegment = nil
        state.windows = []
        state.sessionTimeline = nil
        state.windowTimelineEntries = []
        state.clearScreenshotSelection()
        state.isShowingFlatGallery = false
        state.clearFramePage()

        guard let sessionID else { return .none }
        state.isLoading = true
        return .merge(
            loadWindows(sessionID: sessionID),
            loadTimelineGraph(sessionID: sessionID)
        )
    }

    func selectFlatGallery(state: inout State) -> Effect<Action> {
        guard let bundleIdentifier = state.selectedBundleIdentifier else { return .none }
        state.selectedSessionID = nil
        state.selectedWindowID = nil
        state.selectedSegment = nil
        state.clearScreenshotSelection()
        state.isShowingFlatGallery = true
        state.sessionTimeline = nil
        state.flatTimelineEntries = []
        state.isLoading = true
        return beginFrameQuery(.init(scope: .app(bundleIdentifier: bundleIdentifier)), state: &state)
    }

    /// Clearing the window selection returns to the session's timeline graph (already
    /// loaded on session select), so no screenshot grid is loaded here.
    func selectAllWindows(state: inout State) -> Effect<Action> {
        state.selectedWindowID = nil
        state.selectedSegment = nil
        state.windowTimelineEntries = []
        state.clearScreenshotSelection()
        state.isShowingFlatGallery = false
        state.clearFramePage()
        return .none
    }

    func selectWindow(
        _ windowID: UUID,
        state: inout State
    ) -> Effect<Action> {
        state.selectedWindowID = windowID
        state.selectedSegment = nil
        state.windowTimelineEntries = []
        state.clearScreenshotSelection()
        state.isShowingFlatGallery = false
        state.isLoading = true
        guard let sessionID = state.selectedSessionID else { return .none }
        return beginFrameQuery(
            .init(scope: .window(sessionID: sessionID, windowID: windowID)),
            state: &state
        )
    }

    func selectWindowSegment(
        windowID: UUID,
        segment: WindowTitleSegment,
        state: inout State
    ) -> Effect<Action> {
        state.selectedWindowID = windowID
        state.selectedSegment = segment
        state.windowTimelineEntries = []
        state.clearScreenshotSelection()
        state.isShowingFlatGallery = false
        state.isLoading = true
        guard let sessionID = state.selectedSessionID else { return .none }
        return beginFrameQuery(
            .init(
                scope: .window(sessionID: sessionID, windowID: windowID),
                capturedAt: segment.startedAt ... segment.endedAt,
                includesEnd: segment.includesEnd
            ),
            state: &state
        )
    }

    func beginFrameQuery(_ query: FrameQuery, state: inout State) -> Effect<Action> {
        state.clearFramePage()
        state.frameQuery = query
        state.cadenceSelection = .query(query)
        return loadFramePage(query: query, position: .first)
    }

    func deleteSession(
        _ session: CaptureSessionSummary,
        state: inout State
    ) -> Effect<Action> {
        guard state.storageOperation == nil, !state.isExporting else { return .none }
        guard session.endedAt != nil else {
            state.errorMessage = String(localized: "Stop capture before deleting an active session.")
            return .none
        }

        state.storageOperation = .deletingSession
        state.isLoading = true
        let maintenance = maintenance
        let environment = maintenanceEnvironment
        return .run { send in
            do {
                _ = try await maintenance.deleteSessions([session.id], environment)
                await send(.sessionDeleted(session.id))
            } catch {
                await send(.storageOperationFailed(error.localizedDescription))
            }
        }
    }

    func changeCaptureLocation(_ directory: URL?, moveExisting: Bool) -> Effect<Action> {
        let maintenance = maintenance
        let environment = maintenanceEnvironment
        return .run { send in
            do {
                let remaining = try await maintenance.changeCaptureLocation(directory, moveExisting, environment) { fraction in
                    await send(.captureMoveProgress(fraction))
                }
                await send(.captureLocationChanged(remainingOriginals: remaining))
            } catch {
                await send(.storageOperationFailed(error.localizedDescription))
            }
        }
    }

    func runIntegritySweep() -> Effect<Action> {
        let maintenance = maintenance
        let environment = maintenanceEnvironment
        return .run { send in
            do {
                try await send(.integritySweepFinished(await maintenance.integritySweep(environment)))
            } catch {
                await send(.storageOperationFailed(error.localizedDescription))
            }
        }
    }

    func enforceRetention(_ policy: RetentionPolicy) -> Effect<Action> {
        let maintenance = maintenance
        let environment = maintenanceEnvironment
        let now = date.now
        return .run { send in
            do {
                let count = try await maintenance.enforceRetention(policy, now, environment)
                await send(.retentionEnforced(deletedSessionCount: count))
            } catch {
                await send(.storageOperationFailed(error.localizedDescription))
            }
        }
    }

    func bulkDelete(before cutoff: Date, bundleIdentifiers: Set<String>) -> Effect<Action> {
        let maintenance = maintenance
        let environment = maintenanceEnvironment
        return .run { send in
            do {
                let count = try await maintenance.deleteBefore(cutoff, bundleIdentifiers, environment)
                await send(.bulkDeleteFinished(deletedSessionCount: count))
            } catch {
                await send(.storageOperationFailed(error.localizedDescription))
            }
        }
    }

    var maintenanceEnvironment: MaintenanceEnvironment {
        MaintenanceEnvironment(
            persistence: persistence,
            fileStorage: fileStorage,
            storageCoordinator: storageCoordinator
        )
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
                await send(.loadingFailed(error.localizedDescription))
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
                await send(.loadingFailed(error.localizedDescription))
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

    func loadTimelineGraph(sessionID: UUID) -> Effect<Action> {
        .run { send in
            do {
                let timeline = try await persistence.sessionTimeline(sessionID)
                await send(.sessionTimelineLoaded(timeline))
            } catch {
                await send(.loadingFailed(error.localizedDescription))
            }
        }
        .cancellable(id: CancelID.timeline, cancelInFlight: true)
    }
}
