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

    /// Canvas apps append a zoom percentage and sometimes a temporary loading indicator.
    /// Match only that suffix: a percentage or an @ in the document name is significant.
    static func documentTitle(_ title: String?) -> String? {
        guard let title, let marker = title.range(of: " @", options: .backwards), marker.lowerBound > title.startIndex,
              title[marker.upperBound...].wholeMatch(of: #/\h*\d+(?:[.,]\d+)?\h*[%％](?:\h*\[[^\]]*\d[%％]\]|（[^）]*\h\d+\h[^）]*）)?/#) != nil
        else { return title }
        return String(title[..<marker.lowerBound])
    }

    var displayTitle: String {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return String(localized: "Untitled")
        }
        return title
    }
}
