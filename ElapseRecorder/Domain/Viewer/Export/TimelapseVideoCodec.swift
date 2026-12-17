import Foundation

/// The compression algorithm for an exported timelapse. AVFoundation mappings live in the
/// export dependency layer to keep the domain free of AVFoundation.
nonisolated enum TimelapseVideoCodec: String, Codable {
    case h264
    case hevc

    var title: String {
        switch self {
        case .h264:
            "H.264"
        case .hevc:
            "HEVC"
        }
    }

    static let `default` = TimelapseVideoCodec.h264
}
