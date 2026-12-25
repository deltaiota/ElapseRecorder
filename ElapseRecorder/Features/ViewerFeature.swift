import ComposableArchitecture
import Foundation

struct ViewerFeature: Reducer {
    @ObservableState
    struct State: Equatable {
        var apps: [AppCaptureSummary] = []
        var isLoadingApps = false
        var sessions: [CaptureSessionSummary] = []
        var isLoadingSessions = false
        var windows: [WindowCaptureSummary] = []
        var sessionTimeline: SessionTimeline?
        var isLoadingTimeline = false
        var detail: Detail?
        var galleryEntries: [CaptureTimelineEntry] = []
        var nextFramePage: FramePagePosition?
        var jumpToLatestTrigger = 0
        var frameTotalCount = 0
        var isLoadingFrames = false
        var isResolvingSelection = false
        /// Keep the query's interval when the user temporarily selects a subset of frames.
        var scopeAverageInterval: TimeInterval?
        var averageScreenshotInterval: TimeInterval?
        var cadenceSelection: FrameSelection?
        var selectedBundleIdentifier: String?
        var selectedSegment: WindowTitleSegment?
        var selectedScreenshotIDs: Set<UUID> = []
        var preview: FramePreview?
        var isPreviewing: Bool { preview != nil }
        var export = ExportFeature.State()
        var storage = StorageFeature.State()
        var isMediaBusy: Bool { export.phase != nil || storage.operation != nil }
        var errorMessage: String?

        enum Detail: Equatable {
            case timeline(sessionID: UUID)
            case screenshots(FrameQuery)
        }

        var frameQuery: FrameQuery? {
            guard case let .screenshots(query) = detail else { return nil }
            return query
        }

        enum SessionListSelection: Hashable {
            case flat
            case session(id: UUID)
        }

        enum WindowPickerSelection: Hashable {
            case session
            case window(id: UUID)
        }

        /// A window or title filter changes only the third column, never the selected session.
        var sessionListSelection: SessionListSelection? {
            if case let .timeline(id) = detail { return .session(id: id) }
            return switch frameQuery?.scope {
            case .app: .flat
            case let .session(id), let .window(id, _): .session(id: id)
            case nil: nil
            }
        }

        var selectedSessionID: UUID? {
            guard case let .session(id) = sessionListSelection else { return nil }
            return id
        }

        var selectedWindowID: UUID? {
            guard case let .window(_, id) = frameQuery?.scope else { return nil }
            return id
        }

        var windowPickerSelection: WindowPickerSelection? {
            guard frameQuery != nil, selectedSessionID != nil else { return nil }
            return selectedWindowID.map { .window(id: $0) } ?? .session
        }
    }

    @CasePathable
    enum Action: Equatable {
        case task
        case appsLoaded([AppCaptureSummary])
        case appsFailed(String)
        case appSelected(String?)
        case sessionsLoaded(bundleIdentifier: String, sessions: [CaptureSessionSummary], refreshing: UUID?)
        case sessionsFailed(bundleIdentifier: String, message: String)
        case windowsLoaded(sessionID: UUID, windows: [WindowCaptureSummary])
        case backToTimeline
        case sessionTimelineLoaded(SessionTimeline)
        case timelineFailed(sessionID: UUID, message: String)
        case windowSegmentSelected(windowID: UUID, segment: WindowTitleSegment)
        case windowPickerSelectionChanged(State.WindowPickerSelection)
        case sessionListSelectionChanged(State.SessionListSelection?)
        case framePageLoaded(query: FrameQuery, page: FramePage, position: FramePagePosition)
        case framePageFailed(query: FrameQuery, message: String)
        case loadMoreFramesRequested
        case jumpToLatestRequested
        case cadenceLoaded(selection: FrameSelection, average: TimeInterval?)
        case captureScreenshotRecorded(ScreenshotRecord, bundleIdentifier: String)
        case captureUnavailableRecorded(CaptureUnavailableRecord)
        case segmentCommitted(handle: RecordingSessionHandle, frameIDs: [UUID])
        case compactedFramesLoaded(query: FrameQuery, frames: [ScreenshotRecord])
        case screenshotSelectionChanged(Set<UUID>)
        case selectAllScreenshots
        case selectionResolved(FrameQuery, [UUID])
        case selectionFailed(FrameQuery, String)
        case quickLookRequested(ScreenshotRecord)
        case quickLookMoved(FrameStep)
        case quickLookDismissed
        case previewReady(frameID: UUID, image: QuickLookImage)
        case previewFailed(frameID: UUID, message: String)
        case refresh
        case revealScreenshotInFinder(ScreenshotRecord)
        case exportButtonTapped
        case export(ExportFeature.Action)
        case storageRequested(StorageFeature.Request)
        case storage(StorageFeature.Action)
        case loadingFailed(String)
        case errorDismissed
    }

    let export = ExportFeature()
    let storage = StorageFeature()

    @Dependency(\.fileRevealClient) var fileReveal
    @Dependency(\.persistenceClient) var persistence
    @Dependency(\.videoFrameExtractorClient) var videoFrameExtractor

    nonisolated enum CancelID: Hashable { case apps, sessions, windows, timeline, page, selection, cadence, preview }
}
