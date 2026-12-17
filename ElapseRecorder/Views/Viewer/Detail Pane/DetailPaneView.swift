import ComposableArchitecture
import Defaults
import QuickLook
import SFSafeSymbols
import SwiftUI

/// Detail column: the screenshot grid for the current selection, its bottom bar, and the
/// Quick Look preview. Owns the grid-size preference and the jump-to-latest trigger.
struct DetailPaneView: View {
    @Bindable var store: StoreOf<ViewerFeature>

    @Default(.screenshotGridItemSize) private var gridItemSize
    @State private var timelineAnchor: TimelineEvent.RowID?
    @State private var lastWindowID: UUID?
    @State private var lastSegmentID: UUID?

    var body: some View {
        Group {
            if store.isShowingFlatGallery {
                grid(entries: store.flatTimelineEntries)
                    .navigationTitle("All Screenshots")
                    .safeAreaInset(edge: .bottom) {
                        bottomBar()
                    }
            } else if store.selectedSessionID != nil {
                sessionDetail()
            } else {
                Color.clear
            }
        }
        .overlay(alignment: .center) {
            if !store.isShowingFlatGallery && store.selectedSessionID == nil {
                ContentUnavailableView(
                    "Choose a Session",
                    systemSymbol: .film,
                    description: Text("Windows and screenshots will appear here.")
                )
            }
        }
        .background(.background)
        .onChange(of: store.selectedSessionID) {
            timelineAnchor = nil
            lastWindowID = nil
            lastSegmentID = nil
        }
        .overlay {
            if store.exportPhase == .preparing {
                ExportPreparationView { store.send(.exportCancelButtonTapped) }
            }
        }
        .quickLookPreview(
            $store.quickLookURL.sending(\.quickLookURLChanged),
            in: quickLookItems
        )
        .sheet(isPresented: exportProgressSheetPresented) {
            if let status = store.exportStatus {
                ExportProgressSheet(
                    status: status,
                    onCancel: { store.send(.exportCancelButtonTapped) }
                )
            }
        }
    }

    /// Presented only while frames are actually being encoded (exportStatus != nil), so it
    /// never overlaps the AppKit save panel shown during destination selection.
    private var exportProgressSheetPresented: Binding<Bool> {
        Binding(
            get: { store.exportStatus != nil },
            set: { _ in }
        )
    }

    /// Timeline graph or a window's grid, under a persistent breadcrumb.
    private func sessionDetail() -> some View {
        VStack(spacing: 0) {
            breadcrumbHeader()

            Divider()

            if store.isShowingTimelineGraph {
                timelineGraph()
            } else {
                grid(entries: store.windowTimelineEntries)
                    .id(store.frameQuery)
                    .safeAreaInset(edge: .bottom) {
                        bottomBar()
                    }
            }
        }
    }

    private func breadcrumbHeader() -> some View {
        HStack(spacing: 6) {
            if store.isShowingTimelineGraph {
                Text("Timeline").fontWeight(.semibold)
                Spacer()
                Button("View All Screenshots") {
                    store.send(.windowPickerSelectionChanged(.session))
                }
                .controlSize(.small)
                .disabled(store.sessionTimeline?.lanes.contains { $0.screenshotCount > 0 } != true)
            } else {
                Button("Timeline") {
                    lastWindowID = store.selectedWindowID
                    lastSegmentID = store.selectedSegment?.id
                    store.send(.windowPickerSelectionChanged(.timeline))
                }
                .buttonStyle(.plain)
                .fixedSize()
                separator
                windowPicker()
                if let segment = store.selectedSegment {
                    separator
                    Text(segment.displayTitle)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(Text(verbatim: "\(segment.displayTitle)\n\(segment.startedAt.formatted()) – \(segment.endedAt.formatted())"))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var separator: some View {
        Image(systemSymbol: .chevronCompactRight)
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }

    private func windowPicker() -> some View {
        Menu {
            scopeButton(.session, title: String(localized: "Entire Session"))
            Divider()
            ForEach(store.windows) { window in
                scopeButton(.window(id: window.id), title: windowMenuTitle(window))
            }
        } label: {
            Text(selectedWindowMenuTitle)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .fixedSize(horizontal: store.selectedSegment != nil, vertical: true)
    }

    private func scopeButton(_ scope: ViewerFeature.State.WindowPickerSelection, title: String) -> some View {
        Button {
            store.send(.windowPickerSelectionChanged(scope))
        } label: {
            if scope == store.windowPickerSelection, store.selectedSegment == nil {
                Label(title, systemSymbol: .checkmark)
            } else {
                Text(title)
            }
        }
    }

    private var selectedWindowMenuTitle: String {
        guard let windowID = store.selectedWindowID else { return String(localized: "Entire Session") }
        guard let window = store.windows.first(where: { $0.id == windowID }) else { return String(localized: "Window") }
        if store.selectedSegment != nil { return String(localized: "Window \(window.displayNumber)") }
        return windowMenuTitle(window)
    }

    private func windowMenuTitle(_ window: WindowCaptureSummary) -> String {
        if let label = window.label, !label.isEmpty {
            return String(localized: "Window \(window.displayNumber): \(label)")
        }
        return String(localized: "Window \(window.displayNumber)")
    }

    @ViewBuilder
    private func timelineGraph() -> some View {
        if let timeline = store.sessionTimeline {
            TimelineGraphView(
                timeline: timeline,
                selectedWindowID: lastWindowID,
                selectedSegmentID: lastSegmentID,
                scrollAnchor: $timelineAnchor,
                onSelectWindow: { store.send(.windowPickerSelectionChanged(.window(id: $0))) },
                onSelectSegment: { windowID, segment in
                    store.send(.windowSegmentSelected(windowID: windowID, segment: segment))
                }
            )
        } else {
            Color.clear
        }
    }

    private func grid(entries: [CaptureTimelineEntry]) -> some View {
        ScreenshotGrid(
            entries: entries,
            selectedIDs: $store.selectedScreenshotIDs.sending(\.screenshotSelectionChanged),
            itemSize: gridItemSize.value,
            jumpToLatestTrigger: store.jumpToLatestTrigger,
            pagingEdge: store.nextFramePage.map { $0.backwards ? .top : .bottom },
            isQuickLookOpen: store.quickLookURL != nil,
            openQuickLook: { store.send(.quickLookRequested($0)) },
            revealScreenshot: { store.send(.revealScreenshotInFinder($0)) },
            loadMore: { store.send(.loadMoreFramesRequested) }
        )
    }

    private func bottomBar() -> some View {
        let selection = store.exportSelection
        return ScreenshotGridBottomBar(
            gridItemSize: $gridItemSize,
            onJumpToLatest: { store.send(.jumpToLatestRequested) },
            isExportDisabled: selection == nil || store.isExporting || store.storageOperation != nil,
            averageInterval: store.averageScreenshotInterval,
            totalCount: store.frameTotalCount,
            selectedCount: selection?.isExplicit == true ? store.selectedScreenshotIDs.count : 0,
            onExport: {
                guard let selection = store.exportSelection else { return }
                // A click through Finder can trigger this button without activating the app.
                // Request focus here, not after a potentially long export preparation.
                NSApp.activate(ignoringOtherApps: true)
                store.send(.exportSelectionRequested(selection))
            }
        )
    }

    /// Ordered screenshot file URLs for the grid currently shown. Quick Look uses these as
    /// its navigable item set so arrow keys move between frames.
    private var currentScreenshotURLs: [URL] {
        let entries = store.isShowingFlatGallery ? store.flatTimelineEntries : store.windowTimelineEntries
        return entries.compactMap { entry in
            if case let .screenshot(record) = entry, case let .file(url) = record.frameSource { return url }
            return nil
        }
    }

    /// The Quick Look navigable set. The framework requires the current selection to be a member
    /// of this array; a compacted frame is previewed from an extracted temp file that isn't in
    /// the on-disk gallery, so fall back to previewing just that file (guards against an
    /// out-of-range crash when the selection isn't among the gallery URLs).
    private var quickLookItems: [URL] {
        guard let current = store.quickLookURL else { return [] }
        let items = currentScreenshotURLs
        return items.contains(current) ? items : [current]
    }
}

#Preview {
    DetailPaneView(
        store: Store(
            initialState: {
                var state = ViewerFeature.State()
                state.selectedBundleIdentifier = "com.apple.TextEdit"
                state.selectedSessionID = UUID()
                state.sessionTimeline = SessionTimeline(
                    sessionID: state.selectedSessionID!,
                    startedAt: Date(timeIntervalSince1970: 0),
                    endedAt: Date(timeIntervalSince1970: 480),
                    lanes: [
                        WindowLane(
                            windowID: UUID(),
                            displayNumber: 1,
                            systemWindowID: 1,
                            bornAt: Date(timeIntervalSince1970: 0),
                            diedAt: Date(timeIntervalSince1970: 480),
                            segments: [
                                WindowTitleSegment(id: UUID(), title: "Untitled", startedAt: Date(timeIntervalSince1970: 0), endedAt: Date(timeIntervalSince1970: 200), screenshotCount: 4),
                                WindowTitleSegment(id: UUID(), title: "Notes.txt", startedAt: Date(timeIntervalSince1970: 200), endedAt: Date(timeIntervalSince1970: 480), screenshotCount: 9),
                            ],
                            screenshotCount: 13
                        ),
                    ],
                    unavailableSpans: []
                )
                return state
            }()
        ) {
            ViewerFeature()
        }
    )
    .frame(width: 720, height: 600)
}
