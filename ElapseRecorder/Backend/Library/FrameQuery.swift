import Foundation

/// An immutable description of a chronological frame scope. The descriptor can be retained by
/// presentation, export, and cadence features without retaining every matching frame record.
nonisolated struct FrameQuery: Equatable, Hashable {
    nonisolated enum Scope: Equatable, Hashable {
        case app(bundleIdentifier: String)
        case session(id: UUID)
        case window(sessionID: UUID, windowID: UUID)
    }

    let scope: Scope
    /// A document switch belongs to the new segment. Only the last segment includes its end.
    let capturedAt: ClosedRange<Date>?
    let includesEnd: Bool
    /// Inclusive terminal keyset coordinate used to freeze multi-pass readers such as export.
    let through: FrameCursor?

    init(scope: Scope, capturedAt: ClosedRange<Date>? = nil, includesEnd: Bool = true, through: FrameCursor? = nil) {
        self.scope = scope
        self.capturedAt = capturedAt
        self.includesEnd = includesEnd
        self.through = through
    }
}

extension FrameQuery {
    func matches(_ record: ScreenshotRecord, bundleIdentifier: String) -> Bool {
        let scopeMatches = switch scope {
        case let .app(expectedBundleIdentifier):
            expectedBundleIdentifier == bundleIdentifier
        case let .session(id):
            id == record.sessionID
        case let .window(sessionID, windowID):
            sessionID == record.sessionID && windowID == record.windowID
        }
        guard scopeMatches else { return false }
        if let capturedAt, !capturedAt.contains(record.capturedAt) || (!includesEnd && record.capturedAt == capturedAt.upperBound) { return false }
        guard let through else { return true }
        if record.capturedAt != through.capturedAt {
            return record.capturedAt < through.capturedAt
        }
        return record.id.uuidString <= through.id.uuidString
    }
}

/// Exclusive keyset cursor for a `FrameQuery`. Frames are ordered chronologically by
/// `(capturedAt, id)`, so equal timestamps remain stable and no page can skip or repeat a frame.
nonisolated struct FrameCursor: Equatable, Hashable {
    let capturedAt: Date
    let id: UUID

    init(capturedAt: Date, id: UUID) {
        self.capturedAt = capturedAt
        self.id = id
    }

    init(frame: ScreenshotRecord) {
        self.init(capturedAt: frame.capturedAt, id: frame.id)
    }
}

/// Direction changes which side of the keyset to read, never the export order or scope.
nonisolated enum FramePagePosition: Equatable {
    case first, latest
    case after(FrameCursor), before(FrameCursor)

    var cursor: FrameCursor? {
        switch self {
        case .first, .latest: nil
        case let .after(cursor), let .before(cursor): cursor
        }
    }

    var backwards: Bool {
        switch self {
        case .latest, .before: true
        case .first, .after: false
        }
    }
}

/// Frames always arrive in chronological order. Only an initial gallery page computes a summary;
/// continuation pages and frozen exports must not recount the entire query on every read.
nonisolated struct FramePage: Equatable {
    let frames: [ScreenshotRecord]
    let nextCursor: FrameCursor?
    let totalCount: Int?
    let averageInterval: TimeInterval?

    init(frames: [ScreenshotRecord], nextCursor: FrameCursor?, totalCount: Int? = nil, averageInterval: TimeInterval? = nil) {
        self.frames = frames
        self.nextCursor = nextCursor
        self.totalCount = totalCount
        self.averageInterval = averageInterval
    }

    static let empty = Self(frames: [], nextCursor: nil, totalCount: 0)
}

nonisolated struct FrameQuerySnapshot: Equatable {
    let selection: FrameSelection
    let count: Int

    init(selection: FrameSelection, count: Int) {
        self.selection = selection
        self.count = max(0, count)
    }
}

/// Export/cadence scope. A query represents every matching frame, while explicit ids preserve the
/// user's selection order without widening it to the currently visible presentation page.
nonisolated enum FrameSelection: Equatable, Hashable {
    case query(FrameQuery)
    case ids([UUID])

    var isExplicit: Bool {
        guard case let .ids(ids) = self else { return false }
        return !ids.isEmpty
    }
}
