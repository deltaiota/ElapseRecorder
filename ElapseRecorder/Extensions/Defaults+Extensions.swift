import Defaults
import Foundation

nonisolated extension CaptureImageFormat: Defaults.Serializable {}
nonisolated extension GridItemSize: Defaults.Serializable {}
nonisolated extension ExportPreset: Defaults.Serializable {}

nonisolated extension Defaults.Keys {
    static let captureImageFormat = Key<CaptureImageFormat>("captureImageFormat", default: .heic)
    static let captureHEICQuality = Key<Double>("captureHEICQuality", default: 0.82)
    static let segmentHEVCQuality = Key<Double>("segmentHEVCQuality", default: 0.65)
    /// Longest-edge pixel cap at capture time (0 = native resolution).
    static let captureMaxDimension = Key<Int>("captureMaxDimension", default: 2560)
    static let thumbnailMaximumPixelSize = Key<Int>("thumbnailMaximumPixelSize", default: 1024)
    static let whitelistedAppConfigsData = Key<Data>("whitelistedAppConfigsData", default: Data())

    static let customCaptureRootPath = Key<String>("customCaptureRootPath", default: "")
    static let retentionMaxAgeEnabled = Key<Bool>("retentionMaxAgeEnabled", default: false)
    static let retentionMaxAgeDays = Key<Int>("retentionMaxAgeDays", default: 30)
    static let retentionMaxSizeEnabled = Key<Bool>("retentionMaxSizeEnabled", default: false)
    static let retentionMaxSizeMegabytes = Key<Int>("retentionMaxSizeMegabytes", default: 2048)
    static let retentionMaxCountEnabled = Key<Bool>("retentionMaxCountEnabled", default: false)
    static let retentionMaxScreenshotCount = Key<Int>("retentionMaxScreenshotCount", default: 10000)

    static let showsLibraryDetails = Key<Bool>("showsLibraryDetails", default: false)
    static let libraryCompactWindowWidth = Key<Double>("libraryCompactWindowWidth", default: 580)
    static let libraryCompactWindowHeight = Key<Double>("libraryCompactWindowHeight", default: 660)
    static let libraryExpandedWindowWidth = Key<Double>("libraryExpandedWindowWidth", default: 1310)
    static let libraryExpandedWindowHeight = Key<Double>("libraryExpandedWindowHeight", default: 660)
    static let libraryDetailWidth = Key<Double>("libraryDetailWidth", default: 729)
    static let libraryTimelineWidth = Key<Double>("libraryTimelineWidth", default: 288)
    static let screenshotGridItemSize = Key<GridItemSize>("screenshotGridItemSize", default: .default)
    static let lastExportPreset = Key<ExportPreset>("lastExportPreset", default: .default)
}
