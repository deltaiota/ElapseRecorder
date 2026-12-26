import Luminare
import SFSafeSymbols
import SwiftUI

struct ScreenshotGridBottomBar: View {
    @Binding var gridItemSize: GridItemSize
    let onJumpToLatest: () -> Void
    let averageInterval: TimeInterval?
    let totalCount: Int
    let isExportDisabled: Bool
    let onExportAll: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shrinkAnimationTrigger = 0
    @State private var growAnimationTrigger = 0

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    thumbnailTools
                    scopeActions
                }
                VStack(alignment: .trailing, spacing: 8) {
                    thumbnailTools
                    scopeActions
                }
            }
            .padding(12)
        }
    }

    private var thumbnailTools: some View {
        HStack(spacing: 12) {
            zoomControls
            if onExportAll != nil {
                ScreenshotIntervalLabel(averageInterval: averageInterval)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var scopeActions: some View {
        if let onExportAll {
            HStack(spacing: 8) {
                JumpToLatestButton(action: onJumpToLatest)
                    .luminareContentSize(contentMode: .fit, hasFixedHeight: true, isCompressible: true)
                let title = totalCount > 0 ? String(localized: "Export All \(totalCount)…") : String(localized: "Export…")
                ScreenshotExportButton(title: title, horizontalPadding: 10, action: onExportAll)
                    .buttonStyle(.luminare(tinted: true))
                    .luminareContentSize(contentMode: .fit, hasFixedHeight: true, isCompressible: true)
                    .disabled(isExportDisabled)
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

            Slider(
                value: Binding(
                    get: { gridItemSize.value },
                    set: { gridItemSize = GridItemSize($0) }
                ),
                in: GridItemSize.minimum ... GridItemSize.maximum
            )
            .frame(width: 96)
            .accessibilityLabel("Thumbnail size")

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

struct JumpToLatestButton: View {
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

struct ScreenshotIntervalLabel: View {
    let averageInterval: TimeInterval?

    var body: some View {
        if let averageInterval {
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
            .accessibilityValue(Text(Duration.seconds(averageInterval).formatted(.units(allowed: [.milliseconds, .seconds]))))
            .help("Calculated from original capture timestamps and preserved after compaction.")
        }
    }
}

struct ScreenshotExportButton: View {
    let title: String
    var horizontalPadding: CGFloat = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ViewThatFits(in: .horizontal) {
                Label(title, systemSymbol: .squareAndArrowUp)
                Text(title).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, horizontalPadding)
        }
        .keyboardShortcut("e", modifiers: [.command, .shift])
        .accessibilityLabel(title)
        .help(title)
    }
}

#Preview {
    ScreenshotGridBottomBar(
        gridItemSize: .constant(.default),
        onJumpToLatest: {},
        averageInterval: 1.48,
        totalCount: 501,
        isExportDisabled: false,
        onExportAll: {}
    )
    .frame(width: 520)
}
