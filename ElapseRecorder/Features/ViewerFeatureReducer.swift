import ComposableArchitecture
import Foundation

extension ViewerFeature {
    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .task:
                state.isLoading = true
                return loadApps()

            case .refresh:
                return refresh(state)

            case let .appsLoaded(apps):
                state.apps = apps
                state.isLoading = false
                return .none

            case let .appSelected(bundleIdentifier):
                state.clearSelection()
                guard let bundleIdentifier else { return .cancel(id: CancelID.sessions) }
                state.selectedBundleIdentifier = bundleIdentifier
                state.isLoadingSessions = true
                return loadSessions(bundleIdentifier: bundleIdentifier)

            case let .sessionsFailed(bundleIdentifier, message):
                guard state.selectedBundleIdentifier == bundleIdentifier else { return .none }
                state.isLoadingSessions = false
                state.errorMessage = message
                return .none

            case let .sessionsLoaded(bundleIdentifier, sessions, refreshing):
                guard state.selectedBundleIdentifier == bundleIdentifier else { return .none }
                state.sessions = sessions
                if let selectedSessionID = state.selectedSessionID,
                   !sessions.contains(where: { $0.id == selectedSessionID })
                {
                    state.selectedSessionID = nil
                    state.selectedWindowID = nil
                    state.selectedSegment = nil
                    state.clearScreenshotSelection()
                    state.windows = []
                    state.sessionTimeline = nil
                    state.windowTimelineEntries = []
                    state.clearFramePage()
                }
                state.isLoadingSessions = false
                guard let refreshing, state.selectedSessionID == refreshing else { return .none }
                var effects = [loadWindows(sessionID: refreshing), loadTimelineGraph(sessionID: refreshing)]
                if let query = state.frameQuery { effects.append(loadFramePage(query: query, position: .first)) }
                return .merge(effects)

            case let .sessionSelected(sessionID):
                return selectSession(sessionID, state: &state)

            case let .windowsLoaded(sessionID, windows):
                guard state.selectedSessionID == sessionID else { return .none }
                state.windows = windows
                if let selectedWindowID = state.selectedWindowID,
                   !windows.contains(where: { $0.id == selectedWindowID })
                {
                    state.selectedWindowID = nil
                    state.selectedSegment = nil
                    state.clearScreenshotSelection()
                    state.windowTimelineEntries = []
                    state.clearFramePage()
                }
                state.isLoading = false
                return .none

            case let .sessionTimelineLoaded(timeline):
                guard state.selectedSessionID == timeline.sessionID else { return .none }
                // A refresh must not bounce the user back into the grid after choosing Timeline.
                let isFirstVisit = state.sessionTimeline == nil && state.isShowingTimelineGraph
                state.sessionTimeline = timeline
                state.isLoading = false
                if isFirstVisit, timeline.lanes.count == 1, let lane = timeline.lanes.first,
                   lane.segments.count <= 1, lane.screenshotCount > 0
                {
                    return selectWindow(lane.windowID, state: &state)
                }
                return .none

            case let .windowSegmentSelected(windowID, segment):
                return selectWindow(windowID, segment: segment, state: &state)

            case let .windowPickerSelectionChanged(selection):
                guard selection != state.windowPickerSelection || state.selectedSegment != nil else { return .none }
                switch selection {
                case .timeline:
                    state.selectedWindowID = nil
                    state.selectedSegment = nil
                    state.windowTimelineEntries = []
                    state.clearScreenshotSelection()
                    state.clearFramePage()
                    state.isLoading = false
                    return .cancel(id: CancelID.page)
                case .session:
                    return selectWindow(nil, state: &state)
                case let .window(id):
                    return selectWindow(id, state: &state)
                }

            case let .timelineEntriesLoaded(entries):
                state.windowTimelineEntries = entries
                state.isLoading = false
                return .none

            case let .sessionListSelectionChanged(selection):
                switch selection {
                case .flat:
                    return selectFlatGallery(state: &state)
                case let .session(id: sessionID):
                    return selectSession(sessionID, state: &state)
                case nil:
                    state.selectedSessionID = nil
                    state.selectedWindowID = nil
                    state.selectedSegment = nil
                    state.clearScreenshotSelection()
                    state.isShowingFlatGallery = false
                    state.windows = []
                    state.sessionTimeline = nil
                    state.windowTimelineEntries = []
                    state.flatTimelineEntries = []
                    state.clearFramePage()
                    return .none
                }

            case .flatGallerySelected:
                return selectFlatGallery(state: &state)

            case let .flatTimelineEntriesLoaded(entries):
                state.flatTimelineEntries = entries
                state.isLoading = false
                return .none

            case let .framePageLoaded(query, page, position):
                guard state.frameQuery == query,
                      position.cursor == nil || state.nextFramePage == position else { return .none }
                state.apply(page, at: position)
                return .none

            case let .framePageFailed(query, message):
                guard state.frameQuery == query else { return .none }
                state.isLoadingMoreFrames = false
                state.isLoading = false
                state.errorMessage = message
                return .none

            case .loadMoreFramesRequested:
                guard let query = state.frameQuery, let next = state.nextFramePage,
                      !state.isLoadingMoreFrames else { return .none }
                state.isLoadingMoreFrames = true
                return loadFramePage(query: query, position: next)

            case .jumpToLatestRequested:
                guard let query = state.frameQuery else { return .none }
                guard case .after = state.nextFramePage else {
                    state.jumpToLatestTrigger &+= 1
                    return .none
                }
                state.isLoadingMoreFrames = true
                return loadFramePage(query: query, position: .latest)

            case let .cadenceLoaded(selection, average):
                guard state.cadenceSelection == selection else { return .none }
                state.averageScreenshotInterval = average
                return .none

            case let .captureScreenshotRecorded(record, bundleIdentifier):
                let requiresStructuralRefresh = state.selectedBundleIdentifier == bundleIdentifier
                    && (!state.sessions.contains { $0.id == record.sessionID }
                        || (state.selectedSessionID == record.sessionID
                            && !state.windows.contains { $0.id == record.windowID }))
                let updatedSummary = state.recordCapturedScreenshot(record, bundleIdentifier: bundleIdentifier)
                if requiresStructuralRefresh { return .send(.refresh) }
                // Empty sessions are hidden at open. The first committed frame makes a new app
                // visible even if the library hasn't been opened yet.
                return updatedSummary ? .none : loadApps()

            case let .captureUnavailableRecorded(record):
                state.recordCaptureUnavailable(record)
                return .none

            case let .segmentCommitted(handle, frameIDs):
                guard state.selectedBundleIdentifier == handle.bundleIdentifier else { return .none }
                let summaries = loadSessions(bundleIdentifier: handle.bundleIdentifier)
                guard let query = state.frameQuery else { return summaries }
                let affected = Set(frameIDs)
                let visible = state.isShowingFlatGallery ? state.flatTimelineEntries : state.windowTimelineEntries
                guard visible.contains(where: { affected.contains($0.id) }) else { return summaries }
                // Only the media references changed. Replacing the whole grid with page one
                // would lose the scroll position and widen an off-page selection on export.
                return .merge(summaries, .run { send in
                    do {
                        let frames = try await persistence.framesByID(frameIDs)
                        await send(.compactedFramesLoaded(query: query, frames: frames))
                    } catch {
                        await send(.loadingFailed(error.localizedDescription))
                    }
                })

            case let .compactedFramesLoaded(query, frames):
                guard state.frameQuery == query else { return .none }
                state.updateCompactedFrames(frames)
                return .none

            case let .screenshotSelectionChanged(ids):
                state.selectedScreenshotIDs = ids
                guard ids.count >= 2 else {
                    state.cadenceSelection = state.frameQuery.map(FrameSelection.query)
                    state.averageScreenshotInterval = state.scopeAverageInterval
                    return .cancel(id: CancelID.cadence)
                }
                let visible = state.isShowingFlatGallery
                    ? state.flatTimelineEntries
                    : state.windowTimelineEntries
                let orderedIDs = visible.compactMap { entry -> UUID? in
                    guard case let .screenshot(record) = entry, ids.contains(record.id) else { return nil }
                    return record.id
                }
                let selection = FrameSelection.ids(orderedIDs)
                state.cadenceSelection = selection
                state.averageScreenshotInterval = nil
                return loadCadence(selection: selection)

            case let .quickLookURLChanged(url):
                state.quickLookURL = url
                // Collapsing the workspace can precede the first extracted frame.
                guard let url else { return .cancel(id: CancelID.preview) }
                // The `.quickLookPreview` modifier drives this binding for both opening and
                // arrow-key navigation, so keep the grid selection in sync with whatever
                // frame Quick Look is showing.
                if let id = state.screenshotID(forFileURL: url) {
                    state.selectedScreenshotIDs = [id]
                    state.cadenceSelection = state.frameQuery.map(FrameSelection.query)
                    state.averageScreenshotInterval = state.scopeAverageInterval
                }
                return .none

            case let .previewReady(frameID, image):
                guard state.selectedScreenshotIDs == [frameID], state.storageOperation == nil else { return .none }
                state.quickLookURL = image.url
                state.extractedPreview = image
                return .none

            case let .quickLookRequested(record):
                state.cadenceSelection = state.frameQuery.map(FrameSelection.query)
                state.averageScreenshotInterval = state.scopeAverageInterval
                switch record.frameSource {
                case let .file(url):
                    state.quickLookURL = url
                    state.selectedScreenshotIDs = [record.id]
                    return .cancel(id: CancelID.preview)
                case let .videoFrame(video, presentationTime):
                    // Quick Look needs a real file, so extract the exact persisted timestamp.
                    state.selectedScreenshotIDs = [record.id]
                    let extractor = videoFrameExtractor
                    return .run { send in
                        do {
                            let image = try await extractor.temporaryImageFileAtTime(video, presentationTime)
                            await send(.previewReady(frameID: record.id, image: image))
                        } catch {
                            await send(.loadingFailed(error.localizedDescription))
                        }
                    }
                    .cancellable(id: CancelID.preview, cancelInFlight: true)
                }

            case let .revealScreenshotInFinder(record):
                let fileReveal = fileReveal
                return .run { _ in
                    await fileReveal.reveal(record.videoURL ?? record.fileURL)
                }

            case let .exportSelectionRequested(selection):
                guard !state.isExporting, state.storageOperation == nil else { return .none }
                state.exportPhase = .preparing
                let loader = FramePageLoader(persistence: persistence)
                return exportEffect(suggestedName: state.exportSuggestedFileName) {
                    let snapshot = try await loader.snapshot(for: selection)
                    return ExportFrameStream(selection: snapshot.selection, count: snapshot.count) {
                        loader.exportFrames(for: snapshot.selection)
                    }
                }

            case let .exportTimelapseRequested(frames):
                guard !frames.isEmpty, !state.isExporting, state.storageOperation == nil else { return .none }
                state.exportPhase = .preparing
                let source = ExportFrameStream(selection: .ids([]), count: frames.count) {
                    AsyncThrowingStream { continuation in
                        for frame in frames {
                            continuation.yield(frame)
                        }
                        continuation.finish()
                    }
                }
                return exportEffect(suggestedName: state.exportSuggestedFileName) { source }

            case .exportCancelButtonTapped:
                guard state.isExporting else { return .none }
                state.exportPhase = nil
                return .cancel(id: CancelID.export)

            case .exportPanelOpened:
                state.exportPhase = .choosingDestination
                return .none

            case .exportPanelConfirmed:
                state.exportPhase = .preparing
                return .none

            case let .exportStarted(options, totalFrames):
                state.exportPhase = .encoding(TimelapseExportStatus(
                    options: options, totalFrames: totalFrames, emittedFrames: 0, startedAt: date.now
                ))
                return .none

            case let .exportProgressed(progress):
                guard var status = state.exportStatus else { return .none }
                status.emittedFrames = progress.emittedFrames
                state.exportPhase = .encoding(status)
                return .none

            case .exportCompleted, .exportCancelled:
                state.exportPhase = nil
                return .none

            case let .exportFailed(message):
                state.exportPhase = nil
                state.errorMessage = message
                return .none

            case let .deleteSessionButtonTapped(session):
                return deleteSession(session, state: &state)

            case .deleteSelectedSessionButtonTapped:
                guard let session = state.selectedSession else { return .none }
                return deleteSession(session, state: &state)

            case let .sessionDeleted(sessionID):
                state.storageOperation = nil
                if state.selectedSessionID == sessionID {
                    state.selectedSessionID = nil
                    state.selectedWindowID = nil
                    state.selectedSegment = nil
                    state.clearScreenshotSelection()
                    state.windows = []
                    state.sessionTimeline = nil
                    state.windowTimelineEntries = []
                    state.clearFramePage()
                }
                state.isLoading = false
                return .send(.refresh)

            case .storageManagementPresented:
                state.storageFeedback = nil
                return loadApps()

            case let .captureLocationRequested(directory, moveExisting):
                guard state.storageOperation == nil, !state.isExporting else { return .none }
                state.storageOperation = moveExisting ? .movingCaptures(nil) : .changeLocation
                state.storageFeedback = nil
                if moveExisting { state.quickLookURL = nil }
                return changeCaptureLocation(directory, moveExisting: moveExisting)

            case let .captureMoveProgress(fraction):
                state.storageOperation = .movingCaptures(fraction)
                return .none

            case let .captureLocationChanged(remaining):
                defer { state.storageOperation = nil }
                guard case .movingCaptures = state.storageOperation else { return .none }
                state.storageFeedback = .moved(remainingOriginals: remaining)
                // Reload the current scope: its frames still carry the previous absolute URLs.
                state.windowTimelineEntries = []
                state.flatTimelineEntries = []
                state.clearScreenshotSelection()
                return .send(.refresh)

            case .runIntegritySweepButtonTapped:
                guard state.storageOperation == nil, !state.isExporting else { return .none }
                state.storageOperation = .integritySweep
                state.storageFeedback = nil
                return runIntegritySweep()

            case let .integritySweepFinished(result):
                state.storageOperation = nil
                state.storageFeedback = .integrity(result)
                return .send(.refresh)

            case let .bulkDeleteRequested(cutoff, bundleIdentifiers):
                guard state.storageOperation == nil, !state.isExporting, !bundleIdentifiers.isEmpty else { return .none }
                state.storageOperation = .bulkDelete
                state.storageFeedback = nil
                return bulkDelete(before: cutoff, bundleIdentifiers: bundleIdentifiers)

            case .enforceRetentionRequested:
                guard state.storageOperation == nil, !state.isExporting else { return .none }
                let policy = preferences.retentionPolicy()
                guard policy.hasAnyLimit else { return .none }
                state.storageOperation = .retention
                state.storageFeedback = nil
                return enforceRetention(policy)

            case let .bulkDeleteFinished(deletedCount), let .retentionEnforced(deletedCount):
                let removingApp = state.storageOperation == .deletingApp
                state.storageOperation = nil
                state.storageFeedback = removingApp ? nil : .sessionsRemoved(deletedCount)
                return removingApp || deletedCount > 0 ? .send(.refresh) : .none

            case let .storageOperationFailed(message):
                let outsideSheet = state.storageOperation == .deletingApp || state.storageOperation == .deletingSession
                state.storageOperation = nil
                if outsideSheet {
                    state.errorMessage = message
                    state.isLoading = false
                    return .send(.refresh)
                }
                state.storageFeedback = .failure(message)
                return .none

            case .errorDismissed:
                state.errorMessage = nil
                return .none

            case let .loadingFailed(message):
                state.errorMessage = message
                state.isLoading = false
                return .none
            }
        }
    }
}
