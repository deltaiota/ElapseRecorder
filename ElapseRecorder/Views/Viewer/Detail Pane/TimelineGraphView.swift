import Foundation
import SFSafeSymbols
import SwiftUI

private let timelinePalette: [Color] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .red]

private func laneColor(_ index: Int) -> Color {
    timelinePalette[index % timelinePalette.count]
}

/// Time determines the order, not the row height. Keep the scroll anchor in the parent
/// so leaving the timeline to browse a segment doesn't lose the reading position.
struct TimelineGraphView: View {
    @Binding private var scrollAnchor: TimelineEvent.RowID?
    private let events: [TimelineEvent]
    private let tracks: [WindowLane]
    private let selectedID: TimelineEvent.RowID?
    private let onSelectWindow: (UUID) -> Void
    private let onSelectSegment: (UUID, WindowTitleSegment) -> Void

    init(
        timeline: SessionTimeline,
        selectedWindowID: UUID?,
        selectedSegmentID: UUID?,
        scrollAnchor: Binding<TimelineEvent.RowID?>,
        onSelectWindow: @escaping (UUID) -> Void,
        onSelectSegment: @escaping (UUID, WindowTitleSegment) -> Void
    ) {
        events = TimelineEvent.events(in: timeline)
        tracks = timeline.lanes
        if let selectedWindowID, let selectedSegmentID {
            selectedID = .segment(windowID: selectedWindowID, segmentID: selectedSegmentID)
        } else if let selectedWindowID {
            selectedID = .window(selectedWindowID)
        } else {
            selectedID = nil
        }
        _scrollAnchor = scrollAnchor
        self.onSelectWindow = onSelectWindow
        self.onSelectSegment = onSelectSegment
    }

    var body: some View {
        if tracks.isEmpty {
            ContentUnavailableView(
                "No Windows Captured", systemSymbol: .macwindowBadgePlus,
                description: Text("This session has no recorded windows yet.")
            )
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(events) { event in
                        TimelineEventRow(
                            event: event, tracks: tracks, isSelected: isSelected(event),
                            onSelectWindow: onSelectWindow, onSelectSegment: onSelectSegment
                        )
                    }
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollAnchor, anchor: .top)
            .background(.background)
        }
    }

    private func isSelected(_ event: TimelineEvent) -> Bool {
        if case let .window(windowID)? = selectedID { return event.windowID == windowID }
        return event.id == selectedID
    }
}

private struct TimelineEventRow: View {
    let event: TimelineEvent
    let tracks: [WindowLane]
    let isSelected: Bool
    let onSelectWindow: (UUID) -> Void
    let onSelectSegment: (UUID, WindowTitleSegment) -> Void

    private var trackWidth: CGFloat { min(60, CGFloat(tracks.count) * 16) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            timeLabel.frame(width: 54, alignment: .trailing)
            TimelineTrackStrip(tracks: tracks, event: event, isSelected: isSelected)
                .equatable()
                .frame(width: trackWidth)
                .frame(minHeight: 56, maxHeight: .infinity)
                .accessibilityHidden(true)
            VStack(spacing: 0) {
                content.frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                Divider()
            }
        }
        .padding(.horizontal, 12)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.accentColor.opacity(0.12))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var timeLabel: some View {
        let date = event.timestamp
        let preciseTime = Text(date, format: .dateTime.year().month().day().hour().minute().second())
        return VStack(alignment: .trailing, spacing: 2) {
            Text(date, format: .dateTime.hour().minute())
                .font(.caption.monospacedDigit())
            if event.startsDay {
                Text(date, format: .dateTime.month(.abbreviated).day()).font(.caption2)
            }
        }
        .foregroundStyle(.secondary)
        .padding(.top, 11)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .help(preciseTime)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(preciseTime)
    }

    @ViewBuilder
    private var content: some View {
        switch event.kind {
        case let .segment(windowID, number, segment):
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    onSelectSegment(windowID, segment)
                } label: {
                    titleRow(segment.displayTitle, count: segment.screenshotCount)
                }
                .buttonStyle(.plain)
                .help(segment.displayTitle)
                HStack(spacing: 5) {
                    Button("Window \(number)") { onSelectWindow(windowID) }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityLabel("Open Window \(number)")
                        .help("Open Window \(number)")
                    Text(verbatim: "·").accessibilityHidden(true)
                    duration(segment.endedAt.timeIntervalSince(segment.startedAt))
                }
                .foregroundStyle(.secondary)
                .font(.caption)
                .padding(.bottom, 6)
            }
        case let .window(windowID, number, start, end, count):
            Button {
                onSelectWindow(windowID)
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    titleRow(String(localized: "Window \(number)"), count: count)
                    duration(end.timeIntervalSince(start))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        case let .gap(start, end):
            HStack(spacing: 6) {
                Text("Capture unavailable")
                duration(end.timeIntervalSince(start))
            }
            .foregroundStyle(.secondary)
            .font(.callout)
        case .sessionEnd:
            Text("Session ended").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func titleRow(_ title: String, count: Int) -> some View {
        let countLabel = String(localized: "\(count) screenshots")
        return HStack(spacing: 6) {
            Text(title)
                .font(.body.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            ViewThatFits(in: .horizontal) {
                Text(countLabel).fixedSize()
                Label(count.formatted(), systemSymbol: .photo)
            }
            .foregroundStyle(.secondary)
            .font(.caption)
            .lineLimit(1)
            .accessibilityLabel(countLabel)
            Image(systemSymbol: .chevronCompactRight)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 26)
        .contentShape(.rect)
    }

    private func duration(_ seconds: TimeInterval) -> Text {
        let time = Duration.seconds(max(0, seconds))
        return Text(time < .seconds(1)
            ? time.formatted(.units(allowed: [.milliseconds]))
            : time.formatted(.units(maximumUnitCount: 2)))
    }
}

private struct TimelineTrackStrip: View, Equatable {
    let tracks: [WindowLane]
    let event: TimelineEvent
    let isSelected: Bool

    var body: some View {
        Canvas { context, size in
            let step = (size.width - 14) / CGFloat(max(1, tracks.count - 1))
            let weight = tracks.count > 1 ? min(2.5, max(0.6, step * 0.5)) : 2.5
            let nodeY: CGFloat = 18
            let time = event.timestamp
            let interval = event.intervalEnd.timeIntervalSince(time)
            func position(_ date: Date) -> CGFloat {
                guard interval > 0 else { return size.height }
                return min(size.height, nodeY + size.height * CGFloat(date.timeIntervalSince(time) / interval))
            }
            for (index, track) in tracks.enumerated() where track.bornAt <= time && track.diedAt >= time {
                let x = tracks.count == 1 ? size.width / 2 : 7 + CGFloat(index) * step
                let color = laneColor(track.displayNumber - 1)
                let hasNode = track.windowID == event.windowID
                let start = track.bornAt == time ? nodeY : 0
                let endsHere = track.diedAt < event.intervalEnd || track.diedAt == time
                let end = endsHere ? min(size.height - 4, track.diedAt == time ? nodeY : position(track.diedAt)) : size.height
                let split = event.unavailableUntil.map { min(end, position($0)) } ?? start
                if split > start {
                    context.stroke(
                        line(from: start, to: split, at: x), with: .color(color.opacity(0.55)),
                        style: .init(lineWidth: weight, lineCap: .round, dash: [1, 4])
                    )
                }
                if end > split {
                    context.stroke(line(from: split, to: end, at: x), with: .color(color.opacity(0.85)), lineWidth: weight)
                }
                if endsHere, !hasNode || end - start > 8 {
                    context.stroke(Path(ellipseIn: CGRect(x: x - 3, y: end - 3, width: 6, height: 6)),
                                   with: .color(color), lineWidth: 1.5)
                }
                if hasNode {
                    let node = CGRect(x: x - 4, y: nodeY - 4, width: 8, height: 8)
                    context.fill(Path(ellipseIn: node), with: .color(color))
                    if isSelected {
                        context.stroke(Path(ellipseIn: node.insetBy(dx: -2, dy: -2)), with: .color(color), lineWidth: 1)
                    }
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
        selectedWindowID: nil,
        selectedSegmentID: nil,
        scrollAnchor: .constant(nil),
        onSelectWindow: { _ in },
        onSelectSegment: { _, _ in }
    )
    .frame(width: 500, height: 620)
}
