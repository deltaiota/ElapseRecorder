import ComposableArchitecture
import Defaults
import Luminare
import QuickLook
import SFSafeSymbols
import SwiftUI

struct DetailPaneView: View {
    private static let timelineWidth: CGFloat = 288
    static let minimumWidth = timelineWidth + 1 + CGFloat(GridItemSize.maximum) + 32

    @Bindable var store: StoreOf<ViewerFeature>
    @Default(.screenshotGridItemSize) private var gridItemSize

    var body: some View {
        LuminareDividedStack {
            TimelineColumn(store: store)
                .frame(width: Self.timelineWidth)
            LuminarePane {
                Group {
                    if store.isShowingFlatGallery {
                        gallery(entries: store.flatTimelineEntries)
                    } else if store.windowPickerSelection != nil {
                        gallery(entries: store.windowTimelineEntries)
                    } else if store.selectedSessionID != nil {
                        ContentUnavailableView("Choose a Window", systemSymbol: .macwindow)
                    } else {
                        ContentUnavailableView("No screenshots", systemSymbol: .photo)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } header: {
                galleryHeader
            }
        }
        .disabled(store.exportStatus != nil)
        .overlay {
            if store.exportPhase == .preparing {
                ExportPreparationView { store.send(.exportCancelButtonTapped) }
            }
        }
        .quickLookPreview(
            $store.quickLookURL.sending(\.quickLookURLChanged),
            in: quickLookItems
        )
        .luminareModal(isPresented: .constant(store.exportStatus != nil)) {
            if let status = store.exportStatus {
                ExportProgressSheet(
                    status: status,
                    onCancel: { store.send(.exportCancelButtonTapped) }
                )
            }
        }
    }

    private var galleryHeader: some View {
        HStack(spacing: 10) {
            Group {
                if store.isShowingFlatGallery {
                    Text("All Screenshots")
                } else if let segment = store.selectedSegment {
                    Text(segment.displayTitle)
                        .help(Text(verbatim: "\(segment.displayTitle)\n\(segment.startedAt.formatted()) – \(segment.endedAt.formatted())"))
                } else {
                    Text("Screenshots")
                }
            }
            .font(.title2.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 0)
            if store.windowPickerSelection != nil { windowPicker() }
        }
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
                .padding(.horizontal, 8)
        }
        .menuStyle(.button)
        .luminareContentSize(contentMode: .fit, hasFixedHeight: true, isCompressible: true)
        .frame(maxWidth: 210, alignment: .trailing)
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

    private func gallery(entries: [CaptureTimelineEntry]) -> some View {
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
        .id(store.frameQuery)
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar() }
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
                NSApp.activate()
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
