import ComposableArchitecture
import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

/// Live sessions stay pinned above the collapsible day sections.
struct SessionListColumn: View {
    let store: StoreOf<ViewerFeature>
    var captureConfiguration = ViewerView.CaptureConfiguration()

    @State private var collapsedSessionDaySections: [SessionDaySection.ID] = []
    @State private var sessionPendingDeletion: CaptureSessionSummary?
    @State private var cursorID: UUID?
    @FocusState private var focusedList: UUID?
    @Environment(\.luminareAnimation) private var animation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if store.selectedBundleIdentifier != nil {
                sessionGroups
            } else {
                ContentUnavailableView(
                    "Choose an App",
                    systemSymbol: .appDashed,
                    description: Text("Captured sessions will appear here.")
                )
            }
        }
        .confirmationDialog(
            Text("Delete Session"),
            isPresented: Binding(
                get: { sessionPendingDeletion != nil },
                set: { if !$0 { sessionPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: sessionPendingDeletion
        ) { session in
            Button("Delete", role: .destructive) {
                store.send(.storageRequested(.deleteSession(session)))
                sessionPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { sessionPendingDeletion = nil }
        } message: { _ in
            Text("This permanently deletes the session and its screenshots.")
        }
    }

    private func allScreenshotsButton() -> some View {
        Button {
            store.send(.sessionListSelectionChanged(.flat))
        } label: {
            Label("All Screenshots", systemSymbol: .photoStack)
        }
        .luminareContentSize(hasFixedHeight: true)
        .disabled(store.sessions.isEmpty)
    }

    private var sessionGroups: some View {
        let active = activeSessions
        let days = sessionDaySections
        return ScrollViewReader { proxy in
            LuminareForm(pinsSectionHeaders: true, fixedHeader: allScreenshotsButton) {
                if store.isLoadingSessions {
                    ProgressView("Loading sessions…")
                        .controlSize(.small)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                } else if store.sessions.isEmpty {
                    Label("No Sessions", systemSymbol: .film)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    if let first = active.first {
                        LuminareSection { sessionList(active) }
                            .id(first.id)
                    }
                    ForEach(days) { section in
                        daySection(section, proxy: proxy)
                    }
                }
            }
            .luminareFormSpacing(4)
            .libraryFocus(.sessions, focused: focusedList != nil) {
                let visible = days.lazy.filter { !collapsedSessionDaySections.contains($0.day) }
                let selected = visible.first { $0.sessions.contains { $0.id == cursorID } }
                let target = selected?.sessions.first ?? active.first ?? visible.first?.sessions.first
                if let id = target?.id {
                    proxy.scrollTo(id)
                    focusedList = id
                }
            }
            .onAppear {
                guard let cursorID else { return }
                if active.contains(where: { $0.id == cursorID }) {
                    focusedList = active.first?.id
                } else {
                    focusedList = days.first { $0.sessions.contains { $0.id == cursorID } }?.sessions.first?.id
                }
            }
            .onKeyPress(keys: [.return, .rightArrow], phases: .down) { key in
                guard key.modifiers.isDisjoint(with: [.shift, .control, .option, .command]), focusedList != nil, let cursorID,
                      let session = store.sessions.first(where: { $0.id == cursorID }),
                      session.endedAt == nil || !collapsedSessionDaySections.contains(Calendar.current.startOfDay(for: session.startedAt))
                else { return .ignored }
                open(session)
                return .handled
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                // Keep a hidden current selection in sequence so collapsing its day still
                // moves to the nearest visible row rather than jumping to a list edge.
                let forward = key.key == .downArrow
                let selected = cursorID
                var found = selected == nil || !store.sessions.contains { $0.id == selected }
                for index in 0 ... days.count {
                    let group = forward ? index : days.count - index
                    let sessions = group == 0 ? active : days[group - 1].sessions
                    if group > 0, collapsedSessionDaySections.contains(days[group - 1].day) {
                        if !found { found = sessions.contains { $0.id == selected } }
                        continue
                    }
                    for row in sessions.indices {
                        let next = sessions[forward ? row : sessions.count - 1 - row]
                        if found {
                            cursorID = next.id
                            let groupID = sessions[0].id
                            proxy.scrollTo(groupID)
                            focusedList = groupID
                            return .handled
                        }
                        found = next.id == selected
                    }
                }
                return .handled
            }
        }
    }

    private func daySection(_ section: SessionDaySection, proxy: ScrollViewProxy) -> some View {
        let expanded = $collapsedSessionDaySections[contains: section.day].negate()
        let groupID = section.sessions[0].id
        return LuminareSection(headerSpacing: 0, outerPadding: 0) {
            if expanded.wrappedValue { sessionList(section.sessions) }
        } header: {
            dayHeader(section.day, expanded: expanded)
        }
        .luminareBorderedStates(expanded.wrappedValue ? .default : .none)
        .id(groupID)
        .onChange(of: expanded.wrappedValue) { _, open in
            // A pinned header must not scroll out with its disappearing rows.
            if !open { proxy.scrollTo(groupID) }
        }
    }

    private func dayHeader(_ day: Date, expanded: Binding<Bool>) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : animation) {
                expanded.wrappedValue.toggle()
            }
        } label: {
            HStack {
                Text(day, format: .dateTime.year().month().day()).fontWeight(.medium)
                Spacer()
                Image(systemSymbol: .chevronRight)
                    .imageScale(.small)
                    .rotationEffect(.degrees(expanded.wrappedValue ? 90 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 6)
            .frame(minHeight: 24)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? Text("Expanded") : Text("Collapsed"))
    }

    private func sessionList(_ sessions: [CaptureSessionSummary]) -> some View {
        LibraryList(items: sessions, selection: cursorID) { session in
            cursorID = session?.id
        } row: { session in
            sessionRow(session)
        }
        .focused($focusedList, equals: sessions[0].id)
    }

    private func open(_ session: CaptureSessionSummary) {
        cursorID = session.id
        store.send(.sessionListSelectionChanged(.session(id: session.id)))
    }

    @ViewBuilder
    private func sessionRow(_ session: CaptureSessionSummary) -> some View {
        let status = recordingStatus(for: session)
        let label = Label {
            VStack(alignment: .leading) {
                Text(session.startedAt, format: .dateTime.hour().minute())

                CountSummary(
                    items: sessionSummaryItems(session)
                )
                .foregroundStyle(.secondary)
                .font(.caption)
            }
        } icon: {
            Image(systemSymbol: sessionSymbol(session, status: status))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(sessionIconStyle(session, status: status))
                .accessibilityLabel(status.accessibilityTitle)
                .accessibilityHidden(!status.hasLiveSession)
        }

        // Activating a row drills in. Moving the keyboard cursor alone never loads frames.
        let button = Button { open(session) } label: {
            HStack {
                label
                Spacer(minLength: 4)
                Image(systemSymbol: .chevronForward)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable(false)

        if session.endedAt == nil {
            button
        } else {
            button
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        sessionPendingDeletion = session
                    } label: {
                        Label(TK.Action.delete, systemSymbol: .trash)
                    }
                    .tint(.red)
                    .disabled(store.isMediaBusy)
                }
                .contextMenu {
                    Button(role: .destructive) {
                        sessionPendingDeletion = session
                    } label: {
                        Label("Delete Session", systemSymbol: .trash)
                    }
                    .disabled(store.isMediaBusy)
                }
        }
    }

    /// Ended or unmatched sessions retain storage-specific silhouettes and fills.
    private func sessionSymbol(
        _ session: CaptureSessionSummary,
        status: CapturePresentationStatus
    ) -> SFSymbol {
        if let symbol = status.systemSymbol { return symbol }
        switch session.storageState {
        case .uncompacted:
            return .photoOnRectangle
        case .partiallyCompacted:
            return .rectangleStackBadgePlay
        case .compacted:
            return .archiveboxFill
        }
    }

    private func sessionIconStyle(
        _ session: CaptureSessionSummary,
        status: CapturePresentationStatus
    ) -> AnyShapeStyle {
        if status.hasLiveSession { return AnyShapeStyle(status.color) }
        switch session.storageState {
        case .uncompacted:
            return AnyShapeStyle(.secondary)
        case .partiallyCompacted:
            return AnyShapeStyle(.orange)
        case .compacted:
            return AnyShapeStyle(Color.accentColor)
        }
    }

    private func recordingStatus(for session: CaptureSessionSummary) -> CapturePresentationStatus {
        guard session.endedAt == nil else { return .idle }
        let config = captureConfiguration.whitelistConfigs.first {
            $0.bundleIdentifier == session.bundleIdentifier
        }
        return captureConfiguration.recordingStatus(
            bundleIdentifier: session.bundleIdentifier,
            config: config,
            sessionID: session.id
        )
    }

    private func sessionSummaryItems(_ session: CaptureSessionSummary) -> [CountSummary.Item] {
        var items: [CountSummary.Item] = [
            .init(label: sessionDurationText(session), systemSymbol: .clock, isMonospaced: true),
            .init(value: session.windowCount, systemSymbol: .macwindow),
            .init(value: session.screenshotCount, systemSymbol: .photo),
        ]
        if session.sizeBytes > 0 {
            items.append(
                .init(
                    text: session.sizeBytes.formatted(.byteCount(style: .file)),
                    systemSymbol: .externaldrive,
                    isMonospaced: true
                )
            )
        }
        return items
    }

    /// Sessions still being captured (no end time). The app keeps at most one open session
    /// per app, so this is normally a single pinned row below "All Screenshots".
    private var activeSessions: [CaptureSessionSummary] {
        store.sessions
            .filter { $0.endedAt == nil }
            .sorted { $0.startedAt > $1.startedAt }
    }

    private var sessionDaySections: [SessionDaySection] {
        let calendar = Calendar.current
        let endedSessions = store.sessions.filter { $0.endedAt != nil }
        let groupedSessions = Dictionary(grouping: endedSessions) { session in
            calendar.startOfDay(for: session.startedAt)
        }

        return groupedSessions.keys
            .sorted(by: >)
            .map { day in
                SessionDaySection(
                    day: day,
                    sessions: (groupedSessions[day] ?? []).sorted { $0.startedAt > $1.startedAt }
                )
            }
    }

    private func sessionDurationText(_ session: CaptureSessionSummary) -> Text {
        // Record only the start and end; let SwiftUI render and update the timer.
        // An open (in-capture) session counts up live from its start; a finished
        // session shows the frozen total across its start...end interval.
        if let endedAt = session.endedAt {
            return Text(timerInterval: session.startedAt ... max(session.startedAt, endedAt), countsDown: false)
        }
        return Text(session.startedAt, style: .timer)
    }
}

#Preview {
    SessionListColumn(
        store: Store(
            initialState: {
                var state = ViewerFeature.State()
                state.selectedBundleIdentifier = "com.apple.TextEdit"
                state.sessions = [
                    CaptureSessionSummary(
                        id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!,
                        bundleIdentifier: "com.apple.TextEdit",
                        displayName: "TextEdit",
                        startedAt: Date.now.addingTimeInterval(-1800),
                        endedAt: nil,
                        windowCount: 2,
                        screenshotCount: 40
                    ),
                    CaptureSessionSummary(
                        id: UUID(),
                        bundleIdentifier: "com.apple.TextEdit",
                        displayName: "TextEdit",
                        startedAt: Date.now.addingTimeInterval(-90000),
                        endedAt: Date.now.addingTimeInterval(-86400),
                        windowCount: 1,
                        screenshotCount: 12
                    ),
                ]
                return state
            }()
        ) {
            ViewerFeature()
        }
    )
    .frame(width: 300, height: 640)
}
