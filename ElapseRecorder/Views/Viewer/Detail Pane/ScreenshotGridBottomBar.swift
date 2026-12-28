import Luminare
import SFSafeSymbols
import SwiftUI

struct ScreenshotGridBottomBar: View {
    @Binding var gridItemSize: GridItemSize
    let onJumpToLatest: () -> Void
    let averageInterval: TimeInterval?
    let totalCount: Int
    let exportNamespace: Namespace.ID
    let isExportDisabled: Bool
    let onExportAll: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.luminareMinHeight) private var controlHeight
    @State private var shrinkAnimationTrigger = 0
    @State private var growAnimationTrigger = 0

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            FooterLayout {
                thumbnailTools
                // The matched export surface grows to 48pt. It must not resize the footer row.
                scopeActions.frame(height: controlHeight)
            }
            .padding(12)
        }
    }

    private var thumbnailTools: some View {
        HStack(spacing: 12) {
            zoomControls
            if onExportAll != nil, let averageInterval {
                ScreenshotIntervalLabel(averageInterval: averageInterval)
            }
        }
    }

    private var scopeActions: some View {
        LuminareControlGroup(spacing: 8) {
            JumpToLatestButton(action: onJumpToLatest)
                .luminareContentSize(contentMode: .fit, hasFixedHeight: true, isCompressible: true)
            if let onExportAll {
                let title = totalCount > 0 ? String(localized: "Export All \(totalCount)…") : String(localized: "Export…")
                ScreenshotExportButton(title: title, action: onExportAll)
                    .buttonStyle(.luminare(tinted: true))
                    .matchedGeometryEffect(id: "export", in: exportNamespace)
                    .luminareContentSize(contentMode: .fit, hasFixedHeight: true, isCompressible: true)
                    .disabled(isExportDisabled)
                    .transition(ScreenshotExportButton.matchedTransition)
            }
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 6) {
            Button {
                gridItemSize = gridItemSize.steppedDown()
                if !reduceMotion { shrinkAnimationTrigger += 1 }
            } label: {
                Image(systemSymbol: .photo)
                    .imageScale(.small)
                    .symbolEffect(.bounce, value: shrinkAnimationTrigger)
            }
            .buttonStyle(.luminareIcon)
            .keyboardShortcut("-", modifiers: .command)
            .disabled(gridItemSize.isAtMinimum)
            .accessibilityLabel("Smaller thumbnails")
            .help("Smaller thumbnails")

            LuminareCompactSlider(
                "Thumbnail size",
                value: Binding(
                    get: { gridItemSize.value },
                    set: { gridItemSize = GridItemSize($0) }
                ),
                in: GridItemSize.minimum ... GridItemSize.maximum
            )
            .frame(width: 96)

            Button {
                gridItemSize = gridItemSize.steppedUp()
                if !reduceMotion { growAnimationTrigger += 1 }
            } label: {
                Image(systemSymbol: .photo)
                    .imageScale(.large)
                    .symbolEffect(.bounce, value: growAnimationTrigger)
            }
            .buttonStyle(.luminareIcon)
            .keyboardShortcut("=", modifiers: .command)
            .disabled(gridItemSize.isAtMaximum)
            .accessibilityLabel("Larger thumbnails")
            .help("Larger thumbnails")
        }
        .background {
            // The visible buttons carry Cmd+= (larger) and Cmd+- (smaller).
            // This hidden alias adds Cmd+Shift+= / numpad "+" as a second zoom-in binding.
            Button("Zoom In") { gridItemSize = gridItemSize.steppedUp() }
                .keyboardShortcut("+", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

/// Keeps the same controls when wrapping so Jump can slide and Export has a single geometry source.
private struct FooterLayout: Layout {
    struct Row {
        let tools: CGSize
        let actions: CGSize
        var width: CGFloat { tools.width + 12 + actions.width }
    }

    func makeCache(subviews: Subviews) -> Row {
        Row(tools: subviews[0].sizeThatFits(.unspecified), actions: subviews[1].sizeThatFits(.unspecified))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache: inout Row) -> CGSize {
        let width = proposal.width ?? cache.width
        let height = width < cache.width ? cache.tools.height + 8 + cache.actions.height : max(cache.tools.height, cache.actions.height)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache: inout Row) {
        let stacked = bounds.width < cache.width
        let proposal = ProposedViewSize(width: bounds.width, height: nil)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: stacked ? bounds.minY : bounds.midY),
            anchor: stacked ? .topLeading : .leading, proposal: proposal
        )
        subviews[1].place(
            at: CGPoint(x: bounds.maxX, y: stacked ? bounds.maxY : bounds.midY),
            anchor: stacked ? .bottomTrailing : .trailing, proposal: proposal
        )
    }
}

private struct JumpToLatestButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                Label("Jump to Latest", systemSymbol: .arrowDownToLine)
                    .padding(.horizontal, 10)
                Image(systemSymbol: .arrowDownToLine)
                    .frame(width: 32, height: 32)
                    .contentShape(.rect)
            }
        }
        .accessibilityLabel("Jump to Latest")
        .help("Jump to Latest")
    }
}

private struct ScreenshotIntervalLabel: View {
    let averageInterval: TimeInterval

    var duration: Text {
        Text(Duration.seconds(averageInterval).formatted(.units(allowed: [.milliseconds, .seconds])))
    }

    var body: some View {
        let value = HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(averageInterval, format: .number.precision(.fractionLength(2)))
                .monospacedDigit()
            Text("s", comment: "Time unit suffix for seconds")
        }
        Label {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    Text("Average interval")
                    value
                }
                value.fixedSize()
            }
        } icon: {
            Image(systemSymbol: .timer)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityLabel("Average interval")
        .accessibilityValue(duration)
        .help("Calculated from original capture timestamps and preserved after compaction.")
    }
}

struct ScreenshotExportButton: View {
    /// Keeps the outgoing geometry for the match without crossfading two different export titles.
    static let matchedTransition = AnyTransition.asymmetric(insertion: .identity, removal: .opacity.animation(nil))

    let title: String
    var averageInterval: TimeInterval?
    var floatingSpace: Namespace.ID?
    let action: () -> Void

    var body: some View {
        let interval = averageInterval.map(ScreenshotIntervalLabel.init)
        let text = VStack(alignment: .leading, spacing: 1) {
            Text(title).lineLimit(1).minimumScaleFactor(0.8)
            if let interval {
                interval.labelStyle(.titleOnly).accessibilityHidden(true)
            }
        }
        let label = HStack(spacing: 8) {
            Image(systemSymbol: .squareAndArrowUp)
            text
        }
        Button(action: action) {
            if let floatingSpace {
                label
                    .monospacedDigit()
                    .contentTransition(.identity)
                    .padding(.horizontal, 16)
                    // Scale just the two-line label during the match, never the button's hit area.
                    .fixedSize(horizontal: true, vertical: false)
                    .visualEffect { content, geometry in
                        let width = geometry.bounds(of: .named(floatingSpace))?.width ?? geometry.size.width
                        return content.scaleEffect(min(1, width / geometry.size.width))
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .coordinateSpace(.named(floatingSpace))
            } else {
                ViewThatFits(in: .horizontal) {
                    label
                    text
                }
                .padding(.horizontal, 10)
            }
        }
        .keyboardShortcut("e", modifiers: [.command, .shift])
        .accessibilityLabel(title)
        .accessibilityCustomContent(AccessibilityCustomContentKey("Average interval"), interval?.duration, importance: .high)
        .help(title)
    }
}

#Preview {
    @Previewable @Namespace var exportNamespace
    ScreenshotGridBottomBar(
        gridItemSize: .constant(.default),
        onJumpToLatest: {},
        averageInterval: 1.48,
        totalCount: 501,
        exportNamespace: exportNamespace,
        isExportDisabled: false,
        onExportAll: {}
    )
    .frame(width: 520)
}
