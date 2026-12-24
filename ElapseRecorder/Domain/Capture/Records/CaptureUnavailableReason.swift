import Foundation

nonisolated enum CaptureUnavailableReason: String, Codable, Equatable {
    case windowMinimized

    var title: String {
        switch self {
        case .windowMinimized:
            String(localized: "Window unavailable")
        }
    }
}
