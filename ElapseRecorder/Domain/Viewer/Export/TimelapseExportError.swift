import Foundation

nonisolated enum TimelapseExportError: Error, Equatable, LocalizedError {
    case noFrames
    case unreadableImage(URL)
    case encodingFailed(String)
    case sourceChanged(expectedFrameCount: Int, actualFrameCount: Int)
    case destinationIsSource
    case publishingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noFrames:
            String(localized: "There are no screenshots to export.")
        case let .unreadableImage(url):
            String(localized: "A screenshot could not be read: \(url.lastPathComponent).")
        case let .encodingFailed(message):
            String(localized: "The timelapse could not be encoded: \(message).")
        case let .sourceChanged(expectedFrameCount, actualFrameCount):
            String(localized: "The screenshot source changed during export (expected \(expectedFrameCount) frames, found \(actualFrameCount)).")
        case .destinationIsSource:
            String(localized: "The export destination is one of the source media files.")
        case let .publishingFailed(message):
            String(localized: "The completed timelapse could not be saved: \(message).")
        }
    }
}
