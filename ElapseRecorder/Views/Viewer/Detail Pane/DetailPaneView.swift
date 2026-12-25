import ComposableArchitecture
import Defaults
import Luminare
import SFSafeSymbols
import SwiftUI

struct DetailPaneView: View {
    @Bindable var store: StoreOf<ViewerFeature>
    let onRefresh: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Default(.screenshotGridItemSize) private var gridItemSize

    var body: some View {
        LuminarePane {
            gallery
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } header: {
            HStack(spacing: 8) {
                Button("Back to Sessions", systemSymbol: .chevronBackward, action: goBack)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.luminareToolbar)
                    .keyboardShortcut("[", modifiers: .command)
                    .help("Back to Sessions")

                galleryTitle
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 56, maxWidth: .infinity, alignment: .leading)
                if store.selectedSessionID != nil {
                    HStack(spacing: 8) {
                        LuminareToolbarButtonGroup {
                            LibraryRefreshButton(action: onRefresh)
                            timelineButton
                        }
                        if !store.windows.isEmpty { windowPicker }
                    }
                    // Cap long window titles without reserving an empty slot next to a short picker.
                    .frame(minWidth: 200, maxWidth: 290, alignment: .trailing)
                } else {
                    LibraryRefreshButton(action: onRefresh)
                        .buttonStyle(.luminareToolbar)
                }
            }
            .padding(.trailing, 4) // The pane provides the other 8pt of the gallery's 12pt inset.
        }
        .onExitCommand {
            guard !store.isPreviewing, !store.isShowingTimeline, store.selectedScreenshotIDs.isEmpty else { return }
            goBack()
        }
    }

    private func goBack() {
        store.send(.sessionListSelectionChanged(nil))
    }

    @ViewBuilder private var galleryTitle: some View {
        if store.sessionListSelection == .flat {
            Text("All Screenshots")
        } else if let segment = store.selectedSegment {
            Text(segment.displayTitle)
                .help(Text(verbatim: "\(segment.displayTitle)\n\(segment.startedAt.formatted()) – \(segment.endedAt.formatted())"))
        } else if let date = store.selectedSession?.startedAt {
            let fullDate = Text(date, format: .dateTime.year().month().day().hour().minute())
            ViewThatFits(in: .horizontal) {
                fullDate.fixedSize()
                Text(date, format: .dateTime.month().day().hour().minute()).fixedSize()
                Text(date, format: .dateTime.hour().minute())
            }
            .help(fullDate)
            .accessibilityLabel(fullDate)
        } else {
            Text("Screenshots")
        }
    }

    private var timelineButton: some View {
        let timeline = store.sessionTimeline
        return Button("Timeline", systemSymbol: .timelineSelection) {
            store.send(.timelinePresentationChanged(true))
        }
        .labelStyle(.iconOnly)
        .help("Timeline")
        .luminarePopover(
            isPresented: $store.isShowingTimeline.sending(\.timelinePresentationChanged),
            shouldAnimate: !reduceMotion
        ) {
            LuminareView {
                if let timeline {
                    TimelineGraphView(timeline: timeline, store: store)
                } else {
                    LibraryProgress(label: "Loading timeline…")
                        .frame(height: 96)
                }
            }
            .frame(width: 360)
        }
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

private struct LibraryProgress: View {
    let label: LocalizedStringKey
    @State private var visible = false

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .accessibilityLabel(label)
            .opacity(visible ? 1 : 0)
            .task {
                try? await Task.sleep(for: .milliseconds(150))
                if !Task.isCancelled { visible = true }
            }
    }
}

#Preview {
    var state = ViewerFeature.State()
    state.selectedBundleIdentifier = "com.apple.TextEdit"
    state.frameQuery = FrameQuery(scope: .app(bundleIdentifier: "com.apple.TextEdit"))
    return LuminareView {
        DetailPaneView(store: .init(initialState: state) { ViewerFeature() }, onRefresh: {})
    }
    .frame(width: 630, height: 660)
}
