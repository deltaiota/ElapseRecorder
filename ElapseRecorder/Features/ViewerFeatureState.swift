import Foundation

extension ViewerFeature.State {
    var selectedSession: CaptureSessionSummary? {
        guard let selectedSessionID else { return nil }
        return sessions.first { $0.id == selectedSessionID }
    }

    /// One selected screenshot is the preview cursor. Only a multi-selection narrows the
    /// export, and its chronological IDs must remain intact across page changes.
    var exportSelection: FrameSelection? {
        if selectedScreenshotIDs.count >= 2 {
            guard case let .ids(ids) = cadenceSelection, ids.count == selectedScreenshotIDs.count else { return nil }
            return .ids(ids)
        }
        guard frameTotalCount > 0, let frameQuery else { return nil }
        return .query(frameQuery)
    }

    /// A friendly default file name for an exported timelapse, based on the current app and
    /// session selection.
    var exportSuggestedFileName: String {
        let appName = selectedBundleIdentifier
            .flatMap { id in apps.first { $0.bundleIdentifier == id } }?
            .displayName ?? "Capture"

        if let startedAt = selectedSession?.startedAt {
            let stamp = startedAt.formatted(
                .verbatim(
                    "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)",
                    timeZone: .current,
                    calendar: .current
                )
            )
            return "\(appName) Timelapse \(stamp)"
        }
        return "\(appName) Timelapse"
    }

    mutating func clearSelection() {
        selectedBundleIdentifier = nil
        sessions = []
        isLoading = false
        isLoadingSessions = false
        clearSessionSelection()
    }

    mutating func clearSessionSelection() {
        selectedSessionID = nil
        selectedWindowID = nil
        selectedSegment = nil
        clearScreenshotSelection()
        isShowingFlatGallery = false
        windows = []
        sessionTimeline = nil
        windowTimelineEntries = []
        flatTimelineEntries = []
        clearFramePage()
    }

    mutating func clearFramePage() {
        frameQuery = nil
        nextFramePage = nil
        frameTotalCount = 0
        scopeAverageInterval = nil
        isLoadingMoreFrames = false
        averageScreenshotInterval = nil
        cadenceSelection = nil
    }

    /// Applies one persisted capture without re-querying and copying the full library. This path
    /// runs once per frame, so it must stay proportional to the small summary/timeline surfaces
    /// being updated rather than to the total number of stored screenshots.
    mutating func recordCapturedScreenshot(
        _ record: ScreenshotRecord,
        bundleIdentifier: String
    ) -> Bool {
        let matchesCurrentQuery = frameQuery?.matches(record, bundleIdentifier: bundleIdentifier) == true
        let appIndex = apps.firstIndex { $0.bundleIdentifier == bundleIdentifier }
        if let index = appIndex {
            let previousLastCapture = apps[index].lastCapturedAt
            apps[index].screenshotCount += 1
            apps[index].sizeBytes += record.fileSizeBytes
            apps[index].lastCapturedAt = max(previousLastCapture ?? record.capturedAt, record.capturedAt)

            if let session = sessions.first(where: { $0.id == record.sessionID }),
               session.endedAt == nil
            {
                let priorEnd = max(session.startedAt, previousLastCapture ?? session.startedAt)
                apps[index].totalActiveDuration += max(0, record.capturedAt.timeIntervalSince(priorEnd))
            }
        }

        if let index = sessions.firstIndex(where: { $0.id == record.sessionID }) {
            sessions[index].screenshotCount += 1
            sessions[index].sizeBytes += record.fileSizeBytes
        }
        if let index = windows.firstIndex(where: { $0.id == record.windowID }) {
            windows[index].screenshotCount += 1
        }

        // A live frame is newer than *all* remaining pages, not just the displayed prefix.
        // Inserting it before unloaded pages breaks chronological order and Shift-selection.
        if case .after = nextFramePage {
            if matchesCurrentQuery { frameTotalCount += 1 }
        } else if matchesCurrentQuery || frameQuery == nil {
            let inserted: Bool
            if isShowingFlatGallery, selectedBundleIdentifier == bundleIdentifier {
                inserted = Self.appendIfNew(.screenshot(record), to: &flatTimelineEntries)
            } else if selectedSessionID == record.sessionID, matchesCurrentQuery || selectedWindowID == record.windowID {
                inserted = Self.appendIfNew(.screenshot(record), to: &windowTimelineEntries)
            } else {
                inserted = false
            }
            if matchesCurrentQuery, inserted { frameTotalCount += 1 }
        }

        if var timeline = sessionTimeline,
           timeline.sessionID == record.sessionID,
           let laneIndex = timeline.lanes.firstIndex(where: { $0.windowID == record.windowID })
        {
            timeline.lanes[laneIndex].diedAt = max(timeline.lanes[laneIndex].diedAt, record.capturedAt)
            timeline.lanes[laneIndex].screenshotCount += 1
            if let segmentIndex = timeline.lanes[laneIndex].segments.lastIndex(where: { record.capturedAt >= $0.startedAt }) {
                timeline.lanes[laneIndex].segments[segmentIndex].screenshotCount += 1
                if timeline.lanes[laneIndex].segments[segmentIndex].endedAt < record.capturedAt {
                    timeline.lanes[laneIndex].segments[segmentIndex].endedAt = record.capturedAt
                }
            }
            sessionTimeline = timeline
        }
        return appIndex != nil
    }

    mutating func recordCaptureUnavailable(_ record: CaptureUnavailableRecord) {
        guard selectedSessionID == record.sessionID else { return }

        let entry = CaptureTimelineEntry.unavailable(record)
        if windowPickerSelection != nil, selectedSegment == nil {
            Self.upsert(entry, in: &windowTimelineEntries)
        }
        if var timeline = sessionTimeline, timeline.sessionID == record.sessionID {
            if let index = timeline.unavailableSpans.lastIndex(where: { $0.startedAt == record.startedAt }) {
                timeline.unavailableSpans[index].endedAt = record.endedAt
            } else {
                timeline.unavailableSpans.append(TimeSpan(startedAt: record.startedAt, endedAt: record.endedAt))
            }
            sessionTimeline = timeline
        }
    }

    private static func appendIfNew(_ entry: CaptureTimelineEntry, to entries: inout [CaptureTimelineEntry]) -> Bool {
        if let last = entries.last, last.occurredAt >= entry.occurredAt {
            guard !entries.contains(where: { $0.id == entry.id }) else { return false }
            let index = entries.firstIndex { $0.occurredAt > entry.occurredAt } ?? entries.endIndex
            entries.insert(entry, at: index)
        } else {
            entries.append(entry)
        }
        return true
    }

    mutating func apply(_ page: FramePage, at position: FramePagePosition) {
        let entries = page.frames.map(CaptureTimelineEntry.screenshot)
        func update(_ current: inout [CaptureTimelineEntry]) {
            switch position {
            case .first, .latest: current = entries
            case .after: current.append(contentsOf: entries)
            case .before: current.insert(contentsOf: entries, at: 0)
            }
        }
        if isShowingFlatGallery { update(&flatTimelineEntries) } else { update(&windowTimelineEntries) }
        nextFramePage = page.nextCursor.map { position.backwards ? .before($0) : .after($0) }
        if let total = page.totalCount {
            frameTotalCount = total
            scopeAverageInterval = page.averageInterval
            if selectedScreenshotIDs.count < 2 { averageScreenshotInterval = scopeAverageInterval }
        }
        if position == .latest { jumpToLatestTrigger &+= 1 }
        isLoadingMoreFrames = false
        isLoading = false
    }

    mutating func updateCompactedFrames(_ frames: [ScreenshotRecord]) {
        let replacements = Dictionary(uniqueKeysWithValues: frames.map { ($0.id, $0) })
        func update(_ entries: inout [CaptureTimelineEntry]) {
            for index in entries.indices {
                if let record = replacements[entries[index].id] { entries[index] = .screenshot(record) }
            }
        }
        if isShowingFlatGallery { update(&flatTimelineEntries) } else { update(&windowTimelineEntries) }
    }

    private static func upsert(
        _ entry: CaptureTimelineEntry,
        in entries: inout [CaptureTimelineEntry]
    ) {
        if entries.last?.id == entry.id {
            entries[entries.count - 1] = entry
        } else if let index = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[index] = entry
        } else {
            entries.append(entry)
        }
    }

    mutating func clearScreenshotSelection() {
        selectedScreenshotIDs = []
        quickLookURL = nil
        cadenceSelection = frameQuery.map(FrameSelection.query)
        averageScreenshotInterval = scopeAverageInterval
    }

    func screenshotID(forFileURL url: URL) -> UUID? {
        let entries = isShowingFlatGallery ? flatTimelineEntries : windowTimelineEntries
        for entry in entries {
            if case let .screenshot(record) = entry, record.fileURL == url {
                return record.id
            }
        }
        return nil
    }
}
