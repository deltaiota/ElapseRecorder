import AppKit
import SFSafeSymbols
import SwiftUI
import TranslateKit

struct ScreenshotGrid: View {
    let entries: [CaptureTimelineEntry]
    @Binding var selectedIDs: Set<UUID>
    var itemSize: Double = 180
    var jumpToLatestTrigger: Int = 0
    var pagingEdge: VerticalEdge?
    var isQuickLookOpen: Bool = false
    var openQuickLook: (ScreenshotRecord) -> Void = { _ in }
    var revealScreenshot: (ScreenshotRecord) -> Void = { _ in }
    var loadMore: () -> Void = {}

    private enum PageBoundary: Equatable {
        case edge(VerticalEdge)
        case fits(height: CGFloat)
    }

    @State private var anchorID: UUID?
    @State private var columnCount = 1
    @FocusState private var isFocused: Bool

    var body: some View {
        let displayedEntries = displayedEntries
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: itemSize), spacing: 14)], spacing: 14) {
                    ForEach(displayedEntries) { entry in
                        cell(for: entry).id(entry.id)
                    }
                }
                .padding()
                .id(VerticalEdge.bottom)
                .onGeometryChange(for: Int.self) { geometry in
                    // Mirror the adaptive grid's column math so arrow keys can move a full
                    // row at a time.
                    let spacing = 14.0
                    return max(1, Int((geometry.size.width + spacing) / (itemSize + spacing)))
                } action: { columnCount = $0 }
            }
            // Lazy cells appear before a jump has positioned the new page. Only the
            // viewport reaching the opposite edge should request another page.
            .onScrollGeometryChange(for: PageBoundary?.self) { geometry in
                let viewport = geometry.containerSize.height
                let height = geometry.contentSize.height
                guard viewport > 0, height > 0 else { return nil }
                if height <= viewport { return .fits(height: height) }
                let offset = geometry.contentOffset.y + geometry.contentInsets.top
                if offset <= 0 { return .edge(.top) }
                if offset + viewport >= height - itemSize { return .edge(.bottom) }
                return nil
            } action: { _, boundary in
                guard let pagingEdge, let boundary else { return }
                if case let .edge(edge) = boundary, edge != pagingEdge { return }
                loadMore()
            }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            // A session can open straight into a grid while the user is arrowing through the list.
            .defaultFocus($isFocused, true)
            .onKeyPress(.space) {
                openQuickLookForSelection()
                return .handled
            }
            .onKeyPress(.leftArrow) { moveSelection(by: -1, proxy: proxy) }
            .onKeyPress(.rightArrow) { moveSelection(by: 1, proxy: proxy) }
            .onKeyPress(.upArrow) { moveSelection(by: -columnCount, proxy: proxy) }
            .onKeyPress(.downArrow) { moveSelection(by: columnCount, proxy: proxy) }
            .onChange(of: jumpToLatestTrigger) {
                proxy.scrollTo(VerticalEdge.bottom, anchor: .bottom)
            }
            .onChange(of: displayedEntries.first?.id) { oldID, _ in
                // When paging back from the newest frame, anchor the row the user was reading.
                if let oldID, displayedEntries.contains(where: { $0.id == oldID }) {
                    proxy.scrollTo(oldID, anchor: .top)
                }
            }
            .onChange(of: isQuickLookOpen) { _, isOpen in
                // When the Quick Look panel closes it takes key focus with it, so the grid
                // would need a click before Space worked again. Re-grab focus so Space
                // reopens the preview immediately.
                if !isOpen {
                    DispatchQueue.main.async { isFocused = true }
                }
            }
            .overlay {
                if displayedEntries.isEmpty {
                    ContentUnavailableView(
                        "No screenshots",
                        systemSymbol: .photo,
                        description: Text("Captured frames will appear here.")
                    )
                }
            }
        }
    }

    /// A placeholder only conveys a *gap between* captures, so drop any unavailable
    /// entries at the very start or end of the timeline where there's nothing to gap.
    private var displayedEntries: ArraySlice<CaptureTimelineEntry> {
        var result = entries[...]
        while let first = result.first, case .unavailable = first {
            result = result.dropFirst()
        }
        while let last = result.last, case .unavailable = last {
            result = result.dropLast()
        }
        return result
    }

    @ViewBuilder
    private func cell(for entry: CaptureTimelineEntry) -> some View {
        switch entry {
        case let .screenshot(record):
            ScreenshotCell(
                record: record,
                isSelected: selectedIDs.contains(record.id),
                onClick: { handleClick(record) },
                onQuickLook: { openQuickLook(record) },
                onReveal: { revealScreenshot(record) }
            )
        case let .unavailable(record):
            UnavailableCell(record: record)
        }
    }

    private func openQuickLookForSelection() {
        guard let id = selectedIDs.first ?? orderedScreenshots.first?.id,
              let record = orderedScreenshots.first(where: { $0.id == id })
        else { return }
        openQuickLook(record)
    }

    /// Move the single selection by `offset` in the flat screenshot order, keeping the new
    /// cell visible. Returns `.handled` so the arrow key doesn't also scroll the list.
    private func moveSelection(by offset: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        let ordered = orderedScreenshots
        guard !ordered.isEmpty else { return .ignored }

        let target: Int
        if let current = ordered.firstIndex(where: { selectedIDs.contains($0.id) }) {
            target = min(max(current + offset, 0), ordered.count - 1)
        } else {
            target = 0
        }

        let record = ordered[target]
        selectedIDs = [record.id]
        anchorID = record.id
        proxy.scrollTo(record.id)
        return .handled
    }

    private func handleClick(_ record: ScreenshotRecord) {
        isFocused = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selectedIDs.contains(record.id) {
                selectedIDs.remove(record.id)
            } else {
                selectedIDs.insert(record.id)
                anchorID = record.id
            }
        } else if flags.contains(.shift), let anchor = anchorID,
                  let start = entries.firstIndex(where: { $0.id == anchor }),
                  let end = entries.firstIndex(where: { $0.id == record.id })
        {
            let bounds = min(start, end) ... max(start, end)
            selectedIDs = Set(entries[bounds].compactMap { entry in
                if case let .screenshot(frame) = entry { return frame.id }
                return nil
            })
        } else {
            selectedIDs = [record.id]
            anchorID = record.id
            // While Quick Look is open, clicking another cell moves the preview to it,
            // matching Finder.
            if isQuickLookOpen {
                openQuickLook(record)
            }
        }
    }

    private var orderedScreenshots: [ScreenshotRecord] {
        entries.compactMap { entry in
            if case let .screenshot(record) = entry { return record }
            return nil
        }
    }
}

private struct ScreenshotCell: View {
    let record: ScreenshotRecord
    let isSelected: Bool
    let onClick: () -> Void
    let onQuickLook: () -> Void
    let onReveal: () -> Void

    var body: some View {
        ScreenshotThumbnailView(record: record)
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                timestamp()
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.separator),
                                  lineWidth: isSelected ? 3 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture(perform: onClick)
            .contextMenu {
                Button {
                    onQuickLook()
                } label: {
                    Label("Quick Look", systemSymbol: .eye)
                }
                Button {
                    onReveal()
                } label: {
                    Label("Reveal in Finder", systemSymbol: .folder)
                }
            }
            .help(Text(record.capturedAt, format: .dateTime.hour().minute().second()))
    }

    private func timestamp() -> some View {
        Text(record.capturedAt, format: .dateTime.hour().minute().second())
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.45), in: .rect(cornerRadius: 4))
            .padding(6)
    }
}

private struct UnavailableCell: View {
    let record: CaptureUnavailableRecord

    var body: some View {
        VStack(spacing: 6) {
            Image(systemSymbol: .rectangleDashed)
                .font(.title)
                .foregroundStyle(.secondary)

            Text(record.reason.title)
                .font(.caption)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.secondary)

            Text(durationText)
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .aspectRatio(16 / 10, contentMode: .fit)
    }

    private var durationText: String {
        let seconds = max(0, record.endedAt.timeIntervalSince(record.startedAt))
        let formatted = Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
        return #tk("Unavailable for \(formatted)")
    }
}
