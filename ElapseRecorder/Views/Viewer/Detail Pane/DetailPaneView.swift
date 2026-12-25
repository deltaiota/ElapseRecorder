import ComposableArchitecture
import Defaults
import Luminare
import QuickLook
import SFSafeSymbols
import SwiftUI

struct DetailPaneView: View {
    @Bindable var store: StoreOf<ViewerFeature>
    let presentation: LibraryPresentation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Default(.screenshotGridItemSize) private var gridItemSize

    var body: some View {
        workspace
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .libraryBackgroundBlocked(presentation.isShowingDialog || store.export.phase != nil)
            .overlay {
                if store.export.phase == .preparing {
                    ExportPreparationView { store.send(.export(.cancelButtonTapped)) }
                }
            }
            .quickLookPreview(Binding(
                get: { store.preview?.item?.url },
                set: { if $0 == nil { store.send(.quickLookDismissed) } }
            ))
            .luminareModal(isPresented: .constant(store.export.status != nil)) {
                if let status = store.export.status {
                    ExportProgressSheet(
                        status: status,
                        onCancel: { store.send(.export(.cancelButtonTapped)) }
                    )
                }
            }
    }

    @ViewBuilder private var workspace: some View {
        let screenshots = LuminarePane {
            gallery
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } header: {
            galleryHeader
        }
        .environment(presentation)

        if store.isShowingFlatGallery {
            screenshots.focusSection()
        } else {
            LibraryDetailSplit {
                TimelineColumn(store: store)
                    .environment(presentation)
            } gallery: {
                screenshots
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
            .contentTransition(reduceMotion ? .identity : .opacity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: store.selectedSegment?.id)
            .frame(minWidth: 64, alignment: .leading)
            Spacer(minLength: 0)
            if store.windowPickerSelection != nil, !store.windows.isEmpty { windowPicker }
        }
        .padding(.trailing, 4) // LuminarePane supplies the other 8pt of the gallery's 12pt inset.
    }

    private var windowPicker: some View {
        typealias Scope = ViewerFeature.State.WindowPickerSelection
        // Keep the segment distinct so choosing its own window removes the time filter.
        let segmentWindow = store.selectedSegment == nil ? nil : store.windows.first { $0.id == store.selectedWindowID }
        let selection = Binding<Scope?>(
            get: { segmentWindow == nil ? store.windowPickerSelection : nil },
            set: { if let scope = $0 { store.send(.windowPickerSelectionChanged(scope)) } }
        )
        return LuminareCompactPicker(selection: selection) {
            if let segmentWindow {
                Text("Window \(segmentWindow.displayNumber)").tag(Scope?.none)
                Divider()
            }
            Text("Entire Session").tag(Scope.session)
            ForEach(store.windows) { window in
                Group {
                    if window.id == segmentWindow?.id {
                        Text("Entire Window \(window.displayNumber)")
                    } else {
                        Text(windowMenuTitle(window))
                    }
                }
                .tag(Scope.window(id: window.id))
            }
        }
        .luminareCompactPickerStyle(.menu)
        .frame(minWidth: 112, maxWidth: 210, alignment: .trailing)
        .contentTransition(reduceMotion ? .identity : .opacity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: store.selectedWindowID)
        .accessibilityLabel("Window")
    }

    private func windowMenuTitle(_ window: WindowCaptureSummary) -> String {
        if let label = window.label, !label.isEmpty {
            return String(localized: "Window \(window.displayNumber): \(label)")
        }
        return String(localized: "Window \(window.displayNumber)")
    }

    @ViewBuilder
    private var gallery: some View {
        if let query = store.frameQuery {
            if store.isLoadingFrames, store.galleryEntries.isEmpty {
                LibraryProgress(label: "Loading screenshots…")
            } else {
                let exportDisabled = store.exportSelection == nil || store.isMediaBusy
                VStack(spacing: 0) {
                    screenshotGrid(exportDisabled: exportDisabled).id(query)
                    bottomBar(exportDisabled: exportDisabled)
                }
            }
        } else if store.isLoadingTimeline {
            Color.clear
        } else if store.sessionTimeline?.lanes.isEmpty == false {
            ContentUnavailableView("Choose a Window", systemSymbol: .macwindow)
        } else {
            ContentUnavailableView("No screenshots", systemSymbol: .photo)
        }
    }

    private func screenshotGrid(exportDisabled: Bool) -> ScreenshotGrid {
        ScreenshotGrid(
            entries: store.galleryEntries,
            selectedIDs: $store.selectedScreenshotIDs.sending(\.screenshotSelectionChanged),
            itemSize: gridItemSize.value,
            jumpToLatestTrigger: store.jumpToLatestTrigger,
            pagingEdge: store.nextFramePage.map { $0.backwards ? .top : .bottom },
            previewID: store.preview?.frameID,
            averageInterval: store.averageScreenshotInterval,
            isExportDisabled: exportDisabled,
            onExport: exportScreenshots,
            selectAll: { store.send(.selectAllScreenshots) },
            openQuickLook: { store.send(.quickLookRequested($0)) },
            dismissQuickLook: { store.send(.quickLookDismissed) },
            revealScreenshot: { store.send(.revealScreenshotInFinder($0)) },
            loadMore: { store.send(.loadMoreFramesRequested) }
        )
    }

    private func bottomBar(exportDisabled: Bool) -> ScreenshotGridBottomBar {
        let exportAll: (() -> Void)? = store.selectedScreenshotIDs.count > 1 ? nil : { exportScreenshots() }
        return ScreenshotGridBottomBar(
            gridItemSize: $gridItemSize,
            onJumpToLatest: { store.send(.jumpToLatestRequested) },
            averageInterval: store.averageScreenshotInterval,
            totalCount: store.frameTotalCount,
            isExportDisabled: exportDisabled,
            onExportAll: exportAll
        )
    }

    private func exportScreenshots() {
        // Activate on the click, before preparation can outlive the user's focus change.
        NSApp.activate()
        store.send(.exportButtonTapped)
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
        },
        presentation: LibraryPresentation()
    )
    .frame(width: 720, height: 600)
}
