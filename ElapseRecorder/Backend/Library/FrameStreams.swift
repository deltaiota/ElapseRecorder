import Foundation

/// Pull-based state for a single record stream. A page is retained only until its records have
/// been consumed; the next page is not requested until the consumer asks for another record.
private actor FrameRecordSource {
    private let selection: FrameSelection
    private let pageSize: Int
    private let page: @Sendable (FrameQuery, FramePagePosition, Int) async throws -> FramePage
    private let byID: @Sendable ([UUID]) async throws -> [ScreenshotRecord]

    private var cursor: FrameCursor?
    private var explicitIndex = 0
    private var bufferedRecords: [ScreenshotRecord] = []
    private var bufferedIndex = 0
    private var isFinished = false

    init(
        selection: FrameSelection,
        pageSize: Int,
        page: @escaping @Sendable (FrameQuery, FramePagePosition, Int) async throws -> FramePage,
        byID: @escaping @Sendable ([UUID]) async throws -> [ScreenshotRecord]
    ) {
        self.selection = selection
        self.pageSize = pageSize
        self.page = page
        self.byID = byID
    }

    func next() async throws -> ScreenshotRecord? {
        try Task.checkCancellation()

        while true {
            if bufferedIndex < bufferedRecords.count {
                let record = bufferedRecords[bufferedIndex]
                bufferedIndex += 1
                return record
            }

            bufferedRecords = []
            bufferedIndex = 0
            guard !isFinished else { return nil }

            switch selection {
            case let .query(query):
                let previousCursor = cursor
                let loaded = try await page(query, previousCursor.map(FramePagePosition.after) ?? .first, pageSize)
                try Task.checkCancellation()

                bufferedRecords = loaded.frames
                guard loaded.nextCursor != previousCursor else {
                    // A malformed persistence implementation must not spin forever.
                    isFinished = true
                    continue
                }
                cursor = loaded.nextCursor
                isFinished = cursor == nil

            case let .ids(ids):
                guard explicitIndex < ids.endIndex else {
                    isFinished = true
                    continue
                }

                let end = ids.index(
                    explicitIndex,
                    offsetBy: pageSize,
                    limitedBy: ids.endIndex
                ) ?? ids.endIndex
                let requestedIDs = Array(ids[explicitIndex ..< end])
                explicitIndex = end

                let loaded = try await byID(requestedIDs)
                try Task.checkCancellation()
                if loaded.count == requestedIDs.count,
                   zip(loaded, requestedIDs).allSatisfy({ $0.id == $1 })
                {
                    bufferedRecords = loaded
                } else {
                    var recordsByID: [UUID: ScreenshotRecord] = [:]
                    recordsByID.reserveCapacity(loaded.count)
                    for record in loaded {
                        recordsByID[record.id] = record
                    }
                    bufferedRecords = requestedIDs.compactMap { recordsByID[$0] }
                }
                isFinished = explicitIndex == ids.endIndex
            }
        }
    }
}

/// Gaps between windows or sessions aren't capture intervals, even in a mixed selection.
nonisolated struct FrameCadence {
    private struct Run: Hashable {
        let sessionID: UUID
        let windowID: UUID
    }

    private var previous: [Run: Date] = [:]
    private var total: TimeInterval = 0
    private var count = 0

    var average: TimeInterval? { count > 0 ? total / Double(count) : nil }

    mutating func include(_ record: ScreenshotRecord) {
        let run = Run(sessionID: record.sessionID, windowID: record.windowID)
        if let last = previous.updateValue(record.capturedAt, forKey: run) {
            total += max(0, record.capturedAt.timeIntervalSince(last))
            count += 1
        }
    }
}

/// Sendable persistence endpoints used to restart a query stream without retaining its records.
nonisolated struct FramePageLoader {
    var page: @Sendable (_ query: FrameQuery, _ position: FramePagePosition, _ limit: Int) async throws -> FramePage
    var count: @Sendable (_ query: FrameQuery) async throws -> Int
    var snapshot: @Sendable (_ query: FrameQuery) async throws -> FrameQuerySnapshot
    var byID: @Sendable (_ ids: [UUID]) async throws -> [ScreenshotRecord]

    init(persistence: PersistenceClient) {
        page = persistence.framePage
        snapshot = persistence.frameQuerySnapshot
        count = persistence.frameCount
        byID = persistence.framesByID
    }

    func count(for selection: FrameSelection) async throws -> Int {
        switch selection {
        case let .query(query):
            return try await count(query)
        case let .ids(ids):
            return ids.count
        }
    }

    func snapshot(for selection: FrameSelection) async throws -> FrameQuerySnapshot {
        switch selection {
        case let .query(query):
            return try await snapshot(query)
        case let .ids(ids):
            return FrameQuerySnapshot(selection: selection, count: ids.count)
        }
    }

    /// Returns a restartable stream. Query and explicit-id paths both fetch fixed-size pages and
    /// yield one descriptor at a time, so consumers never retain the complete frame array.
    func records(
        for selection: FrameSelection,
        pageSize: Int = 256
    ) -> AsyncThrowingStream<ScreenshotRecord, Error> {
        let source = recordSource(for: selection, pageSize: pageSize)
        return AsyncThrowingStream(unfolding: {
            try await source.next()
        })
    }

    func exportFrames(
        for selection: FrameSelection,
        pageSize: Int = 256
    ) -> AsyncThrowingStream<ExportFrame, Error> {
        let source = recordSource(for: selection, pageSize: pageSize)
        return AsyncThrowingStream(unfolding: {
            try await source.next().map(ExportFrame.init(record:))
        })
    }

    private func recordSource(
        for selection: FrameSelection,
        pageSize: Int
    ) -> FrameRecordSource {
        FrameRecordSource(
            selection: selection,
            pageSize: min(1000, max(1, pageSize)),
            page: page,
            byID: byID
        )
    }

    func averageInterval(for selection: FrameSelection) async throws -> TimeInterval? {
        var cadence = FrameCadence()
        for try await record in records(for: selection) {
            cadence.include(record)
        }
        return cadence.average
    }
}

nonisolated extension ExportFrame {
    init(record: ScreenshotRecord) {
        self.init(
            url: record.fileURL,
            pixelWidth: record.pixelWidth,
            pixelHeight: record.pixelHeight,
            capturedAt: record.capturedAt,
            perceptualHash: record.perceptualHash,
            videoURL: record.videoURL,
            videoFrameIndex: record.videoFrameIndex,
            videoPTSValue: record.videoPTSValue,
            videoPTSTimescale: record.videoPTSTimescale
        )
    }
}

/// The save panel reads stored hashes once. Both encoder passes replay the same trim and
/// keep decisions, without retaining frame descriptors or decoding a trimmed-out image.
nonisolated enum ExportFrameStreams {
    typealias MissingHashResolver = @Sendable (ExportFrame) async throws -> UInt64

    private actor SelectedFrameSource {
        private let source: ExportFrameStream
        private let range: Range<Int>
        private let keep: [Bool]
        private var iterator: AsyncThrowingStream<ExportFrame, Error>.Iterator?
        private var sourceIndex = 0

        init(source: ExportFrameStream, range: Range<Int>, keep: [Bool]) {
            self.source = source
            self.range = range
            self.keep = keep
        }

        func next() async throws -> ExportFrame? {
            try Task.checkCancellation()
            var current = iterator ?? source.stream().makeAsyncIterator()
            defer { iterator = current }
            while sourceIndex < range.upperBound {
                guard let frame = try await current.next() else {
                    try Task.checkCancellation()
                    throw TimelapseExportError.sourceChanged(expectedFrameCount: source.count, actualFrameCount: sourceIndex)
                }
                try Task.checkCancellation()
                defer { sourceIndex += 1 }
                guard sourceIndex >= range.lowerBound else { continue }
                if keep.isEmpty || keep[sourceIndex - range.lowerBound] { return frame }
            }
            return nil
        }
    }

    static func storedHashes(in source: ExportFrameStream) async throws -> [UInt64] {
        var hashes: [UInt64] = []
        hashes.reserveCapacity(source.count)
        for try await frame in source.stream() {
            hashes.append(frame.perceptualHash)
        }
        try Task.checkCancellation()
        guard hashes.count == source.count else {
            throw TimelapseExportError.sourceChanged(expectedFrameCount: source.count, actualFrameCount: hashes.count)
        }
        return hashes
    }

    static func filtered(
        source: ExportFrameStream,
        storedHashes: [UInt64],
        options: ExportOptions,
        resolveMissingHash: MissingHashResolver
    ) async throws -> ExportFrameStream {
        guard options.skipSimilarFrames || options.trimRange != nil else { return source }
        let range = options.trimRange.map { Range($0).clamped(to: storedHashes.indices) } ?? storedHashes.indices
        let keep = options.skipSimilarFrames
            ? try await keepMask(source: source, hashes: storedHashes[range], resolveMissingHash: resolveMissingHash)
            : []
        let count = keep.isEmpty ? range.count : keep.count { $0 }
        guard count != source.count else { return source }
        return ExportFrameStream(selection: source.selection, count: count) {
            let selected = SelectedFrameSource(source: source, range: range, keep: keep)
            return AsyncThrowingStream(unfolding: { try await selected.next() })
        }
    }

    private static func keepMask(
        source: ExportFrameStream,
        hashes: ArraySlice<UInt64>,
        resolveMissingHash: MissingHashResolver
    ) async throws -> [Bool] {
        var filter = ExportFrameFilter()
        guard hashes.contains(0) else {
            return hashes.map { filter.shouldKeep($0) }
        }

        var keep: [Bool] = []
        keep.reserveCapacity(hashes.count)
        var index = 0
        for try await frame in source.stream() {
            try Task.checkCancellation()
            defer { index += 1 }
            guard hashes.indices.contains(index) else { continue }
            let hash = hashes[index] == 0 ? try await resolveMissingHash(frame) : hashes[index]
            keep.append(filter.shouldKeep(hash))
        }
        try Task.checkCancellation()
        guard index == source.count else {
            throw TimelapseExportError.sourceChanged(expectedFrameCount: source.count, actualFrameCount: index)
        }
        return keep
    }
}
