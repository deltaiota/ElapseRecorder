import ComposableArchitecture
import Defaults
import Luminare
import SFSafeSymbols
import SwiftUI

struct DetailPaneView: View {
    @Bindable var store: StoreOf<ViewerFeature>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.luminareAnimation) private var animation
    @Environment(\.layoutDirection) private var layoutDirection
    @Default(.screenshotGridItemSize) private var gridItemSize
    @Namespace private var exportNamespace

    var body: some View {
        switch store.sessionListSelection {
        case .flat:
            screenshotPane
        case .session, nil:
            let showingGallery = store.frameQuery != nil
            let travel: CGFloat = layoutDirection == .rightToLeft ? -28 : 28
            ZStack {
                // Keep the scroll view in place, but only the visible page can receive input.
                TimelineGraphView(timeline: store.sessionTimeline, store: store)
                    .accessibilityElement(children: showingGallery ? .ignore : .contain)
                    .libraryBackgroundBlocked(showingGallery)
                    .offset(x: showingGallery ? -travel : 0)
                    .opacity(showingGallery ? 0 : 1)
                if showingGallery {
                    screenshotPane
                        .transition(.offset(x: travel).combined(with: .opacity))
                }
            }
            .clipped()
            .animation(reduceMotion ? nil : animation, value: showingGallery)
            .id(store.selectedSessionID)
        }
    }

    private var screenshotPane: some View {
        LuminarePane {
            gallery
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } header: {
            HStack(spacing: 8) {
                if store.selectedSessionID != nil {
                    Button("Back to Timeline", systemSymbol: .chevronBackward, action: goBack)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.luminareToolbar)
                        .keyboardShortcut("[", modifiers: .command)
                        .help("Back to Timeline")
                }
                galleryTitle
                    .font(.title2.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: 56, maxWidth: .infinity, alignment: .leading)
                if !store.windows.isEmpty {
                    windowPicker.frame(maxWidth: 210, alignment: .trailing)
                }
            }
            .padding(.trailing, 4) // The pane provides the other 8pt of the gallery's 12pt inset.
        }
        .onExitCommand {
            guard !store.isPreviewing, store.selectedScreenshotIDs.isEmpty else { return }
            goBack()
        }
    }

    private func goBack() {
        store.send(.backToTimeline)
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
                let isMultiSelection = store.selectedScreenshotIDs.count > 1
                let exportAll: (() -> Void)? = isMultiSelection ? nil : { exportScreenshots() }
                let exportDisabled = store.exportSelection == nil || store.isMediaBusy
                VStack(spacing: 0) {
                    screenshotGrid(exportDisabled: exportDisabled)
                        .zIndex(isMultiSelection ? 1 : 0)
                    ScreenshotGridBottomBar(
                        gridItemSize: $gridItemSize,
                        onJumpToLatest: { store.send(.jumpToLatestRequested) },
                        averageInterval: store.averageScreenshotInterval,
                        totalCount: store.frameTotalCount,
                        exportNamespace: exportNamespace,
                        isExportDisabled: exportDisabled,
                        onExportAll: exportAll
                    )
                }
                .animation(reduceMotion ? nil : animation, value: isMultiSelection)
                .id(query)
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
            exportNamespace: exportNamespace,
            isExportDisabled: exportDisabled,
            onExport: exportScreenshots,
            selectAll: { store.send(.selectAllScreenshots) },
            openQuickLook: { store.send(.quickLookRequested($0)) },
            dismissQuickLook: { store.send(.quickLookDismissed) },
            revealScreenshot: { store.send(.revealScreenshotInFinder($0)) },
            loadMore: { store.send(.loadMoreFramesRequested) }
        )
    }

    private func exportScreenshots() {
        // Activate on the click, before preparation can outlive the user's focus change.
        NSApp.activate()
        store.send(.exportButtonTapped)
    }
}

struct LibraryProgress: View {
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
    state.detail = .screenshots(.init(scope: .app(bundleIdentifier: "com.apple.TextEdit")))
    return LuminareView {
        DetailPaneView(store: .init(initialState: state) { ViewerFeature() })
    }
    .frame(width: 630, height: 660)
}
