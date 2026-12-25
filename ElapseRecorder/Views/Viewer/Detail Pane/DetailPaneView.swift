import ComposableArchitecture
import Defaults
import Luminare
import SFSafeSymbols
import SwiftUI

struct DetailPaneView: View {
    @Bindable var store: StoreOf<ViewerFeature>
    @Environment(LibraryPresentation.self) private var presentation: LibraryPresentation?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Default(.screenshotGridItemSize) private var gridItemSize

    var body: some View {
        switch store.sessionListSelection {
        case .flat:
            screenshotPane
        case let .session(id):
            NavigationStack {
                timelinePane
                    .navigationDestination(isPresented: Binding(
                        get: { store.selectedSessionID == id && store.frameQuery != nil },
                        set: { if !$0, store.selectedSessionID == id { goBack() } }
                    )) {
                        screenshotPane
                            .navigationBarBackButtonHidden()
                            .onDisappear {
                                // The outgoing grid still owns the first responder when the timeline appears.
                                guard store.detail == .timeline(sessionID: id) else { return }
                                _ = presentation?.focusDetail(in: store.state)
                            }
                    }
            }
            .id(id)
        case nil:
            timelinePane
        }
    }

    private var timelinePane: some View {
        LuminarePane {
            Group {
                if let timeline = store.sessionTimeline {
                    TimelineGraphView(timeline: timeline, store: store)
                } else if store.isLoadingTimeline {
                    LibraryProgress(label: "Loading timeline…")
                } else if store.selectedSessionID != nil {
                    ContentUnavailableView("Timeline unavailable", systemSymbol: .exclamationmarkTriangle)
                } else if !store.sessions.isEmpty {
                    ContentUnavailableView("Choose a Session", systemSymbol: .film)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } header: {
            HStack(spacing: 8) {
                Text("Timeline").font(.title2.weight(.semibold))
                Spacer(minLength: 0)
                if let session = store.selectedSession {
                    Button("Session Screenshots") {
                        store.send(.windowPickerSelectionChanged(.session))
                    }
                    .buttonStyle(.luminareToolbarText)
                    .disabled(session.screenshotCount == 0)
                }
            }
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
    state.detail = .screenshots(.init(scope: .app(bundleIdentifier: "com.apple.TextEdit")))
    return LuminareView {
        DetailPaneView(store: .init(initialState: state) { ViewerFeature() })
    }
    .frame(width: 630, height: 660)
}
