import AppKit
import ComposableArchitecture
import CoreGraphics
import SFSafeSymbols
import SwiftUI

struct ScreenshotThumbnailView: View {
    let record: ScreenshotRecord

    @Dependency(\.capturePreferencesClient) private var preferences
    @Dependency(\.thumbnailClient) private var thumbnails
    private enum LoadState {
        case loading
        case loaded(CGImage)
        case failed
    }

    @State private var state = LoadState.loading

    var body: some View {
        ZStack {
            switch state {
            case .loading:
                Rectangle().fill(.quaternary)
            case let .loaded(image):
                Image(nsImage: NSImage(cgImage: image, size: image.displaySize))
                    .resizable()
                    .scaledToFit()
            case .failed:
                Rectangle().fill(.quaternary)
                Image(systemSymbol: .exclamationmarkTriangle)
                    .font(.title)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Screenshot unavailable")
                    .help("Screenshot unavailable")
            }
        }
        .task(id: record.frameSource) {
            await loadThumbnail()
        }
    }

    private func loadThumbnail() async {
        // A cache hit shows the thumbnail immediately, so scrolling back to already-seen
        // cells doesn't reload from disk or flash the placeholder.
        if let cached = ThumbnailCache.shared.image(forID: record.id) {
            state = .loaded(cached)
            return
        }

        state = .loading

        // Debounce: a cell that only flashes past during a fast scroll has its `.task`
        // cancelled before this delay elapses, so its thumbnail is never fetched. Only
        // cells that linger long enough actually load.
        do {
            try await Task.sleep(for: .milliseconds(90))
            let loaded = try await thumbnails.thumbnail(record.frameSource, preferences.thumbnailMaximumPixelSize())
            try Task.checkCancellation()
            ThumbnailCache.shared.insert(loaded, forID: record.id)
            state = .loaded(loaded)
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }
}
