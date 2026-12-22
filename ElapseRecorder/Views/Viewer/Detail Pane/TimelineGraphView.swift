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
    @Binding private var selection: TimelineEvent.RowID?
    @Binding private var scrollAnchor: TimelineEvent.RowID?
    private let events: [TimelineEvent]
    private let tracks: [TimelineEvent.Track]
    private let onOpen: (UUID, WindowTitleSegment?) -> Void

    init(
        timeline: SessionTimeline,
        selection: Binding<TimelineEvent.RowID?>,
        scrollAnchor: Binding<TimelineEvent.RowID?>,
        onOpen: @escaping (UUID, WindowTitleSegment?) -> Void
    ) {
        events = TimelineEvent.events(in: timeline)
        tracks = TimelineEvent.tracks(for: timeline.lanes, events: events)
        _selection = selection
        _scrollAnchor = scrollAnchor
        self.onOpen = onOpen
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
                        let next = event.index + 1
                        TimelineEventRow(
                            event: event, tracks: tracks, isSelected: selection == event.id,
                            showsDivider: next < events.count && events[next].id != selection
                        ) { windowID, segment in
                            // Opening the whole window from a title still has one origin row.
                            selection = event.id
                            onOpen(windowID, segment)
                        }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.top, 14, for: .scrollContent)
            .scrollPosition(id: $scrollAnchor, anchor: .top)
        }
    }
}

private struct TimelineEventRow: View {
    let event: TimelineEvent
    let tracks: [TimelineEvent.Track]
    let isSelected: Bool
    let showsDivider: Bool
    let onOpen: (UUID, WindowTitleSegment?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            timeLabel.frame(width: 46, alignment: .trailing)
            TimelineTrackStrip(tracks: tracks, event: event, isSelected: isSelected)
                .equatable()
                .frame(width: min(60, CGFloat(tracks.count) * 16))
                .accessibilityHidden(true)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) {
                    if showsDivider, !isSelected { Divider() }
                }
        }
        .frame(height: 56)
        .padding(.horizontal, 12)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
            }
        }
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
                    onOpen(windowID, segment)
                } label: {
                    titleRow(segment.displayTitle)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .help(segment.displayTitle)
                metadata(duration: segment.endedAt.timeIntervalSince(segment.startedAt), count: segment.screenshotCount) {
                    Button("Window \(number)") { onOpen(windowID, nil) }
                        .buttonStyle(.link)
                        .foregroundStyle(.link)
                        .fixedSize()
                        .accessibilityLabel("Open Window \(number)")
                        .help("Open Window \(number)")
                    Text(verbatim: "·").accessibilityHidden(true)
                }
            }
        case let .window(windowID, number, start, end, count):
            Button {
                onOpen(windowID, nil)
            } label: {
                VStack(alignment: .leading, spacing: 0) {
                    titleRow(String(localized: "Window \(number)"))
                    metadata(duration: end.timeIntervalSince(start), count: count) {}
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        case let .gap(start, end):
            HStack(spacing: 6) {
                Text("Capture unavailable")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                duration(end.timeIntervalSince(start))
                    .font(.caption.monospacedDigit())
            }
            .foregroundStyle(.secondary)
            .font(.callout)
        case .sessionEnd:
            Text("Session ended").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func titleRow(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Image(systemSymbol: .chevronCompactRight)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 20)
        .contentShape(.rect)
    }

    private func metadata(duration seconds: TimeInterval, count: Int, @ViewBuilder window: () -> some View) -> some View {
        let countLabel = String(localized: "\(count) screenshots")
        return HStack(spacing: 4) {
            window()
            duration(seconds)
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                Image(systemSymbol: .photo)
                Text(count, format: .number)
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(countLabel)
            .help(countLabel)
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .frame(minHeight: 20)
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
        selection: .constant(nil),
        scrollAnchor: .constant(nil),
        onOpen: { _, _ in }
    )
    .frame(width: 500, height: 620)
}
