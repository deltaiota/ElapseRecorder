import SFSafeSymbols
import SwiftUI

/// The inspector stays pinned below the selected application's sessions.
struct CaptureSettingsView: View {
    struct Context: Equatable {
        var app: AppCaptureSummary
        var whitelistConfig: WhitelistedAppConfig?
        var isRunning: Bool
        var isCapturing: Bool
    }

    let context: Context
    let actions: ViewerView.Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let config = context.whitelistConfig {
            VStack(spacing: 10) {
                intervalControl(config.captureInterval)
                HStack(spacing: 8) {
                    ViewThatFits(in: .horizontal) {
                        modePicker(config, automatic: "Auto Capture", manual: "Manual Capture")
                        modePicker(config, automatic: "Auto", manual: "Manual")
                    }
                    Spacer(minLength: 0)
                    captureButton(config)
                }
            }
        } else {
            Label("Whitelist this app to configure capture.", systemSymbol: .minusCircle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func intervalControl(_ interval: TimeInterval) -> some View {
        let seconds = Binding<Int>(
            get: { Int(interval) },
            set: { actions.setCaptureInterval(context.app, TimeInterval($0).sanitizedCaptureInterval) }
        )
        let presets = Self.presetSeconds
        let preset = Binding<Double>(
            get: {
                Double(presets.indices.min { abs(presets[$0] - interval) < abs(presets[$1] - interval) } ?? 0)
            },
            set: { actions.setCaptureInterval(context.app, presets[Int($0.rounded())]) }
        )
        return VStack(spacing: 5) {
            HStack(spacing: 5) {
                Text("Capture Interval")
                    .font(.callout.weight(.medium))
                Spacer(minLength: 0)
                TextField("Seconds", value: seconds, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 48)
                Text("s", comment: "Time unit suffix for seconds")
                    .foregroundStyle(.secondary)
                Stepper("Seconds", value: seconds, in: 1 ... 3600)
                    .labelsHidden()
                    .controlSize(.small)
            }
            Slider(value: preset, in: 0 ... Double(presets.count - 1), step: 1) {
                Text("Capture Interval")
            } minimumValueLabel: {
                Text("1s", comment: "A minimum capture interval of 1 second")
            } maximumValueLabel: {
                Text("1h", comment: "A maximum capture interval of 1 hour")
            }
            .labelsHidden()
            .controlSize(.small)
            .font(.caption)
            .accessibilityValue(Text("\(seconds.wrappedValue) seconds"))
        }
    }

    private func modePicker(_ config: WhitelistedAppConfig, automatic: LocalizedStringKey, manual: LocalizedStringKey) -> some View {
        Picker("Capture Mode", selection: Binding(
            get: { config.captureMode },
            set: { actions.setCaptureMode(context.app, $0) }
        )) {
            Text(automatic).tag(CaptureMode.auto)
            Text(manual).tag(CaptureMode.manual)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
    }

    private func captureButton(_ config: WhitelistedAppConfig) -> some View {
        let command = ViewerView.CaptureCommand(config: config, isCapturing: context.isCapturing)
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
            .frame(minWidth: 66)
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .disabled(config.captureMode == .manual && !context.isRunning)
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
            isCapturing: true
        ),
        actions: ViewerView.Actions()
    )
    .padding(12)
    .frame(width: 275)
}
