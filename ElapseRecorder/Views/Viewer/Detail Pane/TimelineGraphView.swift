import ComposableArchitecture
import Foundation
import Luminare
import SFSafeSymbols
import SwiftUI

/// Shift system colors toward the text color for legible window labels in either appearance.
private let timelinePalette = [Color.blue, .green, .orange, .purple, .pink, .teal, .indigo, .red]
    .map { $0.mix(with: .primary, by: 0.38) }

private func laneColor(for displayNumber: Int) -> Color {
    timelinePalette[(displayNumber - 1) % timelinePalette.count]
}

struct TimelineGraphView: View {
    private enum Focus: Hashable {
        case heading
        case session
        case event(TimelineEvent.ID)
    }

    private let events: [TimelineEvent]
    private let tracks: [TimelineEvent.Track]
    private let store: StoreOf<ViewerFeature>
    @Environment(\.luminareListItemHeight) private var rowHeight
    @Environment(\.luminareCornerRadii) private var cornerRadii
    @FocusState private var focus: Focus?
    @State private var showsKeyboardFocus = false

    init(timeline: SessionTimeline?, store: StoreOf<ViewerFeature>) {
        self.store = store
        if let timeline {
            events = TimelineEvent.events(in: timeline)
            tracks = TimelineEvent.tracks(for: timeline.lanes, events: events)
        } else {
            events = []
            tracks = []
        }
    }

    private var hasScreenshots: Bool { (store.selectedSession?.screenshotCount ?? 0) > 0 }

    var body: some View {
        ScrollViewReader { proxy in
            LuminarePane {
                Group {
                    if store.selectedSessionID != nil {
                        LuminareForm(fixedHeader: sessionScreenshotsButton) { timeline }
                            .focusEffectDisabled(!showsKeyboardFocus)
                            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in
                                showsKeyboardFocus = false
                            })
                    } else if !store.sessions.isEmpty {
                        ContentUnavailableView("Choose a Session", systemSymbol: .film)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } header: {
                Text("Timeline")
                    .font(.title2.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .focusable(store.selectedSessionID != nil, interactions: .edit)
                    .focusEffectDisabled()
                    .focused($focus, equals: .heading)
            }
            .onChange(of: store.frameQuery != nil) { _, showingGallery in
                // Focusing the form itself can activate its first, possibly offscreen, button.
                focus = showingGallery ? nil : .heading
                showsKeyboardFocus = false
            }
            .libraryFocus(.timeline, focused: focus != nil) {
                showsKeyboardFocus = true
                if hasScreenshots {
                    focus = .session
                } else {
                    moveFocus(from: -1, forward: true, proxy: proxy)
                }
            }
            .onKeyPress(keys: [.upArrow, .downArrow, .return, .rightArrow, .space]) { key in
                guard let focus, key.modifiers.isDisjoint(with: [.shift, .control, .option, .command]) else { return .ignored }
                let event: TimelineEvent?
                switch focus {
                case .heading, .session: event = nil
                case let .event(id):
                    guard let row = events.first(where: { $0.id == id }) else { return .ignored }
                    event = row
                }
                if key.key == .upArrow || key.key == .downArrow {
                    showsKeyboardFocus = true
                    moveFocus(from: event?.index ?? -1, forward: key.key == .downArrow, proxy: proxy)
                } else if key.phase == .down, focus != .heading {
                    if let event { open(event) } else { openSession() }
                }
                return .handled
            }
        }
    }

    @ViewBuilder private var timeline: some View {
        if !tracks.isEmpty {
            LuminareSection {
                LazyVStack(spacing: 0) {
                    ForEach(events) { event in
                        timelineRow(event)
                            .frame(height: rowHeight)
                            .background(alignment: .bottom) {
                                if event.index < events.count - 1 { Divider() }
                            }
                    }
                }
                .luminareSectionDisableInnerPadding(true)
            }
        } else if store.isLoadingTimeline {
            LibraryProgress(label: "Loading timeline…")
        } else if store.sessionTimeline == nil {
            ContentUnavailableView("Timeline unavailable", systemSymbol: .exclamationmarkTriangle)
        } else {
            ContentUnavailableView(
                "No Windows Captured", systemSymbol: .macwindowBadgePlus,
                description: Text("This session has no recorded windows yet.")
            )
        }
    }

    private func sessionScreenshotsButton() -> some View {
        Button("Session Screenshots", systemSymbol: .photoStack, action: openSession)
            .luminareContentSize(hasFixedHeight: true)
            .contentShape(.focusEffect, .rect(cornerRadii: cornerRadii))
            .focusable(interactions: .edit)
            .focused($focus, equals: .session)
            .disabled(!hasScreenshots)
    }

    private func moveFocus(from current: Int, forward: Bool, proxy: ScrollViewProxy) {
        let step = forward ? 1 : -1
        var index = current + step
        while events.indices.contains(index) {
            let event = events[index]
            if event.windowID != nil {
                proxy.scrollTo(event.id)
                focus = .event(event.id)
                return
            }
            index += step
        }
        if hasScreenshots, !forward || current < 0 { focus = .session }
    }

    @ViewBuilder
    private func timelineRow(_ event: TimelineEvent) -> some View {
        let label = TimelineEventRow(event: event, tracks: tracks)
        if event.windowID != nil {
            HStack(spacing: 0) {
                Button { open(event) } label: { label }
                    .buttonStyle(.plain)
                if case let .segment(id, number, _) = event.kind {
                    Button {
                        store.send(.windowPickerSelectionChanged(.window(id: id)))
                    } label: {
                        Text("Window \(number)")
                            .foregroundStyle(laneColor(for: number))
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                    .fixedSize()
                    .accessibilityLabel("Open Window \(number)")
                    .help("Entire Window \(number)")
                }
            }
            .modifier(TimelineDisclosure { open(event) })
            .contentShape(.focusEffect, .rect(cornerRadius: 8).inset(by: 3))
            .focusable(interactions: .edit)
            .focused($focus, equals: .event(event.id))
        } else {
            label
        }
    }

    private func openSession() {
        store.send(.windowPickerSelectionChanged(.session))
    }

    private func open(_ event: TimelineEvent) {
        switch event.kind {
        case let .segment(id, _, segment): store.send(.windowSegmentSelected(windowID: id, segment: segment))
        case let .window(id, _, _, _, _): store.send(.windowPickerSelectionChanged(.window(id: id)))
        case .gap, .sessionEnd: break
        }
    }
}

private struct TimelineDisclosure: ViewModifier {
    let open: () -> Void
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.trailing, 28)
            .background(alignment: .trailing) {
                // The window link is a separate button. Empty space and the chevron open the row.
                Image(systemSymbol: .chevronForward)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                    .contentShape(.rect)
                    .onTapGesture(perform: open)
                    .accessibilityHidden(true)
            }
            .background { if hovering { Rectangle().fill(.quaternary.opacity(0.7)) } }
            .onHover { hovering = $0 }
    }
}

private struct TimelineEventRow: View {
    let event: TimelineEvent
    let tracks: [TimelineEvent.Track]

    var body: some View {
        HStack(spacing: 8) {
            TimelineTrackStrip(tracks: tracks, event: event)
                .equatable()
                .frame(width: min(36, CGFloat(tracks.count) * 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                switch event.kind {
                case let .segment(_, _, segment):
                    Text(segment.displayTitle)
                        .truncationMode(.middle)
                        .help(segment.displayTitle)
                    metadata(duration: segment.endedAt.timeIntervalSince(segment.startedAt), count: segment.screenshotCount)
                case let .window(_, number, start, end, count):
                    Text("Window \(number)")
                    metadata(duration: end.timeIntervalSince(start), count: count)
                case let .gap(start, end):
                    Text("Capture unavailable").foregroundStyle(.secondary)
                    metadata(duration: end.timeIntervalSince(start), count: nil)
                case .sessionEnd:
                    Text("Session ended").foregroundStyle(.secondary)
                    timeLabel
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .contentShape(.rect)
    }

    private var timeLabel: some View {
        let date = event.timestamp
        let preciseTime = Text(date, format: .dateTime.year().month().day().hour().minute().second())
        return HStack(spacing: 4) {
            if event.startsDay {
                Text(date, format: .dateTime.month(.abbreviated).day())
            }
            Text(date, format: .dateTime.hour().minute())
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .help(preciseTime)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preciseTime)
    }

    private func metadata(duration seconds: TimeInterval, count: Int?) -> some View {
        let time = Duration.seconds(max(0, seconds))
        return HStack(spacing: 4) {
            timeLabel
            separator
            if time < .seconds(1) {
                Text(time, format: .units(allowed: [.milliseconds], width: .narrow))
            } else {
                let label = Text(time, format: .units(maximumUnitCount: 2))
                Text(time, format: .units(width: .narrow, maximumUnitCount: 2))
                    .accessibilityLabel(label)
                    .help(label)
            }
            if let count {
                separator
                let label = String(localized: "\(count) screenshots")
                HStack(spacing: 2) {
                    Image(systemSymbol: .photo)
                    Text(count, format: .number)
                }
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .help(label)
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .minimumScaleFactor(0.85)
    }

    private var separator: some View {
        Image(systemSymbol: .circleFill)
            .font(.system(size: 3))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

private struct TimelineTrackStrip: View, Equatable {
    let tracks: [TimelineEvent.Track]
    let event: TimelineEvent

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(tracks.count)
            let weight = min(2, max(0.6, step * 0.5))
            let radius: CGFloat = min(3.5, step * 0.45)
            let capRadius: CGFloat = min(3, step * 0.35)
            let maxCapY = size.height - capRadius - 1
            let nodeY = size.height / 2
            let gapEnd = size.height * CGFloat(event.unavailableFraction)
            for (index, track) in tracks.enumerated() {
                guard let range = event.visibleRange(of: track) else { continue }
                let x = (CGFloat(index) + 0.5) * step
                let color = laneColor(for: track.displayNumber)
                let hasNode = track.windowID == event.windowID
                let start = size.height * CGFloat(range.lowerBound)
                let capY = min(maxCapY, size.height * CGFloat(range.upperBound))
                let showsCap = range.upperBound < 1 && (!hasNode || capY - nodeY > radius + capRadius + 1)
                let end = range.upperBound == 1 ? size.height : (showsCap ? capY - capRadius : nodeY)
                let split = min(end, max(start, gapEnd))
                if split > start {
                    context.stroke(
                        line(from: start, to: split, at: x), with: .color(color.opacity(0.55)),
                        style: .init(lineWidth: weight, lineCap: .round, dash: [1, 4])
                    )
                }
                if end > split {
                    context.stroke(line(from: split, to: end, at: x), with: .color(color.opacity(0.85)), lineWidth: weight)
                }
                if showsCap {
                    let cap = CGRect(x: x - capRadius, y: capY - capRadius, width: 2 * capRadius, height: 2 * capRadius)
                    context.stroke(Path(ellipseIn: cap), with: .color(color), lineWidth: min(1.5, weight))
                }
                if hasNode {
                    let node = CGRect(x: x - radius, y: nodeY - radius, width: radius * 2, height: radius * 2)
                    context.fill(Path(ellipseIn: node), with: .color(color))
                }
            }
        }
    }

    private func line(from: CGFloat, to: CGFloat, at x: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: x, y: from))
        path.addLine(to: CGPoint(x: x, y: to))
        return path
    }
}

#Preview {
    let sessionID = UUID()
    TimelineGraphView(
        timeline: SessionTimeline(
            sessionID: sessionID,
            startedAt: Date(timeIntervalSince1970: 0),
            endedAt: Date(timeIntervalSince1970: 600),
            lanes: [
                WindowLane(
                    windowID: UUID(),
                    displayNumber: 1,
                    systemWindowID: 1,
                    bornAt: Date(timeIntervalSince1970: 0),
                    diedAt: Date(timeIntervalSince1970: 600),
                    segments: [
                        WindowTitleSegment(
                            id: UUID(),
                            title: nil,
                            startedAt: Date(timeIntervalSince1970: 0),
                            endedAt: Date(timeIntervalSince1970: 220),
                            screenshotCount: 5
                        ),
                        WindowTitleSegment(
                            id: UUID(),
                            title: "A long report title that wraps naturally at narrow widths",
                            startedAt: Date(timeIntervalSince1970: 220),
                            endedAt: Date(timeIntervalSince1970: 600),
                            screenshotCount: 12
                        ),
                    ],
                    screenshotCount: 17
                ),
                WindowLane(
                    windowID: UUID(),
                    displayNumber: 2,
                    systemWindowID: 2,
                    bornAt: Date(timeIntervalSince1970: 120),
                    diedAt: Date(timeIntervalSince1970: 480),
                    segments: [
                        WindowTitleSegment(
                            id: UUID(),
                            title: "R",
                            startedAt: Date(timeIntervalSince1970: 120),
                            endedAt: Date(timeIntervalSince1970: 480),
                            screenshotCount: 8
                        ),
                    ],
                    screenshotCount: 8
                ),
            ],
            unavailableSpans: [
                TimeSpan(
                    startedAt: Date(timeIntervalSince1970: 300),
                    endedAt: Date(timeIntervalSince1970: 360)
                ),
            ]
        ),
        store: Store(initialState: ViewerFeature.State(detail: .timeline(sessionID: sessionID))) { ViewerFeature() }
    )
    .frame(width: 600, height: 620)
}
