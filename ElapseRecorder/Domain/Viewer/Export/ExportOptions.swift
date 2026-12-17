import Foundation

/// User-chosen settings for a timelapse export.
nonisolated struct ExportOptions: Equatable {
    var codec: TimelapseVideoCodec
    var container: TimelapseVideoContainer
    var framesPerSecond: Int
    /// Number of crossfade frames inserted between each pair of screenshots (0 = none).
    var interpolationFrames: Int
    /// Longest-side pixel cap for the output video; `nil` keeps the source resolution.
    var maxOutputDimension: Int?
    /// Burn each frame's capture time into the video.
    var timestampOverlay: Bool
    /// Restrict the export to this inclusive range of source-frame indices; `nil` uses all.
    var trimRange: ClosedRange<Int>?
    /// Drop frames that are near-identical to the previous kept frame (non-destructive).
    var skipSimilarFrames: Bool

    init(
        codec: TimelapseVideoCodec,
        container: TimelapseVideoContainer,
        framesPerSecond: Int,
        interpolationFrames: Int,
        maxOutputDimension: Int? = nil,
        timestampOverlay: Bool = false,
        trimRange: ClosedRange<Int>? = nil,
        skipSimilarFrames: Bool = false
    ) {
        self.codec = codec
        self.container = container
        self.framesPerSecond = framesPerSecond
        self.interpolationFrames = interpolationFrames
        self.maxOutputDimension = maxOutputDimension
        self.timestampOverlay = timestampOverlay
        self.trimRange = trimRange
        self.skipSimilarFrames = skipSimilarFrames
    }

    static let `default` = ExportOptions(
        codec: .default,
        container: .default,
        framesPerSecond: 12,
        interpolationFrames: 0
    )
}

/// The result of the export save panel: where to write and with what settings.
nonisolated struct ExportSelection: Equatable {
    var destinationURL: URL
    var options: ExportOptions
    /// Missing hashes can reduce the final frame count after the save panel closes.
    var targetDurationSeconds: Double?

    static func frameRate(outputFrames: Int, targetSeconds: Double) -> Int {
        let rate = Double(outputFrames) / max(0.1, targetSeconds)
        return Int(min(240, max(1, rate.rounded())))
    }
}
