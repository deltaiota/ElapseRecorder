import ComposableArchitecture
import Foundation
import Luminare
import SFSafeSymbols
import SwiftUI

private let timelinePalette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .red]

private func laneColor(_ index: Int) -> Color {
    timelinePalette[index % timelinePalette.count]
}

struct TimelineGraphView: View {
    private let events: [TimelineEvent]
    private let tracks: [TimelineEvent.Track]
    private let store: StoreOf<ViewerFeature>
    @FocusState private var isFocused: Bool
    @State private var cursorID: TimelineEvent.RowID?

    init(timeline: SessionTimeline, store: StoreOf<ViewerFeature>) {
        events = TimelineEvent.events(in: timeline)
        tracks = TimelineEvent.tracks(for: timeline.lanes, events: events)
        self.store = store
    }

    var body: some View {
        if tracks.isEmpty {
            ContentUnavailableView(
                "No Windows Captured", systemSymbol: .macwindowBadgePlus,
                description: Text("This session has no recorded windows yet.")
            )
        } else {
            GeometryReader { viewport in
                LuminareSection {
                    LibraryList(items: events, selection: cursorID) { event in
                        cursorID = event?.id
                    } isSelectable: { event in
                        event.windowID != nil
                    } row: { event in
                        timelineRow(event)
                    }
                    .focused($isFocused)
                    .libraryFocus(.timeline, focused: isFocused) { isFocused = true }
                    .onKeyPress(keys: [.return, .rightArrow], phases: .down) { key in
                        guard key.modifiers.isDisjoint(with: [.shift, .control, .option, .command]),
                              let event = events.first(where: { $0.id == cursorID }) else { return .ignored }
                        open(event)
                        return .handled
                    }
                }
                .luminareListFixedHeight(until: max(0, viewport.size.height - 2))
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func timelineRow(_ event: TimelineEvent) -> some View {
        let label = TimelineEventRow(event: event, tracks: tracks, isSelected: event.id == cursorID)
        if event.windowID != nil {
            HStack(spacing: 0) {
                Button { open(event) } label: { label }
                    .buttonStyle(.plain)
                    .focusable(false)
                if case let .segment(id, number, _) = event.kind {
                    Button("Window \(number)") {
                        cursorID = event.id
                        store.send(.windowPickerSelectionChanged(.window(id: id)))
                    }
                    .font(.caption)
                    .buttonStyle(.link)
                    .fixedSize()
                    .padding(.trailing, 12)
                    .accessibilityLabel("Open Window \(number)")
                    .help("Open Window \(number)")
                }
            }
        } else {
            label
        }
    }

    private func open(_ event: TimelineEvent) {
        cursorID = event.id
        switch event.kind {
        case let .segment(id, _, segment): store.send(.windowSegmentSelected(windowID: id, segment: segment))
        case let .window(id, _, _, _, _): store.send(.windowPickerSelectionChanged(.window(id: id)))
        case .gap, .sessionEnd: break
        }
    }
}

private struct TimelineEventRow: View {
    let event: TimelineEvent
    let tracks: [TimelineEvent.Track]
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            TimelineTrackStrip(tracks: tracks, event: event, isSelected: isSelected)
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
        HStack(spacing: 6) {
            timeLabel
            duration(seconds)
            Spacer(minLength: 0)
            if let count {
                let label = String(localized: "\(count) screenshots")
                HStack(spacing: 3) {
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
    }

    @ViewBuilder
    private func duration(_ seconds: TimeInterval) -> some View {
        let time = Duration.seconds(max(0, seconds))
        if time < .seconds(1) {
            Text(time, format: .units(allowed: [.milliseconds], width: .narrow))
        } else {
            let label = Text(time, format: .units(maximumUnitCount: 2))
            ViewThatFits(in: .horizontal) {
                label.fixedSize()
                Text(time, format: .time(pattern: .hourMinuteSecond))
                    .minimumScaleFactor(0.85)
            }
            .lineLimit(1)
            .accessibilityLabel(label)
            .help(label)
        }
    }
}

private struct TimelineTrackStrip: View, Equatable {
    let tracks: [TimelineEvent.Track]
    let event: TimelineEvent
    let isSelected: Bool

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(tracks.count)
            let weight = min(2, max(0.6, step * 0.5))
            let radius: CGFloat = min(isSelected ? 5 : 3.5, step * 0.45)
            let capRadius: CGFloat = min(3, step * 0.35)
            let maxCapY = size.height - capRadius - 1
            let nodeY = size.height / 2
            let gapEnd = size.height * CGFloat(event.unavailableFraction)
            for (index, track) in tracks.enumerated() {
                guard let range = event.visibleRange(of: track) else { continue }
                let x = (CGFloat(index) + 0.5) * step
                let color = laneColor(track.displayNumber - 1)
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
    TimelineGraphView(
        timeline: SessionTimeline(
            sessionID: UUID(),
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
        store: Store(initialState: ViewerFeature.State()) { ViewerFeature() }
    )
    .frame(width: 600, height: 620)
}
