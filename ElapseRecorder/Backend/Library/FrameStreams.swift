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
        struct WindowRun: Hashable {
            let sessionID: UUID
            let windowID: UUID
        }

        var previousByRun: [WindowRun: Date] = [:]
        var intervalTotal: TimeInterval = 0
        var intervalCount = 0
        for try await record in records(for: selection) {
            let run = WindowRun(sessionID: record.sessionID, windowID: record.windowID)
            if let previous = previousByRun[run] {
                intervalTotal += max(0, record.capturedAt.timeIntervalSince(previous))
                intervalCount += 1
            }
            previousByRun[run] = record.capturedAt
        }
        guard intervalCount > 0 else { return nil }
        return intervalTotal / Double(intervalCount)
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

/// Builds the option-filtered export source and computes its exact count with the same streaming
/// state machine. This preserves progress/output-count semantics without retaining frame records.
nonisolated enum ExportFrameStreams {
    typealias MissingHashResolver = @Sendable (ExportFrame) async throws -> UInt64

    private actor SelectedFrameSource {
        private let source: ExportFrameStream
        private let options: ExportOptions
        private let resolvedHashes: [UInt64]
        private var iterator: AsyncThrowingStream<ExportFrame, Error>.Iterator?
        private var sourceIndex = 0
        private var previousHash: UInt64?

        init(source: ExportFrameStream, options: ExportOptions, resolvedHashes: [UInt64]) {
            self.source = source
            self.options = options
            self.resolvedHashes = resolvedHashes
        }

        func next() async throws -> ExportFrame? {
            try Task.checkCancellation()
            var current = iterator ?? source.stream().makeAsyncIterator()
            defer { iterator = current }
            while let frame = try await current.next() {
                try Task.checkCancellation()
                defer { sourceIndex += 1 }
                guard ExportFrameStreams.shouldKeep(
                    index: sourceIndex,
                    options: options,
                    hashes: resolvedHashes,
                    previousHash: &previousHash
                ) else { continue }
                return frame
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
        options: ExportOptions,
        resolveMissingHash: @escaping MissingHashResolver
    ) async throws -> ExportFrameStream {
        guard options.skipSimilarFrames || options.trimRange != nil else { return source }
        var resolvedHashes: [UInt64] = []
        if options.skipSimilarFrames {
            resolvedHashes.reserveCapacity(source.count)
            for try await frame in source.stream() {
                try resolvedHashes.append(
                    frame.perceptualHash == 0
                        ? await resolveMissingHash(frame)
                        : frame.perceptualHash
                )
            }
            try Task.checkCancellation()
            guard resolvedHashes.count == source.count else {
                throw TimelapseExportError.sourceChanged(expectedFrameCount: source.count, actualFrameCount: resolvedHashes.count)
            }
        }

        let candidateCount = source.count
        var previousHash: UInt64?
        let selectedCount = (0 ..< candidateCount).reduce(into: 0) { count, index in
            if shouldKeep(
                index: index,
                options: options,
                hashes: resolvedHashes,
                previousHash: &previousHash
            ) {
                count += 1
            }
        }
        let immutableHashes = resolvedHashes

        return ExportFrameStream(selection: source.selection, count: selectedCount) {
            selectedFrames(source: source, options: options, resolvedHashes: immutableHashes)
        }
    }

    private static func selectedFrames(
        source: ExportFrameStream,
        options: ExportOptions,
        resolvedHashes: [UInt64]
    ) -> AsyncThrowingStream<ExportFrame, Error> {
        let selectedSource = SelectedFrameSource(
            source: source,
            options: options,
            resolvedHashes: resolvedHashes
        )
        return AsyncThrowingStream(unfolding: {
            try await selectedSource.next()
        })
    }

    private static func shouldKeep(
        index: Int,
        options: ExportOptions,
        hashes: [UInt64],
        previousHash: inout UInt64?
    ) -> Bool {
        if let trim = options.trimRange, !trim.contains(index) { return false }
        guard options.skipSimilarFrames, hashes.indices.contains(index) else { return true }
        let hash = hashes[index]
        if let previousHash,
           PerceptualHash.distance(previousHash, hash) <= ExportFrameFilter.similarityThreshold
        {
            return false
        }
        previousHash = hash
        return true
    }
}
