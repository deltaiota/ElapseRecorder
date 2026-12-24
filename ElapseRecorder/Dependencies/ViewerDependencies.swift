@preconcurrency import AppKit
import ComposableArchitecture
import Foundation

extension PersistenceClient: DependencyKey {
    static let liveValue = Self.live()
}

extension ThumbnailClient: DependencyKey {
    static let liveValue = Self { source, maximumPixelSize in
        try await FrameReader.shared.image(
            for: source,
            maximumPixelSize: max(1, maximumPixelSize)
        )
    }

    static let testValue = Self { _, _ in
        reportIssue("ThumbnailClient.thumbnail is unimplemented")
        throw CancellationError()
    }
}

extension FileRevealClient: DependencyKey {
    static let liveValue = Self { url in
        await MainActor.run {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
