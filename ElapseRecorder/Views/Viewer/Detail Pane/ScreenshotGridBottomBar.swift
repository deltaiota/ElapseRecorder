import SFSafeSymbols
import SwiftUI

/// The detail-pane bottom bar: thumbnail-size controls, jump-to-latest, and export.
struct ScreenshotGridBottomBar: View {
    @Binding var gridItemSize: GridItemSize
    var onJumpToLatest: () -> Void
    var isExportDisabled: Bool = false
    var averageInterval: TimeInterval?
    var onExport: () -> Void

    @State private var shrinkAnimationTrigger = 0
    @State private var growAnimationTrigger = 0
    @State private var latestAnimationTrigger = 0

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        navigation
                        interval
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        navigation
                        interval
                    }
                }

                Spacer(minLength: 0)

                Button("Export…", action: onExport)
                    .fixedSize()
                    .disabled(isExportDisabled)
                    .help("Export the shown screenshots as a timelapse video")
            }
            .padding(12)
        }
        .background(.bar)
    }

    private var navigation: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Button {
                    gridItemSize = gridItemSize.steppedDown()
                    shrinkAnimationTrigger += 1
                } label: {
                    Image(systemSymbol: .photo)
                        .imageScale(.small)
                        .symbolEffect(.bounce, value: shrinkAnimationTrigger)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .keyboardShortcut("-", modifiers: .command)
                .disabled(gridItemSize.isAtMinimum)
                .help("Smaller thumbnails")

                Slider(
                    value: Binding(
                        get: { gridItemSize.value },
                        set: { gridItemSize = GridItemSize($0) }
                    ),
                    in: GridItemSize.minimum ... GridItemSize.maximum
                )
                .frame(minWidth: 64, idealWidth: 72, maxWidth: 110)

                Button {
                    gridItemSize = gridItemSize.steppedUp()
                    growAnimationTrigger += 1
                } label: {
                    Image(systemSymbol: .photo)
                        .imageScale(.large)
                        .symbolEffect(.bounce, value: growAnimationTrigger)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .keyboardShortcut("=", modifiers: .command)
                .disabled(gridItemSize.isAtMaximum)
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

            Button {
                onJumpToLatest()
                latestAnimationTrigger += 1
            } label: {
                Label("Jump to Latest", systemSymbol: .arrowDownToLine)
                    .labelStyle(.iconOnly)
                    .symbolEffect(.wiggle.byLayer, value: latestAnimationTrigger)
            }
            .buttonStyle(.borderless)
            .help("Jump to latest")
        }
    }

    @ViewBuilder
    private var interval: some View {
        if let averageInterval {
            Label {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("Average interval")
                    Text(averageInterval, format: .number.precision(.fractionLength(2)))
                        .monospacedDigit()
                    Text("s", comment: "Time unit suffix for seconds")
                }
            } icon: {
                Image(systemSymbol: .timer)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize()
            .help("Calculated from original capture timestamps and preserved after compaction.")
        }
    }
}

#Preview {
    ScreenshotGridBottomBar(
        gridItemSize: .constant(.default),
        onJumpToLatest: {},
        averageInterval: 1.48,
        onExport: {}
    )
    .frame(width: 520)
}
