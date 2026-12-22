import AppKit
import Luminare
import SwiftUI

/// Shared state for the export save-panel accessory. A reference type lets the AppKit
/// save panel read the choices after the SwiftUI accessory has mutated them.
@MainActor
@Observable
final class ExportAccessoryModel {
    var format: ExportFormat
    var fpsChoice: FPSChoice
    var framesPerSecond: Int
    var targetDurationSeconds: Double
    var resolutionCap: Int
    var trimEnabled: Bool
    var trimStart: Int {
        didSet { if trimEnd < trimStart { trimEnd = trimStart } }
    }

    var trimEnd: Int
    var interpolationFrames: Int
    var skipSimilarFrames: Bool
    var showsTimestamp: Bool

    let isSelection: Bool
    private let frameHashes: [UInt64]
    @ObservationIgnored private var filteredCount: (range: Range<Int>, count: Int)?

    static let presetFPS = [2, 4, 8, 12, 24, 30, 60, 120, 240]
    static let maxInterpolationFrames = 30
    /// Longest-side pixel caps offered in the UI. Zero keeps the original resolution.
    static let resolutionCaps = [0, 2160, 1440, 1080, 720]

    enum FPSChoice: Hashable {
        case frameRate
        case targetDuration
    }

    init(
        frameHashes: [UInt64],
        isSelection: Bool = false,
        preset: ExportPreset = .default
    ) {
        self.frameHashes = frameHashes
        self.isSelection = isSelection
        format = preset.format
        fpsChoice = preset.targetDurationSeconds == nil ? .frameRate : .targetDuration
        framesPerSecond = min(240, max(1, preset.framesPerSecond))
        targetDurationSeconds = max(0.1, preset.targetDurationSeconds ?? 30)
        resolutionCap = preset.maxOutputDimension ?? 0
        trimEnabled = false
        trimStart = 1
        trimEnd = max(1, frameHashes.count)
        interpolationFrames = 0
        skipSimilarFrames = false
        showsTimestamp = false
    }

    var container: TimelapseVideoContainer {
        format.container
    }

    var frameCount: Int {
        frameHashes.count
    }

    /// The one-based UI range converted to an inclusive zero-based export range.
    var resolvedTrimRange: ClosedRange<Int>? {
        guard trimEnabled, frameCount > 1 else { return nil }
        let lower = min(max(1, trimStart), frameCount)
        let upper = min(max(lower, trimEnd), frameCount)
        guard lower > 1 || upper < frameCount else { return nil }
        return (lower - 1) ... (upper - 1)
    }

    private var estimatedSourceCount: Int {
        let range = resolvedTrimRange.map { Range($0) } ?? frameHashes.indices
        guard skipSimilarFrames, frameCount > 1 else { return range.count }
        if let filteredCount, filteredCount.range == range { return filteredCount.count }

        var filter = ExportFrameFilter()
        // The hashes are immutable. Changing playback speed shouldn't rescan the selection.
        // A stored zero is unknown until the exporter reads the actual image.
        let count = frameHashes[range].count { filter.shouldKeep($0 == 0 ? nil : $0) }
        filteredCount = (range, count)
        return count
    }

    private var resolvedInterpolationFrames: Int {
        guard frameCount > 1 else { return 0 }
        return min(Self.maxInterpolationFrames, max(0, interpolationFrames))
    }

    private var resolvedFrameRate: Int? {
        guard fpsChoice == .frameRate else { return nil }
        return min(240, max(1, framesPerSecond))
    }

    private var resolvedTargetDuration: Double {
        max(0.1, targetDurationSeconds)
    }

    var estimate: (frameCount: Int, framesPerSecond: Int) {
        let count = TimelapseExportRequest.outputFrameCount(
            sourceFrames: estimatedSourceCount,
            interpolationFrames: resolvedInterpolationFrames
        )
        let rate = resolvedFrameRate
            ?? ExportSelection.frameRate(outputFrames: count, targetSeconds: resolvedTargetDuration)
        return (count, rate)
    }

    func selection(destinationURL: URL) -> ExportSelection {
        let options = ExportOptions(
            codec: format.codec,
            container: container,
            framesPerSecond: resolvedFrameRate ?? estimate.framesPerSecond,
            interpolationFrames: resolvedInterpolationFrames,
            maxOutputDimension: resolutionCap == 0 ? nil : resolutionCap,
            timestampOverlay: showsTimestamp,
            trimRange: resolvedTrimRange,
            skipSimilarFrames: frameCount > 1 && skipSimilarFrames
        )
        return ExportSelection(
            destinationURL: destinationURL,
            options: options,
            targetDurationSeconds: fpsChoice == .targetDuration ? resolvedTargetDuration : nil
        )
    }
}

struct ExportOptionsAccessory: View {
    @Bindable var model: ExportAccessoryModel
    var onContainerChange: (TimelapseVideoContainer) -> Void

    @State private var showsImageProcessing = false

    var body: some View {
        VStack(spacing: 12) {
            let controls = Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Format").foregroundStyle(.secondary).gridColumnAlignment(.trailing).accessibilityHidden(true)
                    formatControls.frame(height: 24)
                }
                GridRow {
                    Text("Playback").foregroundStyle(.secondary).accessibilityHidden(true)
                    playbackControls.frame(height: 24)
                }
                if model.frameCount > 1 {
                    GridRow {
                        Text("Range").foregroundStyle(.secondary).accessibilityHidden(true)
                        rangeControls.frame(height: 24)
                    }
                }
            }
            if #available(macOS 26.0, *) {
                controls.buttonSizing(.flexible)
            } else {
                controls
            }
            HStack(spacing: 8) {
                processingButton
                Spacer(minLength: 0)
                let estimate = estimateText
                Text(estimate)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .allowsTightening(true)
                    .help(estimate)
            }
        }
        .padding(16)
        .frame(width: 452)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: model.container) { _, container in onContainerChange(container) }
    }

    private var formatControls: some View {
        HStack(spacing: 8) {
            Picker("Format", selection: $model.format) {
                ForEach(ExportFormat.allCases, id: \.self) { format in
                    Text(verbatim: format.title).tag(format)
                }
            }
            .frame(width: 162, alignment: .leading)
            Picker("Resolution", selection: $model.resolutionCap) {
                ForEach(ExportAccessoryModel.resolutionCaps, id: \.self) { cap in
                    Text(cap == 0 ? String(localized: "Original resolution") : String(localized: "\(String(cap)) px"))
                        .tag(cap)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("Scale the video down so its longest side fits this many pixels.")
        }
        .labelsHidden()
    }

    private var playbackControls: some View {
        HStack(spacing: 8) {
            Picker("Playback", selection: $model.fpsChoice) {
                Text("By frame rate").tag(ExportAccessoryModel.FPSChoice.frameRate)
                Text("Target length").tag(ExportAccessoryModel.FPSChoice.targetDuration)
            }
            .labelsHidden()
            .frame(width: 162, alignment: .leading)

            if model.fpsChoice == .frameRate {
                ExportNumberField(
                    String(localized: "Frames per second"), value: $model.framesPerSecond,
                    in: 1 ... 240, presets: ExportAccessoryModel.presetFPS
                )
                .frame(width: 96, height: 22)
                Text("fps").foregroundStyle(.secondary).fixedSize()
            } else {
                ExportNumberField(seconds: $model.targetDurationSeconds)
                    .frame(width: 96, height: 22)
                Text("s", comment: "Time unit suffix for seconds").foregroundStyle(.secondary).fixedSize()
            }
        }
    }

    private var rangeControls: some View {
        HStack(spacing: 6) {
            Picker("Range", selection: $model.trimEnabled) {
                Text(fullRangeTitle).tag(false)
                Text("Custom").tag(true)
            }
            .labelsHidden()
            .frame(width: model.trimEnabled ? 112 : nil, alignment: .leading)

            if model.trimEnabled {
                ExportNumberField(String(localized: "First screenshot"), value: $model.trimStart, in: 1 ... model.frameCount)
                    .frame(width: 62, height: 22)
                Text("to").foregroundStyle(.secondary)
                ExportNumberField(String(localized: "Last screenshot"), value: $model.trimEnd, in: model.trimStart ... model.frameCount)
                    .frame(width: 62, height: 22)
                Text("of \(model.frameCount)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var fullRangeTitle: String {
        model.isSelection
            ? String(localized: "\(model.frameCount) selected screenshots")
            : String(localized: "All \(model.frameCount) screenshots")
    }

    private var processingButton: some View {
        let count = (model.showsTimestamp ? 1 : 0) + (model.skipSimilarFrames ? 1 : 0) + (model.interpolationFrames > 0 ? 1 : 0)
        return Button {
            showsImageProcessing.toggle()
        } label: {
            if count == 0 {
                Text("Image Processing…")
            } else {
                Text("Image Processing (\(count))…")
            }
        }
        .fixedSize()
        .luminarePopover(isPresented: $showsImageProcessing) {
            VStack(alignment: .leading, spacing: 12) {
                if model.frameCount > 1 {
                    Toggle("Skip near-duplicate frames", isOn: $model.skipSimilarFrames)
                        .help("Drop frames that barely changed from the previous kept frame. Originals are not deleted.")
                }
                Toggle("Show capture time", isOn: $model.showsTimestamp)
                    .help("Burn each frame's capture time into the corner of the video.")
                if model.frameCount > 1 {
                    Divider()
                    HStack(spacing: 6) {
                        Text("Crossfade")
                        Spacer(minLength: 12)
                        ExportNumberField(
                            String(localized: "Crossfade frames"), value: $model.interpolationFrames,
                            in: 0 ... ExportAccessoryModel.maxInterpolationFrames
                        )
                        .frame(width: 44, height: 22)
                        Stepper("Crossfade frames", value: $model.interpolationFrames, in: 0 ... ExportAccessoryModel.maxInterpolationFrames)
                            .labelsHidden()
                            .controlSize(.small)
                        Text("frames").foregroundStyle(.secondary)
                    }
                    .help("Insert this many crossfaded frames between each screenshot for a smoother dissolve.")
                }
            }
            .padding(16)
            .frame(width: 280)
        }
    }

    private var estimateText: String {
        let estimate = model.estimate
        let time = Duration.seconds(Double(estimate.frameCount) / Double(estimate.framesPerSecond))
        let duration = time < .seconds(1)
            ? time.formatted(.units(allowed: [.milliseconds], width: .narrow))
            : time.formatted(.units(width: .narrow, maximumUnitCount: 2))
        let frames = String(localized: "\(estimate.frameCount) frames")
        if model.fpsChoice == .targetDuration {
            return String(localized: "About \(duration) · \(frames) · \(estimate.framesPerSecond) fps")
        }
        return String(localized: "About \(duration) · \(frames)")
    }
}

/// NSSavePanel can accept Return without first sending the field an end-editing event.
/// Publish valid edits immediately, but leave incomplete input alone until focus moves.
private struct ExportNumberField: NSViewRepresentable {
    let label: String
    let presets: [Int]
    @Binding private var text: String

    init(_ label: String, value: Binding<Int>, in bounds: ClosedRange<Int>, presets: [Int] = []) {
        self.label = label
        self.presets = presets
        _text = Binding(
            get: { String(value.wrappedValue) },
            set: { input in
                if let number = Int(input) {
                    value.wrappedValue = min(bounds.upperBound, max(bounds.lowerBound, number))
                }
            }
        )
    }

    init(seconds: Binding<Double>) {
        label = String(localized: "Target length in seconds")
        presets = []
        let style = FloatingPointFormatStyle<Double>.number.grouping(.never)
        _text = Binding(
            get: { seconds.wrappedValue.formatted(style) },
            set: { input in
                if let number = try? Double(input, format: style, lenient: false), number.isFinite {
                    seconds.wrappedValue = max(0.1, number)
                }
            }
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(value: $text)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field: NSTextField
        if presets.isEmpty {
            field = NSTextField()
            field.alignment = .right
        } else {
            let combo = NSComboBox()
            combo.addItems(withObjectValues: presets.map(String.init))
            combo.numberOfVisibleItems = presets.count
            combo.completes = false
            field = combo
        }
        field.delegate = context.coordinator
        field.setAccessibilityLabel(label)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.value = $text
        let current = text
        guard coordinator.lastValue != current else { return }
        coordinator.lastValue = current
        if let editor = field.currentEditor() {
            // An external change (e.g. the stepper) also has to reach AppKit's field editor.
            editor.string = current
            editor.selectAll(nil)
        } else {
            field.stringValue = current
        }
    }

    final class Coordinator: NSObject, NSComboBoxDelegate {
        var value: Binding<String>
        var lastValue: String?

        init(value: Binding<String>) {
            self.value = value
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            value.wrappedValue = field.currentEditor()?.string ?? field.stringValue
            // Don't rewrite a partial entry such as “0.” with its normalized numeric value.
            lastValue = value.wrappedValue
        }

        func comboBoxSelectionDidChange(_ notification: Notification) {
            guard let combo = notification.object as? NSComboBox,
                  let selected = combo.objectValueOfSelectedItem as? String else { return }
            value.wrappedValue = selected
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            field.stringValue = value.wrappedValue
        }
    }
}

#Preview {
    ExportOptionsAccessory(
        model: ExportAccessoryModel(frameHashes: Array(repeating: 0, count: 120)),
        onContainerChange: { _ in }
    )
}
