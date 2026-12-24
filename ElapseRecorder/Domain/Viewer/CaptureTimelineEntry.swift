import Foundation

nonisolated enum CaptureTimelineEntry: Equatable, Identifiable {
    case screenshot(ScreenshotRecord)
    case unavailable(CaptureUnavailableRecord)

    var id: UUID {
        switch self {
        case let .screenshot(record):
            record.id
        case let .unavailable(record):
            record.id
        }
    }

    var screenshot: ScreenshotRecord? {
        guard case let .screenshot(record) = self else { return nil }
        return record
    }

    var occurredAt: Date {
        switch self {
        case let .screenshot(record):
            record.capturedAt
        case let .unavailable(record):
            record.startedAt
        }
    }
}

extension RandomAccessCollection where Element == CaptureTimelineEntry, Index == Int {
    func selection(from anchor: UUID, through cursor: UUID) -> Set<UUID>? {
        guard let start = firstIndex(where: { $0.id == anchor }),
              let end = firstIndex(where: { $0.id == cursor }) else { return nil }
        return Set(self[Swift.min(start, end) ... Swift.max(start, end)].lazy.compactMap { $0.screenshot?.id })
    }

    /// Offsets are grid positions, including gap cells. Never land on a gap.
    func screenshot(from index: Int, offset: Int) -> ScreenshotRecord? {
        let direction = offset < 0 ? -1 : 1
        var target = index + offset
        while indices.contains(target) {
            if case let .screenshot(frame) = self[target] { return frame }
            target += direction
        }
        return nil
    }
}
