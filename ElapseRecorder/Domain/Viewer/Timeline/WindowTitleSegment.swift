import Foundation

/// A continuous run of one document on a window's timeline.
nonisolated struct WindowTitleSegment: Equatable, Identifiable {
    /// The id of the title observation that started this segment.
    var id: UUID
    var title: String?
    var startedAt: Date
    var endedAt: Date
    var screenshotCount: Int
    var includesEnd = true

    var displayTitle: String {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return String(localized: "Untitled")
        }
        return title
    }
}
