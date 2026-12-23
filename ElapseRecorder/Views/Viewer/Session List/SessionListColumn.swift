import ComposableArchitecture
import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

/// Live sessions stay pinned above the collapsible day sections.
struct SessionListColumn: View {
    let store: StoreOf<ViewerFeature>

    @State private var collapsedSessionDaySections: [SessionDaySection.ID] = []
    @State private var sessionPendingDeletion: CaptureSessionSummary?
    @FocusState private var focusedList: UUID?
    @Environment(\.luminareFormSpacing) private var formSpacing
    @Environment(\.luminareAnimation) private var animation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let app = store.selectedBundleIdentifier {
                VStack(spacing: 0) {
                    Button {
                        if !store.isShowingFlatGallery { store.send(.sessionListSelectionChanged(.flat)) }
                    } label: {
                        Label("All Screenshots", systemSymbol: .photoStack)
                    }
                    .buttonStyle(.luminare(tinted: store.isShowingFlatGallery))
                    .luminareContentSize(hasFixedHeight: true)
                    .accessibilityAddTraits(store.isShowingFlatGallery ? .isSelected : [])
                    .padding([.horizontal, .top], 16)

                    if store.isLoadingSessions {
                        ProgressView("Loading sessions…")
                            .controlSize(.small)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    } else if !store.sessions.isEmpty {
                        sessionGroups.id(app)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
                store.send(.deleteSessionButtonTapped(session))
                sessionPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { sessionPendingDeletion = nil }
        } message: { _ in
            Text("This permanently deletes the session and its screenshots.")
        }
    }

    private var sessionGroups: some View {
        let active = activeSessions
        let days = sessionDaySections
        return ScrollViewReader { proxy in
            LuminareForm {
                LazyVStack(spacing: formSpacing) {
                    if !active.isEmpty {
                        LuminareSection { sessionList(active) }
                            .id(active.first?.id)
                    }
                    ForEach(days) { section in
                        let expanded = $collapsedSessionDaySections[contains: section.day].negate()
                        LuminareSection {
                            if expanded.wrappedValue { sessionList(section.sessions) }
                        } header: {
                            dayHeader(section.day, expanded: expanded)
                        }
                        .luminareBorderedStates(expanded.wrappedValue ? .default : .none)
                        .id(section.sessions.first?.id)
                    }
                }
            }
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                // Each date has its own table; treat visible days as one keyboard sequence.
                let groups = [active] + days.compactMap { collapsedSessionDaySections.contains($0.day) ? nil : $0.sessions }
                let sessions = groups.joined()
                let previous = sessions.firstIndex { $0.id == store.selectedSessionID }
                let next: CaptureSessionSummary?
                if key.key == .downArrow {
                    next = previous.map { sessions[sessions.index(after: $0)...].first } ?? sessions.first
                } else if let previous {
                    next = sessions[..<previous].last
                } else {
                    next = sessions.last
                }
                guard let next else { return .handled }
                select(next)
                let groupID = groups.first { group in group.contains { $0.id == next.id } }?.first?.id
                proxy.scrollTo(groupID)
                focusedList = groupID
                return .handled
            }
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
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? Text("Expanded") : Text("Collapsed"))
    }

    private func sessionList(_ sessions: [CaptureSessionSummary]) -> some View {
        LibraryList(items: sessions, selection: store.selectedSessionID, onSelect: select) { session in
            sessionRow(session, isRecording: session.endedAt == nil)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
        }
        .focused($focusedList, equals: sessions[0].id)
    }

    private func select(_ session: CaptureSessionSummary?) {
        store.send(.sessionListSelectionChanged(session.map { .session(id: $0.id) }))
    }

    @ViewBuilder
    private func sessionRow(_ session: CaptureSessionSummary, isRecording: Bool) -> some View {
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
            Image(systemSymbol: sessionSymbol(session, isRecording: isRecording))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(sessionIconStyle(session, isRecording: isRecording))
                .symbolEffect(.pulse, options: .repeating, isActive: isRecording)
        }

        // A recording session can't be deleted while it's open, so only ended sessions
        // expose delete actions.
        if isRecording {
            label
        } else {
            label
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        sessionPendingDeletion = session
                    } label: {
                        Label(TK.Action.delete, systemSymbol: .trash)
                    }
                    .tint(.red)
                    .disabled(store.isExporting || store.storageOperation != nil)
                }
                .contextMenu {
                    Button(role: .destructive) {
                        sessionPendingDeletion = session
                    } label: {
                        Label("Delete Session", systemSymbol: .trash)
                    }
                    .disabled(store.isExporting || store.storageOperation != nil)
                }
        }
    }

    /// Storage icons are deliberately different in both silhouette and fill:
    /// photos = standalone frames, stack + play badge = mixed, filled archive = video-backed.
    private func sessionSymbol(_ session: CaptureSessionSummary, isRecording: Bool) -> SFSymbol {
        guard !isRecording else { return .recordCircle }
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
        isRecording: Bool
    ) -> AnyShapeStyle {
        if isRecording { return AnyShapeStyle(.red) }
        switch session.storageState {
        case .uncompacted:
            return AnyShapeStyle(.secondary)
        case .partiallyCompacted:
            return AnyShapeStyle(.orange)
        case .compacted:
            return AnyShapeStyle(Color.accentColor)
        }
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
                state.selectedSessionID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")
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
