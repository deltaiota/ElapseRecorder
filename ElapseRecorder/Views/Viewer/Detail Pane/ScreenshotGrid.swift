import AppKit
import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

struct ScreenshotGrid: View {
    let entries: [CaptureTimelineEntry]
    @Binding var selectedIDs: Set<UUID>
    let itemSize: Double
    let jumpToLatestTrigger: Int
    let pagingEdge: VerticalEdge?
    let previewID: UUID?
    let averageInterval: TimeInterval?
    let exportNamespace: Namespace.ID
    let isExportDisabled: Bool
    let onExport: () -> Void
    let selectAll: () -> Void
    let openQuickLook: (ScreenshotRecord) -> Void
    let dismissQuickLook: () -> Void
    let revealScreenshot: (ScreenshotRecord) -> Void
    let loadMore: () -> Void

    private enum PageBoundary: Equatable {
        case edge(VerticalEdge)
        case fits(height: CGFloat)
    }

    private struct Viewport: Equatable {
        let height: CGFloat
        let bottomMargin: CGFloat
        let atEnd: Bool

        init(_ geometry: ScrollGeometry) {
            height = geometry.containerSize.height
            bottomMargin = geometry.contentInsets.bottom
            let offset = geometry.contentOffset.y + geometry.contentInsets.top
            atEnd = offset > 0 && offset + height >= geometry.contentSize.height - 0.5
        }
    }

    /// Animate the content margin, not the safe area: the latter briefly resizes the clip view on reversal.
    private struct SelectionClearance: ViewModifier, Animatable {
        var animatableData: CGFloat

        func body(content: Content) -> some View {
            content.contentMargins(.bottom, animatableData, for: .scrollContent)
        }
    }

    private static let barHeight: CGFloat = 48
    private static let barInset: CGFloat = 12

    @State private var anchorID: UUID?
    @State private var cursorID: UUID?
    @State private var pendingMove: (offset: Int, extending: Bool)?
    @State private var scrollerStyle = NSScroller.preferredScrollerStyle
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.luminareAnimation) private var animation

    var body: some View {
        GeometryReader { geometry in
            // A legacy scrollbar can otherwise make the thumbnails just short enough
            // to hide the scrollbar again, repeatedly changing the number or height of rows.
            let viewport = NSScrollView.contentSize(
                forFrameSize: geometry.size, horizontalScrollerClass: nil, verticalScrollerClass: NSScroller.self,
                borderType: .noBorder, controlSize: .regular, scrollerStyle: scrollerStyle
            )
            // Keep the lazy grid's viewport at the divider, including while Export moves back.
            grid(width: max(1, viewport.width - 32))
                .overlay(alignment: .bottom) {
                    if selectedIDs.count > 1 {
                        selectionBar
                            .geometryGroup()
                            .matchedGeometryEffect(id: "export", in: exportNamespace)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(height: Self.barHeight)
                            .padding([.horizontal, .bottom], Self.barInset)
                            .animation(reduceMotion ? nil : animation, value: selectedIDs.count)
                            .animation(reduceMotion ? nil : animation, value: averageInterval)
                            .transition(ScreenshotExportButton.matchedTransition)
                    }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            scrollerStyle = NSScroller.preferredScrollerStyle
        }
    }

    private func grid(width: CGFloat) -> some View {
        let effectiveSize = min(width, itemSize)
        let columnCount = max(1, Int((width + 14) / (effectiveSize + 14)))
        let displayedEntries = displayedEntries
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: effectiveSize), spacing: 14)], spacing: 14) {
                    ForEach(displayedEntries) { entry in
                        cell(for: entry).id(entry.id)
                    }
                }
                .transaction(value: selectedIDs.count > 1) { $0.animation = nil }
                .frame(width: width)
                .padding(16)
                .frame(maxWidth: .infinity)
                .id(VerticalEdge.bottom)
            }
            .modifier(SelectionClearance(animatableData: selectedIDs.count > 1 ? Self.barHeight + Self.barInset : 0))
            // The footer and margin can change on separate frames. Follow either, never a page append.
            .onScrollGeometryChange(for: Viewport.self) { Viewport($0) } action: { previous, current in
                if previous.atEnd, !current.atEnd,
                   previous.height != current.height || previous.bottomMargin != current.bottomMargin
                {
                    proxy.scrollTo(VerticalEdge.bottom, anchor: .bottom)
                }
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
                if offset + viewport >= height - effectiveSize { return .edge(.bottom) }
                return nil
            } action: { _, boundary in
                guard let pagingEdge, let boundary else { return }
                if case let .edge(edge) = boundary, edge != pagingEdge { return }
                loadMore()
            }
            .focusable(interactions: .edit)
            .focusEffectDisabled()
            .focused($isFocused)
            .libraryFocus(.screenshots, focused: isFocused) { isFocused = true }
            .onAppear { isFocused = true }
            .onKeyPress { handleKey($0, columnCount: columnCount, proxy: proxy) }
            .onChange(of: jumpToLatestTrigger) {
                proxy.scrollTo(VerticalEdge.bottom, anchor: .bottom)
            }
            .onChange(of: displayedEntries.first?.id) { oldID, _ in
                // When paging back from the newest frame, anchor the row the user was reading.
                if let oldID, displayedEntries.contains(where: { $0.id == oldID }) {
                    proxy.scrollTo(oldID, anchor: .top)
                }
            }
            .onChange(of: entries.count) {
                guard let move = pendingMove else { return }
                pendingMove = nil
                moveCursor(by: move.offset, extending: move.extending, proxy: proxy)
            }
            .onChange(of: previewID) { _, id in
                if let id {
                    cursorID = id
                    proxy.scrollTo(id)
                } else if isEnabled {
                    isFocused = true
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

    private var selectionBar: some View {
        let title = String(localized: "Export \(selectedIDs.count) Selected…")
        return HStack(spacing: 0) {
            ScreenshotExportButton(title: title, averageInterval: averageInterval, isFloating: true, action: onExport)
                .foregroundStyle(Color.primary)
                .disabled(isExportDisabled)

            Button {
                clearSelection()
                isFocused = true
            } label: {
                Image(systemSymbol: .xmark)
                    .foregroundStyle(.secondary)
            }
            .accessibilityLabel("Clear Selection")
            .help("Clear Selection")
            .frame(width: Self.barHeight)
            .overlay(alignment: .leading) {
                Divider()
                    .frame(height: 24)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(SelectionActionStyle())
        .accessibilityElement(children: .contain)
        // Fit the complete layout into the moving capsule without reflowing either line.
        .fixedSize(horizontal: true, vertical: false)
        .visualEffect { [exportNamespace] content, geometry in
            let width = geometry.bounds(of: .named(exportNamespace))?.width ?? geometry.size.width
            return content.scaleEffect(min(1, width / geometry.size.width))
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .coordinateSpace(.named(exportNamespace))
        .background {
            // Let the two buttons own the entire capsule, including the bar's usual padding.
            LuminareFloatingBar { Color.clear }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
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
                showsCursor: cursorID == record.id && (previewID != nil || (isFocused && selectedIDs.count > 1)),
                onClick: { handleClick(record) },
                onQuickLook: { openQuickLook(record) },
                onReveal: { revealScreenshot(record) }
            )
        case let .unavailable(record):
            UnavailableCell(record: record)
        }
    }

    private var cursorIndex: Int? {
        if let cursorID, let index = entries.firstIndex(where: { $0.id == cursorID }) { return index }
        if !selectedIDs.isEmpty, let selected = entries.firstIndex(where: { selectedIDs.contains($0.id) }) { return selected }
        return nil
    }

    private func handleKey(_ key: KeyPress, columnCount: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        guard isEnabled else { return .ignored }
        let modifiers = key.modifiers.intersection([.command, .control, .option, .shift])
        let extending = modifiers.contains(.shift)
        if modifiers == .command || modifiers == [.command, .shift], key.characters.lowercased() == "a" {
            guard key.phase == .down else { return .handled }
            if extending { clearSelection() } else { selectAll() }
            return .handled
        }
        guard modifiers.isEmpty || modifiers == .shift else { return .ignored }
        let offset: Int
        switch key.key {
        case .escape:
            guard previewID != nil || !selectedIDs.isEmpty else { return .ignored }
            if previewID != nil { dismissQuickLook() } else { clearSelection() }
            return .handled
        case .space:
            guard key.phase == .down else { return .handled }
            if previewID != nil {
                dismissQuickLook()
            } else if let frame = entries.screenshot(from: cursorIndex ?? 0, offset: 0) {
                openQuickLook(frame)
            }
            return .handled
        case .leftArrow: offset = -1
        case .rightArrow: offset = 1
        case .upArrow: offset = -columnCount
        case .downArrow: offset = columnCount
        default: return .ignored
        }
        moveCursor(by: offset, extending: extending, proxy: proxy)
        return .handled
    }

    private func clearSelection() {
        pendingMove = nil
        anchorID = nil
        cursorID = nil
        selectedIDs = []
    }

    private func moveCursor(by offset: Int, extending: Bool, proxy: ScrollViewProxy) {
        let current = cursorIndex
        let target = current.flatMap { entries.screenshot(from: $0, offset: offset) }
        let edge: VerticalEdge = offset > 0 ? .bottom : .top
        if current != nil, target == nil, pagingEdge == edge {
            pendingMove = (offset, extending)
            loadMore()
            return
        }
        let fallback = current == nil || offset < 0 ? displayedEntries.first : displayedEntries.last
        guard let frame = target ?? fallback?.screenshot else { return }
        pendingMove = nil
        if previewID != nil {
            openQuickLook(frame)
        } else if extending {
            extendSelection(to: frame.id)
        } else if selectedIDs.count < 2 {
            selectedIDs = [frame.id]
            anchorID = frame.id
        }
        cursorID = frame.id
        proxy.scrollTo(frame.id)
    }

    private func extendSelection(to id: UUID) {
        let anchor = anchorID ?? cursorID ?? id
        if let range = entries.selection(from: anchor, through: id) {
            selectedIDs = range
            anchorID = anchor
        } else {
            selectedIDs = [id]
            anchorID = id
        }
    }

    private func handleClick(_ record: ScreenshotRecord) {
        guard isEnabled else { return }
        isFocused = true
        pendingMove = nil
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift) {
            extendSelection(to: record.id)
        } else if flags.contains(.command) {
            if selectedIDs.contains(record.id) {
                selectedIDs.remove(record.id)
            } else {
                selectedIDs.insert(record.id)
            }
            anchorID = record.id
        } else if previewID != nil {
            openQuickLook(record)
        } else {
            selectedIDs = [record.id]
            anchorID = record.id
        }
        cursorID = record.id
    }
}

private struct SelectionActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .background {
                if isEnabled, isHovering || configuration.isPressed {
                    Capsule().inset(by: 4)
                        .fill(.primary.opacity(configuration.isPressed ? 0.14 : 0.08))
                }
            }
            .onHover { isHovering = $0 }
            .opacity(isEnabled ? 1 : 0.5)
    }
}

private struct ScreenshotCell: View {
    let record: ScreenshotRecord
    let isSelected: Bool
    let showsCursor: Bool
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
            .overlay {
                if showsCursor {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.accentColor, lineWidth: 1.5)
                        .padding(-3)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .onTapGesture(perform: onClick)
            .accessibilityElement(children: .combine)
            .accessibilityAction(.default, onClick)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: Text("Quick Look"), onQuickLook)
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
