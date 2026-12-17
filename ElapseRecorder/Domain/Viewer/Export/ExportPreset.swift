/// Only expose container/codec pairs the encoder supports.
nonisolated enum ExportFormat: String, CaseIterable, Codable {
    case mp4H264
    case movH264
    case movHEVC

    init(codec: TimelapseVideoCodec, container: TimelapseVideoContainer) {
        switch (codec, container) {
        case (.h264, .mp4): self = .mp4H264
        case (.h264, .mov): self = .movH264
        case (.hevc, _): self = .movHEVC
        }
    }

    var container: TimelapseVideoContainer {
        self == .mp4H264 ? .mp4 : .mov
    }

    var codec: TimelapseVideoCodec {
        self == .movHEVC ? .hevc : .h264
    }

    var title: String {
        "\(container.title) · \(codec.title)"
    }
}

/// The range and image processing choices apply only to the current source.
nonisolated struct ExportPreset: Codable, Equatable {
    var format: ExportFormat
    var framesPerSecond: Int
    var targetDurationSeconds: Double?
    var maxOutputDimension: Int?

    init(options: ExportOptions, targetDurationSeconds: Double? = nil) {
        format = ExportFormat(codec: options.codec, container: options.container)
        framesPerSecond = options.framesPerSecond
        self.targetDurationSeconds = targetDurationSeconds
        maxOutputDimension = options.maxOutputDimension
    }

    static let `default` = ExportPreset(options: .default)
}
