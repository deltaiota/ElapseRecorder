import AppKit
@preconcurrency import AVFoundation
import ComposableArchitecture
import CoreVideo
import Defaults
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Codec / container → AVFoundation mapping

extension TimelapseVideoCodec {
    nonisolated var avCodec: AVVideoCodecType {
        switch self {
        case .h264:
            .h264
        case .hevc:
            .hevc
        }
    }
}

extension TimelapseVideoContainer {
    var contentType: UTType {
        switch self {
        case .mp4:
            .mpeg4Movie
        case .mov:
            .quickTimeMovie
        }
    }

    nonisolated var avFileType: AVFileType {
        switch self {
        case .mp4:
            .mp4
        case .mov:
            .mov
        }
    }
}

// MARK: - Clients

/// Encodes screenshots into a timelapse video, reporting frame progress as it goes.
nonisolated struct TimelapseExportClient {
    var export: @Sendable (_ request: TimelapseExportRequest) -> AsyncThrowingStream<TimelapseExportProgress, Error>
}

nonisolated struct ExportPanelClient {
    var present: @Sendable (_ suggestedName: String, _ frameHashes: [UInt64], _ isSelection: Bool) async -> ExportSelection?
    var remember: @Sendable (ExportPreset) -> Void
}

// MARK: - Live values

extension TimelapseExportClient: DependencyKey {
    static let liveValue = Self { request in
        AsyncThrowingStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                do {
                    try await TimelapseEncoder.encode(request) { progress in
                        continuation.yield(progress)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static let testValue = Self { _ in
        AsyncThrowingStream {
            reportIssue("TimelapseExportClient.export is unimplemented")
            $0.finish()
        }
    }
}

extension ExportPanelClient: DependencyKey {
    static let liveValue = Self(
        present: { await present(suggestedName: $0, frameHashes: $1, isSelection: $2) },
        remember: { Defaults[.lastExportPreset] = $0 }
    )

    @MainActor
    private static func present(suggestedName: String, frameHashes: [UInt64], isSelection: Bool) async -> ExportSelection? {
        guard !Task.isCancelled else { return nil }
        let panel = NSSavePanel()
        let model = ExportAccessoryModel(frameHashes: frameHashes, isSelection: isSelection, preset: Defaults[.lastExportPreset])

        panel.allowedContentTypes = [model.container.contentType]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false

        // NSSavePanel observes the accessory frame. Size it once; resizing from a SwiftUI
        // layout callback can leave the panel clipping the top row after a disclosure changes.
        let accessory = NSHostingView(rootView: ExportOptionsAccessory(model: model) { [weak panel] container in
            panel?.allowedContentTypes = [container.contentType]
        })
        accessory.setFrameSize(accessory.fittingSize)
        panel.accessoryView = accessory

        // Present as a window-attached sheet (slides from the title bar, dims the window),
        // matching SwiftUI's file exporter. Fall back to a modal panel only if there's no
        // window to host the sheet.
        let response: NSApplication.ModalResponse
        if let window = hostWindow() {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }

        guard response == .OK, let url = panel.url else { return nil }
        return model.selection(destinationURL: url)
    }

    @MainActor
    private static func hostWindow() -> NSWindow? {
        NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible }
    }

    static let testValue = Self(
        present: { _, _, _ in
            reportIssue("ExportPanelClient.present is unimplemented")
            return nil
        },
        remember: { _ in reportIssue("ExportPanelClient.remember is unimplemented") }
    )
}

extension DependencyValues {
    var timelapseExportClient: TimelapseExportClient {
        get { self[TimelapseExportClient.self] }
        set { self[TimelapseExportClient.self] = newValue }
    }

    var exportPanelClient: ExportPanelClient {
        get { self[ExportPanelClient.self] }
        set { self[ExportPanelClient.self] = newValue }
    }
}
