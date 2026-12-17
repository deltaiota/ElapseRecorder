import SwiftUI

/// Shared state for the export save-panel accessory. A reference type so the AppKit save
/// panel can read the final choices back after the SwiftUI accessory has mutated them.
@MainActor
@Observable
final class ExportAccessoryModel {
    var codec: TimelapseVideoCodec {
        didSet { normalizeContainer() }
    }

    var container: TimelapseVideoContainer
    var fpsChoice: FPSChoice
    var customFPS: Int
    var targetDurationSeconds: Double
    var interpolationFrames: Int
    var resolutionCap: Int
    var showsTimestamp: Bool
    var trimEnabled: Bool
    var trimStart: Int
    var trimEnd: Int
    var skipSimilarFrames: Bool
    let frameHashes: [UInt64]

    static let presetFPS = [2, 4, 8, 12, 24, 30, 60, 120, 240]
    static let maxInterpolationFrames = 30
    /// Longest-side pixel caps offered in the UI. 0 means "full resolution".
    static let resolutionCaps = [0, 2160, 1440, 1080, 720]

    enum FPSChoice: Hashable {
        case preset(Int)
        case custom
        case targetDuration
    }

    init(options: ExportOptions = .default, frameHashes: [UInt64] = []) {
        codec = options.codec
        container = options.container
        customFPS = options.framesPerSecond
        targetDurationSeconds = 30
        interpolationFrames = options.interpolationFrames
        resolutionCap = options.maxOutputDimension ?? 0
        showsTimestamp = options.timestampOverlay
        self.frameHashes = frameHashes
        trimEnabled = false
        trimStart = 0
        trimEnd = max(0, frameHashes.count - 1)
        skipSimilarFrames = options.skipSimilarFrames
        fpsChoice = Self.presetFPS.contains(options.framesPerSecond)
            ? .preset(options.framesPerSecond)
            : .custom
        normalizeContainer()
    }

    var frameCount: Int {
        frameHashes.count
    }

    /// Keep the container valid for the chosen codec (e.g. HEVC can't use MP4 here).
    private func normalizeContainer() {
        if !codec.allowedContainers.contains(container) {
            container = codec.allowedContainers.first ?? .mov
        }
    }

    /// The trim range clamped to valid bounds, or nil when trimming is off / covers everything.
    var resolvedTrimRange: ClosedRange<Int>? {
        guard trimEnabled, frameCount > 0 else { return nil }
        let lower = min(max(0, trimStart), frameCount - 1)
        let upper = min(max(lower, trimEnd), frameCount - 1)
        guard lower > 0 || upper < frameCount - 1 else { return nil }
        return lower ... upper
    }

    private var estimatedSourceCount: Int {
        let range = resolvedTrimRange.map { Range($0) } ?? frameHashes.indices
        guard skipSimilarFrames else { return range.count }
        var filter = ExportFrameFilter()
        // A stored zero means "unknown". Only the export can resolve it from the image.
        return frameHashes[range].count { filter.shouldKeep($0 == 0 ? nil : $0) }
    }

    private var resolvedInterpolationFrames: Int {
        min(Self.maxInterpolationFrames, max(0, interpolationFrames))
    }

    private var fixedFrameRate: Int? {
        switch fpsChoice {
        case let .preset(value): value
        case .custom: min(240, max(1, customFPS))
        case .targetDuration: nil
        }
    }

    var estimate: (frameCount: Int, framesPerSecond: Int) {
        let count = TimelapseExportRequest.outputFrameCount(
            sourceFrames: estimatedSourceCount,
            interpolationFrames: resolvedInterpolationFrames
        )
        let rate = fixedFrameRate ?? ExportSelection.frameRate(outputFrames: count, targetSeconds: targetDurationSeconds)
        return (count, rate)
    }

    func selection(destinationURL: URL) -> ExportSelection {
        let options = ExportOptions(
            codec: codec,
            container: container,
            framesPerSecond: fixedFrameRate ?? estimate.framesPerSecond,
            interpolationFrames: resolvedInterpolationFrames,
            maxOutputDimension: resolutionCap == 0 ? nil : resolutionCap,
            timestampOverlay: showsTimestamp,
            trimRange: resolvedTrimRange,
            skipSimilarFrames: skipSimilarFrames
        )
        return ExportSelection(
            destinationURL: destinationURL,
            options: options,
            targetDurationSeconds: fpsChoice == .targetDuration ? targetDurationSeconds : nil
        )
    }
}

struct ExportOptionsAccessory: View {
    @Bindable var model: ExportAccessoryModel
    var onContainerChange: (TimelapseVideoContainer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                formatRow()
                frameRateRow()
                if model.frameCount > 1 {
                    interpolationRow()
                }
                resolutionRow()
            }

            Toggle("Show capture time", isOn: $model.showsTimestamp)
                .help("Burn each frame's capture time into the corner of the video.")

            if model.frameCount > 1 {
                Toggle("Skip near-duplicate frames", isOn: $model.skipSimilarFrames)
                    .help("Drop frames that barely changed from the previous kept frame. Originals are not deleted.")
                trimRow()
            }

            Text(estimateText)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 384, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func formatRow() -> some View {
        GridRow {
            Text("Format")
                .gridColumnAlignment(.trailing)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Picker("Codec", selection: $model.codec) {
                    ForEach(TimelapseVideoCodec.allCases) { codec in
                        Text(codec.title).tag(codec)
                    }
                }
                .labelsHidden()
                .fixedSize()

                Picker("Container", selection: $model.container) {
                    ForEach(TimelapseVideoContainer.allCases) { container in
                        Text(container.title)
                            .tag(container)
                            .selectionDisabled(!model.codec.allowedContainers.contains(container))
                    }
                }
                .fixedSize()
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }
            .onChange(of: model.container) { _, newValue in
                onContainerChange(newValue)
            }
        }
    }

    private func frameRateRow() -> some View {
        GridRow {
            Text("Frame Rate")
                .gridColumnAlignment(.trailing)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Picker("Frame Rate", selection: $model.fpsChoice) {
                    ForEach(ExportAccessoryModel.presetFPS, id: \.self) { fps in
                        Text("\(fps)").tag(ExportAccessoryModel.FPSChoice.preset(fps))
                    }
                    Divider()
                    Text("Custom").tag(ExportAccessoryModel.FPSChoice.custom)
                    Text("Target length").tag(ExportAccessoryModel.FPSChoice.targetDuration)
                }
                .labelsHidden()
                .fixedSize()

                if model.fpsChoice == .custom {
                    TextField("fps", value: $model.customFPS, format: .number)
                        .frame(width: 56)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                    Text("fps")
                        .foregroundStyle(.secondary)
                } else if model.fpsChoice == .targetDuration {
                    TextField("seconds", value: $model.targetDurationSeconds, format: .number)
                        .frame(width: 56)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                    Text("sec")
                        .foregroundStyle(.secondary)
                } else {
                    Text("fps")
                        .foregroundStyle(.secondary)
                }
            }
            .fixedSize()
        }
    }

    private func interpolationRow() -> some View {
        GridRow {
            Text("Interpolation")
                .gridColumnAlignment(.trailing)
                .foregroundStyle(.secondary)

            HStack {
                Stepper(
                    value: $model.interpolationFrames,
                    in: 0 ... ExportAccessoryModel.maxInterpolationFrames
                ) {
                    TextField(
                        "frames",
                        value: $model.interpolationFrames,
                        format: .number
                    )
                    .frame(width: 44)
                    .multilineTextAlignment(.trailing)
                    .textFieldStyle(.roundedBorder)
                }
                .fixedSize()

                Text("crossfade frames")
                    .foregroundStyle(.secondary)
            }
            .help("Insert this many crossfaded frames between each screenshot for a smoother dissolve.")
        }
    }

    private func resolutionRow() -> some View {
        GridRow {
            Text("Resolution")
                .gridColumnAlignment(.trailing)
                .foregroundStyle(.secondary)

            Picker("Resolution", selection: $model.resolutionCap) {
                ForEach(ExportAccessoryModel.resolutionCaps, id: \.self) { cap in
                    Text(resolutionLabel(cap)).tag(cap)
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("Scale the video down so its longest side fits this many pixels.")
        }
    }

    private func trimRow() -> some View {
        HStack(spacing: 6) {
            Toggle("Trim range", isOn: $model.trimEnabled)
                .fixedSize()
            HStack(spacing: 6) {
                TextField("from", value: $model.trimStart, format: .number.grouping(.never))
                    .frame(width: 68)
                Text("to")
                TextField("to", value: $model.trimEnd, format: .number.grouping(.never))
                    .frame(width: 68)
                Text("of \(model.frameCount)")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.trailing)
            .textFieldStyle(.roundedBorder)
            .disabled(!model.trimEnabled)
        }
        .help("Export only frames in this 0-based index range.")
    }

    private func resolutionLabel(_ cap: Int) -> String {
        cap == 0 ? String(localized: "Full") : String(localized: "\(String(cap)) px")
    }

    private var estimateText: String {
        let estimate = model.estimate
        let time = Duration.seconds(Double(estimate.frameCount) / Double(estimate.framesPerSecond))
        let duration = time < .seconds(1)
            ? time.formatted(.units(allowed: [.milliseconds]))
            : time.formatted(.units(maximumUnitCount: 2))
        let frames = String(localized: "\(estimate.frameCount) frames")
        return String(localized: "Estimated length: \(duration) · \(frames)")
    }
}

#Preview {
    ExportOptionsAccessory(
        model: ExportAccessoryModel(frameHashes: Array(repeating: 0, count: 120)),
        onContainerChange: { _ in }
    )
}
