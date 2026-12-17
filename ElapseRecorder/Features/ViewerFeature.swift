import ComposableArchitecture
import Foundation

struct ViewerFeature: Reducer {
    enum StorageOperation: Equatable {
        case integritySweep
        case waitingForSessionEnd(String)
        case deletingApp
        case deletingSession
        case bulkDelete
        case retention
        case changeLocation
        case movingCaptures(Double?)
    }

    enum StorageFeedback: Equatable {
        case integrity(StorageIntegrityResult)
        case sessionsRemoved(Int)
        case moved(remainingOriginals: Int)
        case failure(String)
    }

    enum ExportPhase: Equatable {
        case preparing
        case choosingDestination
        case encoding(TimelapseExportStatus)
    }

    @ObservableState
    struct State: Equatable {
        var apps: [AppCaptureSummary] = []
        var sessions: [CaptureSessionSummary] = []
        var windows: [WindowCaptureSummary] = []
        var sessionTimeline: SessionTimeline?
        var windowTimelineEntries: [CaptureTimelineEntry] = []
        var flatTimelineEntries: [CaptureTimelineEntry] = []
        /// The complete frame scope currently represented by the bounded presentation page.
        var frameQuery: FrameQuery?
        var nextFramePage: FramePagePosition?
        var jumpToLatestTrigger = 0
        var frameTotalCount = 0
        var isLoadingMoreFrames = false
        /// Keep the query's interval when the user temporarily selects a subset of frames.
        var scopeAverageInterval: TimeInterval?
        var averageScreenshotInterval: TimeInterval?
        var cadenceSelection: FrameSelection?
        var selectedBundleIdentifier: String?
        var selectedSessionID: UUID?
        var selectedWindowID: UUID?
        var selectedSegment: WindowTitleSegment?
        var selectedScreenshotIDs: Set<UUID> = []
        var quickLookURL: URL? {
            didSet {
                if let preview = extractedPreview, preview.url != quickLookURL { extractedPreview = nil }
            }
        }

        var extractedPreview: QuickLookImage?
        var exportPhase: ExportPhase?
        var isExporting: Bool { exportPhase != nil }
        var exportStatus: TimelapseExportStatus? {
            guard case let .encoding(status) = exportPhase else { return nil }
            return status
        }

        var storageOperation: StorageOperation?
        var storageFeedback: StorageFeedback?
        var isShowingFlatGallery = false
        var isLoading = false
        var errorMessage: String?

        enum SessionListSelection: Hashable {
            case flat
            case session(id: UUID)
        }

        enum WindowPickerSelection: Hashable {
            case all
            case window(id: UUID)
        }

        var sessionListSelection: SessionListSelection? {
            get {
                if isShowingFlatGallery {
                    return .flat
                }

                guard let selectedSessionID else { return nil }
                return .session(id: selectedSessionID)
            }
            set {
                switch newValue {
                case .flat:
                    selectedSessionID = nil
                    isShowingFlatGallery = true
                case let .session(id):
                    selectedSessionID = id
                    isShowingFlatGallery = false
                case nil:
                    selectedSessionID = nil
                    isShowingFlatGallery = false
                }
            }
        }

        var windowPickerSelection: WindowPickerSelection {
            get {
                guard let selectedWindowID else { return .all }
                return .window(id: selectedWindowID)
            }
            set {
                switch newValue {
                case .all:
                    selectedWindowID = nil
                case let .window(id):
                    selectedWindowID = id
                }
            }
        }

        /// A session is selected but no specific window/segment is — show the lifecycle
        /// timeline graph rather than a screenshot grid.
        var isShowingTimelineGraph: Bool {
            selectedSessionID != nil && selectedWindowID == nil && !isShowingFlatGallery
        }
    }

    @CasePathable
    enum Action: Equatable {
        case task
        case appsLoaded([AppCaptureSummary])
        case appSelected(String?)
        case sessionsLoaded(bundleIdentifier: String, sessions: [CaptureSessionSummary], refreshing: UUID?)
        case sessionSelected(UUID?)
        case windowsLoaded(sessionID: UUID, windows: [WindowCaptureSummary])
        case sessionTimelineLoaded(SessionTimeline)
        case windowSelected(UUID?)
        case windowSegmentSelected(windowID: UUID, segment: WindowTitleSegment)
        case windowPickerSelectionChanged(State.WindowPickerSelection)
        case timelineEntriesLoaded([CaptureTimelineEntry])
        case sessionListSelectionChanged(State.SessionListSelection?)
        case flatGallerySelected
        case flatTimelineEntriesLoaded([CaptureTimelineEntry])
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
        case quickLookURLChanged(URL?)
        case quickLookRequested(ScreenshotRecord)
        case previewReady(frameID: UUID, image: QuickLookImage)
        case refresh
        case revealScreenshotInFinder(ScreenshotRecord)
        case exportSelectionRequested(FrameSelection)
        /// Retained for direct callers with an already-bounded ad-hoc frame set.
        case exportTimelapseRequested(frames: [ExportFrame])
        case exportCancelButtonTapped
        case exportPanelOpened
        case exportPanelConfirmed
        case exportStarted(options: ExportOptions, totalFrames: Int)
        case exportProgressed(TimelapseExportProgress)
        case exportCompleted(URL)
        case exportFailed(String)
        case exportCancelled
        case deleteSessionButtonTapped(CaptureSessionSummary)
        case deleteSelectedSessionButtonTapped
        case sessionDeleted(UUID)
        case storageManagementPresented
        case captureLocationRequested(URL?, moveExisting: Bool)
        case captureMoveProgress(Double)
        case captureLocationChanged(remainingOriginals: Int)
        case storageOperationFailed(String)
        case runIntegritySweepButtonTapped
        case integritySweepFinished(StorageIntegrityResult)
        case bulkDeleteRequested(before: Date, bundleIdentifiers: Set<String>)
        case bulkDeleteFinished(deletedSessionCount: Int)
        case enforceRetentionRequested
        case retentionEnforced(deletedSessionCount: Int)
        case loadingFailed(String)
        case errorDismissed
    }

    @Dependency(\.fileRevealClient) var fileReveal
    @Dependency(\.fileStorageClient) var fileStorage
    @Dependency(\.persistenceClient) var persistence
    @Dependency(\.storageCoordinatorClient) var storageCoordinator
    @Dependency(\.maintenanceServiceClient) var maintenance
    @Dependency(\.capturePreferencesClient) var preferences
    @Dependency(\.timelapseExportClient) var timelapseExport
    @Dependency(\.exportPanelClient) var exportPanel
    @Dependency(\.videoFrameExtractorClient) var videoFrameExtractor
    @Dependency(\.thumbnailClient) var thumbnail
    @Dependency(\.perceptualHashClient) var perceptualHash
    @Dependency(\.date) var date

    nonisolated enum CancelID: Hashable { case apps, sessions, windows, timeline, page, cadence, preview, export }
}
