import Foundation
import SFSafeSymbols
import SwiftUI

/// The user-facing state of one exact live recording session.
///
/// A snapshot is only presented when its bundle, process, and optional persisted session
/// identity match the context that is asking. This prevents a replacement process or a
/// different historical session from inheriting the current session's status.
nonisolated enum CapturePresentationStatus: Equatable {
    case idle
    case capturing
    case windowUnavailable(CaptureUnavailableReason)
    case pausedByUser
    case autoCaptureDisabled
    case pausedForStorage(StorageDegradation)

    init(
        snapshot: RecordingSessionSnapshot?,
        config: WhitelistedAppConfig?,
        bundleIdentifier: String,
        processIdentifier: pid_t? = nil,
        sessionID: UUID? = nil
    ) {
        guard let config, config.bundleIdentifier == bundleIdentifier else {
            self = .idle
            return
        }
        // Pausing automatic capture closes the run. Keep the app paused, not its historical rows.
        if config.captureMode == .auto, !config.isEnabled, sessionID == nil {
            self = .autoCaptureDisabled
            return
        }
        guard let snapshot,
              snapshot.config.bundleIdentifier == bundleIdentifier,
              snapshot.application.bundleIdentifier == bundleIdentifier,
              snapshot.handle.bundleIdentifier == bundleIdentifier,
              processIdentifier.map({
                  snapshot.application.processIdentifier == $0 && snapshot.handle.processIdentifier == $0
              }) ?? true,
              sessionID.map({ snapshot.handle.sessionID == $0 }) ?? true
        else {
            self = .idle
            return
        }

        switch snapshot.pauseReason {
        case .user:
            self = .pausedByUser
        case let .storageUnavailable(reason):
            self = .pausedForStorage(reason)
        case nil:
            if let reason = snapshot.captureUnavailableReason {
                self = .windowUnavailable(reason)
            } else {
                self = .capturing
            }
        }
    }

    var hasLiveSession: Bool {
        self != .idle && self != .autoCaptureDisabled
    }

    var isCapturing: Bool {
        self == .capturing
    }

    var title: String {
        switch self {
        case .idle:
            ""
        case .capturing:
            String(localized: "Capturing")
        case .windowUnavailable:
            String(localized: "Window unavailable")
        case .pausedByUser, .autoCaptureDisabled:
            String(localized: "Paused")
        case let .pausedForStorage(reason):
            if reason == .maintenanceInProgress {
                String(localized: "Storage maintenance")
            } else {
                String(localized: "Storage unavailable")
            }
        }
    }

    var accessibilityTitle: String {
        switch self {
        case let .pausedForStorage(reason):
            if reason == .maintenanceInProgress {
                String(localized: "Capture paused for storage maintenance.")
            } else {
                String(localized: "Capture paused because storage is unavailable.")
            }
        default:
            title
        }
    }

    var systemSymbol: SFSymbol? {
        switch self {
        case .idle:
            nil
        case .capturing:
            .recordCircle
        case .windowUnavailable:
            .exclamationmarkCircle
        case .pausedByUser, .autoCaptureDisabled:
            .pauseCircle
        case .pausedForStorage:
            .exclamationmarkTriangle
        }
    }

    var color: Color {
        switch self {
        case .idle:
            .secondary
        case .capturing:
            .red
        case .windowUnavailable:
            .yellow
        case .pausedByUser, .autoCaptureDisabled, .pausedForStorage:
            .orange
        }
    }
}
