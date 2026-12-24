import ComposableArchitecture
import Foundation

extension ViewerFeature {
    @ReducerBuilder<State, Action>
    var body: some Reducer<State, Action> {
        Scope(\.export, action: \.export) { export }
        Scope(\.storage, action: \.storage) { storage }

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
                    state.clearSessionSelection()
                }
                state.isLoadingSessions = false
                guard let refreshing, state.selectedSessionID == refreshing else { return .none }
                var effects = [loadWindows(sessionID: refreshing), loadTimelineGraph(sessionID: refreshing)]
                if let query = state.frameQuery { effects.append(loadFramePage(query: query, position: .first)) }
                return .merge(effects)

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
                // A single unambiguous window can populate the gallery once. Refreshing the
                // timeline must never replace an explicit selection or reopen a cleared gallery.
                let isFirstVisit = state.sessionTimeline == nil && state.windowPickerSelection == nil
                state.sessionTimeline = timeline
                state.isLoading = false
                if isFirstVisit, timeline.lanes.count == 1, let lane = timeline.lanes.first,
                   lane.segments.count <= 1, lane.screenshotCount > 0
                {
                    return selectWindow(lane.windowID, state: &state)
                }
                return .none

            case let .windowSegmentSelected(windowID, segment):
                guard state.selectedWindowID != windowID || state.selectedSegment != segment else { return .none }
                return selectWindow(windowID, segment: segment, state: &state)

            case let .windowPickerSelectionChanged(selection):
                guard selection != state.windowPickerSelection || state.selectedSegment != nil else { return .none }
                switch selection {
                case nil:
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

            case let .sessionListSelectionChanged(selection):
                switch selection {
                case .flat:
                    return selectFlatGallery(state: &state)
                case let .session(id: sessionID):
                    return selectSession(sessionID, state: &state)
                case nil:
                    return selectSession(nil, state: &state)
                }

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
                guard state.selectedScreenshotIDs == [frameID], state.storage.operation == nil else { return .none }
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

            // Reserve the operation in this reduction: a second intent must see it before either effect runs.
            case .exportButtonTapped:
                guard !state.isMediaBusy, let selection = state.exportSelection else { return .none }
                return export.start(selection, suggestedName: state.exportSuggestedFileName, state: &state.export)
                    .map { .export($0) }

            case let .export(.failed(message)):
                state.errorMessage = message
                return .none

            case let .storageRequested(request):
                guard !state.isMediaBusy else { return .none }
                if case let .deleteSession(session) = request {
                    guard session.endedAt != nil else {
                        state.errorMessage = String(localized: "Stop capture before deleting an active session.")
                        return .none
                    }
                    state.isLoading = true
                }
                if case .changeLocation(_, moveExisting: true) = request { state.quickLookURL = nil }
                return storage.start(request, state: &state.storage).map { .storage($0) }

            case .storage(.presented):
                return loadApps()

            case let .storage(.delegate(.sessionDeleted(id))):
                if state.selectedSessionID == id { state.clearSessionSelection() }
                state.isLoading = false
                return refresh(state)

            case .storage(.delegate(.capturesMoved)):
                // The old URLs are invalid even when the frame IDs are unchanged.
                state.windowTimelineEntries = []
                state.flatTimelineEntries = []
                state.clearScreenshotSelection()
                return refresh(state)

            case let .storage(.delegate(.deletionFailed(message))):
                state.errorMessage = message
                state.isLoading = false
                return refresh(state)

            case .storage(.delegate(.refresh)):
                return refresh(state)

            case let .storage(.delegate(.maintenanceFailed(message))), let .loadingFailed(message):
                state.errorMessage = message
                state.isLoading = false
                return .none

            case .export, .storage:
                return .none

            case .errorDismissed:
                state.errorMessage = nil
                return .none
            }
        }
    }
}
