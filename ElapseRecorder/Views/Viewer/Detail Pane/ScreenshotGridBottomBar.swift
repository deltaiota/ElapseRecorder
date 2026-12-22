import Luminare
import SFSafeSymbols
import SwiftUI

/// The detail-pane bottom bar: thumbnail-size controls, jump-to-latest, and export.
struct ScreenshotGridBottomBar: View {
    @Binding var gridItemSize: GridItemSize
    var onJumpToLatest: () -> Void
    var isExportDisabled: Bool = false
    var averageInterval: TimeInterval?
    var totalCount: Int
    var selectedCount: Int
    var onExport: () -> Void

    @State private var shrinkAnimationTrigger = 0
    @State private var growAnimationTrigger = 0
    @State private var latestAnimationTrigger = 0

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    navigation
                    interval()
                    Spacer(minLength: 0)
                    exportButton
                }
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 6) {
                        navigation
                        interval()
                    }
                    Spacer(minLength: 0)
                    exportButton
                }
                VStack(spacing: 8) {
                    navigation
                    HStack {
                        interval(compact: true)
                        Spacer(minLength: 0)
                        exportButton
                    }
                }
            }
            .padding(12)
        }
        .background(.bar)
    }

    private var exportButton: some View {
        Button(action: onExport) {
            Text(exportTitle).padding(.horizontal, 10)
        }
        .buttonStyle(.luminare(tinted: true))
        .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
        .disabled(isExportDisabled)
    }

    private var exportTitle: String {
        if selectedCount > 0 { return String(localized: "Export \(selectedCount) Selected…") }
        if totalCount > 0 { return String(localized: "Export All \(totalCount)…") }
        return String(localized: "Export…")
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
                .frame(minWidth: 64, idealWidth: 72, maxWidth: 110)
                .accessibilityLabel("Thumbnail size")

                Button {
                    gridItemSize = gridItemSize.steppedUp()
                    growAnimationTrigger += 1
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

            Button {
                onJumpToLatest()
                latestAnimationTrigger += 1
            } label: {
                Label("Jump to Latest", systemSymbol: .arrowDownToLine)
                    .labelStyle(.iconOnly)
                    .symbolEffect(.wiggle.byLayer, value: latestAnimationTrigger)
            }
            .buttonStyle(.luminareIcon)
            .help("Jump to latest")
        }
    }

    @ViewBuilder
    private func interval(compact: Bool = false) -> some View {
        if let averageInterval {
            Label {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if !compact { Text("Average interval") }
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
            .accessibilityLabel("Average interval")
            .accessibilityValue(Text(Duration.seconds(averageInterval).formatted(.units(allowed: [.milliseconds, .seconds]))))
            .help("Calculated from original capture timestamps and preserved after compaction.")
        }
    }
}

#Preview {
    ScreenshotGridBottomBar(
        gridItemSize: .constant(.default),
        onJumpToLatest: {},
        averageInterval: 1.48,
        totalCount: 501,
        selectedCount: 0,
        onExport: {}
    )
    .frame(width: 520)
}
