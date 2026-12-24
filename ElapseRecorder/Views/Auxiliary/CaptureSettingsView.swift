import Luminare
import SFSafeSymbols
import SwiftUI

/// The inspector stays pinned below the selected application's sessions.
struct CaptureSettingsView: View {
    struct Context: Equatable {
        var app: AppCaptureSummary
        var whitelistConfig: WhitelistedAppConfig?
        var isRunning: Bool
        var recordingStatus: CapturePresentationStatus
    }

    let context: Context
    let actions: ViewerView.Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let config = context.whitelistConfig {
            LuminareSection {
                intervalControl(config.captureInterval)
                    .luminareRoundingBehavior(top: true)
                LuminareButtonRow {
                    LuminareCompactPicker(selection: Binding(
                        get: { config.captureMode },
                        set: { mode in
                            if mode != config.captureMode { actions.setCaptureMode(context.app, mode) }
                        }
                    )) {
                        ForEach(CaptureMode.allCases, id: \.self) { mode in
                            (mode == .auto ? Text("Auto") : Text("Manual"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .accessibilityAddTraits(config.captureMode == mode ? .isSelected : [])
                        }
                    }
                    .luminareCompactPickerStyle(.segmented)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Capture Mode")
                    captureButton(config)
                        .luminareContentSize(aspectRatio: 2.75, contentMode: .fit, hasFixedHeight: true)
                }
                .luminareContentSize(hasFixedHeight: true)
                .luminareRoundingBehavior(bottom: true)
            }
        } else {
            Button("Add to Whitelist", systemSymbol: .plusCircle) {
                actions.addToWhitelist(context.app)
            }
            .luminareContentSize(hasFixedHeight: true)
        }
    }

    private func intervalControl(_ interval: TimeInterval) -> some View {
        let seconds = Binding<Int>(
            get: { Int(interval) },
            set: { actions.setCaptureInterval(context.app, TimeInterval($0).sanitizedCaptureInterval) }
        )
        // The track has useful presets, but typed values between them stay exact.
        let preset = Binding<TimeInterval>(
            get: { Self.presetSeconds.min { abs($0 - interval) < abs($1 - interval) } ?? 1 },
            set: { actions.setCaptureInterval(context.app, $0) }
        )
        return LuminareSliderPicker("Capture Interval", Self.presetSeconds, selection: preset) { _ in
            HStack(spacing: 4) {
                TextField("Seconds", value: seconds, format: .number.grouping(.never))
                    .textFieldStyle(.plain)
                    .monospacedDigit()
                    .frame(width: 38)
                Text("s", comment: "Time unit suffix for seconds")
                    .foregroundStyle(.secondary)
                Stepper("Seconds", value: seconds, in: 1 ... 3600)
                    .labelsHidden()
                    .controlSize(.small)
            }
        }
        .accessibilityValue(Text("\(seconds.wrappedValue) seconds"))
    }

    private func captureButton(_ config: WhitelistedAppConfig) -> some View {
        let command = ViewerView.CaptureCommand(
            config: config,
            hasLiveSession: context.recordingStatus.hasLiveSession
        )
        return Button {
            actions.perform(command, for: context.app)
        } label: {
            Label {
                Text(command.shortTitle)
            } icon: {
                Image(systemSymbol: command.systemSymbol)
                    .foregroundStyle(command == .resumeAuto ? Color.accentColor : command.tint)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            }
        }
        .accessibilityLabel(command.title)
        .disabled(command == .startCapture && !context.isRunning)
        .help(command.title)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: command)
    }

    private static let presetSeconds: [TimeInterval] = [1, 5, 15, 30, 60, 300, 900, 3600]
}

#Preview {
    CaptureSettingsView(
        context: .init(
            app: AppCaptureSummary(bundleIdentifier: "com.apple.TextEdit", displayName: "TextEdit", sessionCount: 3, screenshotCount: 128, lastCapturedAt: .now),
            whitelistConfig: WhitelistedAppConfig(bundleIdentifier: "com.apple.TextEdit", displayName: "TextEdit", captureInterval: 5, isEnabled: true),
            isRunning: true,
            recordingStatus: .capturing
        ),
        actions: ViewerView.Actions()
    )
    .padding(12)
    .frame(width: 350)
}
