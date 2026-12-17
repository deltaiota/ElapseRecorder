import Foundation

/// One stable row in the viewer timeline. Rows are chronological rather than grouped by
/// window, so simultaneous window activity remains comparable in a single event stream.
nonisolated struct TimelineEvent: Equatable, Identifiable {
    nonisolated enum RowID: Hashable {
        case window(UUID)
        case segment(windowID: UUID, segmentID: UUID)
        case gap(startedAt: Date)
        case sessionEnd(UUID)
    }

    nonisolated enum Kind: Equatable {
        case window(
            windowID: UUID,
            displayNumber: Int,
            startedAt: Date,
            endedAt: Date,
            screenshotCount: Int
        )
        case segment(windowID: UUID, displayNumber: Int, segment: WindowTitleSegment)
        case gap(startedAt: Date, endedAt: Date)
        case sessionEnd
    }

    let id: RowID
    let timestamp: Date
    let kind: Kind
    private(set) var intervalEnd: Date = .distantPast
    private(set) var unavailableUntil: Date?
    private(set) var startsDay = false

    var windowID: UUID? {
        switch kind {
        case let .window(windowID, _, _, _, _), let .segment(windowID, _, _):
            windowID
        case .gap, .sessionEnd:
            nil
        }
    }

    /// Projects persisted lanes into one deterministic stream. Overlapping and touching
    /// unavailable spans are merged so the same outage is not announced more than once.
    static func events(in timeline: SessionTimeline) -> [TimelineEvent] {
        var result: [TimelineEvent] = []
        var end = timeline.endedAt ?? timeline.startedAt
        for lane in timeline.lanes {
            end = max(end, lane.diedAt)
            if lane.segments.first?.startedAt != lane.bornAt {
                result.append(
                    TimelineEvent(
                        id: .window(lane.windowID),
                        timestamp: lane.bornAt,
                        kind: .window(
                            windowID: lane.windowID,
                            displayNumber: lane.displayNumber,
                            startedAt: lane.bornAt,
                            endedAt: lane.diedAt,
                            screenshotCount: lane.screenshotCount
                        )
                    )
                )
            }

            for segment in lane.segments {
                result.append(
                    TimelineEvent(
                        id: .segment(windowID: lane.windowID, segmentID: segment.id),
                        timestamp: segment.startedAt,
                        kind: .segment(
                            windowID: lane.windowID,
                            displayNumber: lane.displayNumber,
                            segment: segment
                        )
                    )
                )
            }
        }

        for span in mergedUnavailableSpans(timeline.unavailableSpans, notBefore: timeline.startedAt) {
            end = max(end, span.endedAt)
            result.append(
                TimelineEvent(
                    id: .gap(startedAt: span.startedAt),
                    timestamp: span.startedAt,
                    kind: .gap(startedAt: span.startedAt, endedAt: span.endedAt)
                )
            )
        }

        if let endedAt = timeline.endedAt {
            result.append(
                TimelineEvent(
                    id: .sessionEnd(timeline.sessionID),
                    timestamp: endedAt,
                    kind: .sessionEnd
                )
            )
        }

        result.sort(by: eventComesBefore)

        // Every gap starts a row. A row can therefore have only one unavailable prefix,
        // even when another window opens or changes title in the middle of an outage.
        let calendar = Calendar.current
        var gapEnd: Date?
        for index in result.indices {
            let date = result[index].timestamp
            if case let .gap(_, until) = result[index].kind { gapEnd = until }
            if let gapEnd, gapEnd > date { result[index].unavailableUntil = gapEnd }
            let next = index + 1 < result.count ? result[index + 1].timestamp : end
            result[index].intervalEnd = max(date, next)
            let newDay = index == 0 || !calendar.isDate(result[index - 1].timestamp, inSameDayAs: date)
            result[index].startsDay = newDay
        }
        return result
    }

    private static func mergedUnavailableSpans(_ spans: [TimeSpan], notBefore lowerBound: Date) -> [TimeSpan] {
        let sorted = spans.compactMap { span -> TimeSpan? in
            let start = max(lowerBound, span.startedAt)
            guard start < span.endedAt else { return nil }
            return TimeSpan(startedAt: start, endedAt: span.endedAt)
        }
        .sorted {
            if $0.startedAt != $1.startedAt {
                return $0.startedAt < $1.startedAt
            }
            return $0.endedAt < $1.endedAt
        }

        var merged: [TimeSpan] = []
        for span in sorted {
            guard let last = merged.last else {
                merged.append(span)
                continue
            }
            if span.startedAt <= last.endedAt {
                merged[merged.count - 1].endedAt = max(last.endedAt, span.endedAt)
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    private static func eventComesBefore(_ lhs: TimelineEvent, _ rhs: TimelineEvent) -> Bool {
        if lhs.timestamp != rhs.timestamp {
            return lhs.timestamp < rhs.timestamp
        }
        if lhs.tieRank != rhs.tieRank {
            return lhs.tieRank < rhs.tieRank
        }
        if lhs.displayNumber != rhs.displayNumber {
            return lhs.displayNumber < rhs.displayNumber
        }
        // Preserve the observed title order for changes recorded at the same instant.
        return false
    }

    private var tieRank: Int {
        switch kind {
        case .window: 0
        case .segment: 1
        case .gap: 2
        case .sessionEnd: 3
        }
    }

    private var displayNumber: Int {
        switch kind {
        case let .window(_, displayNumber, _, _, _), let .segment(_, displayNumber, _):
            displayNumber
        case .gap, .sessionEnd:
            .max
        }
    }
}
