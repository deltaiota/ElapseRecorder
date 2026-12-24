import AppKit
import Combine
import ComposableArchitecture
import Defaults
import LaunchAtLogin
import SFSafeSymbols
import Sparkle
import SwiftUI

struct MenuBarView: View {
    @Bindable var store: StoreOf<AppFeature>
    let updater: SPUUpdater

    @Default(.captureImageFormat) private var selectedImageFormat
    @Default(.captureHEICQuality) private var selectedHEICQuality

    private var shortVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    private var buildVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
    }

    var body: some View {
        frontmostAppSection()

        Divider()

        Section(captureCountTitle) {
            Button("Show Library", systemSymbol: .rectangleStack) {
                LibraryWindowController.show(store: store)
            }
            .keyboardShortcut("l")

            screenshotQualityMenu()
        }

        Section(totalScreenshotCountTitle) {
            LaunchAtLogin.Toggle {
                Text("Launch at Login")
            }

            CheckForUpdatesButton(updater: updater)
        }

        Section("Version \(shortVersion) (\(buildVersion))") {
            AboutMenuButton()

            Button("Quit Elapse Recorder") {
                NSApp.terminate(nil)
            }
            .keyboardShortcut("q")
        }
    }

    @ViewBuilder
    private func frontmostAppSection() -> some View {
        if let context = frontmostAppContext {
            Section(context.application.displayName) {
                if let config = context.config {
                    if let symbol = context.recordingStatus.systemSymbol {
                        Label(context.recordingStatus.title, systemSymbol: symbol)
                            .foregroundStyle(context.recordingStatus.color)
                            .accessibilityLabel(context.recordingStatus.accessibilityTitle)
                    }

                    Picker("Capture Mode", selection: captureModeBinding(for: context.application.bundleIdentifier)) {
                        Text("Auto Capture")
                            .tag(CaptureMode.auto)

                        Text("Manual Capture")
                            .tag(CaptureMode.manual)
                    }

                    frontmostCaptureControl(context, config: config)

                    Button("Remove \(context.application.displayName) from Whitelist", systemSymbol: .minusCircle) {
                        removeFromWhitelist(context.application)
                    }
                } else {
                    Button("Add \(context.application.displayName) to Whitelist", systemSymbol: .plusCircle) {
                        addToWhitelist(context.application)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func frontmostCaptureControl(
        _ context: FrontmostAppContext,
        config: WhitelistedAppConfig
    ) -> some View {
        switch config.captureMode {
        case .auto:
            Toggle(
                "Auto Capture",
                isOn: autoCaptureBinding(for: context.application.bundleIdentifier)
            )

        case .manual:
            Button(
                context.hasSession ? "Stop Capture" : "Start Capture",
                systemSymbol: context.hasSession ? .stopFill : .recordCircle
            ) {
                toggleCapture(for: context)
            }
        }
    }

    private func screenshotQualityMenu() -> some View {
        Menu {
            ForEach(Self.screenshotQualityPresets) { preset in
                screenshotQualityButton(preset)
            }
        } label: {
            Label("Screenshot Quality", systemSymbol: .sliderHorizontal3)
        }
    }

    private func screenshotQualityButton(_ preset: ScreenshotQualityPreset) -> some View {
        Button {
            applyScreenshotQualityPreset(preset)
        } label: {
            if selectedScreenshotQualityPreset == preset {
                Text(verbatim: "✓ ") + Text(preset.title)
            } else {
                Text(preset.title)
            }
            Text(preset.subtitle)
        }
    }

    private var frontmostApplication: RunningApplication? {
        guard let application = NSWorkspace.shared.frontmostApplication,
              let bundleIdentifier = application.bundleIdentifier
        else {
            return nil
        }

        return RunningApplication(
            bundleIdentifier: bundleIdentifier,
            displayName: application.localizedName ?? bundleIdentifier,
            processIdentifier: application.processIdentifier
        )
    }

    private var frontmostAppContext: FrontmostAppContext? {
        guard let application = frontmostApplication else {
            return nil
        }

        let config = whitelistConfig(for: application.bundleIdentifier)
        return FrontmostAppContext(
            application: application,
            config: config,
            recordingStatus: CapturePresentationStatus(
                snapshot: store.captureEngine.activeSessions[application.bundleIdentifier],
                config: config,
                bundleIdentifier: application.bundleIdentifier,
                processIdentifier: application.processIdentifier
            )
        )
    }

    private var captureCountTitle: String {
        let count = store.captureEngine.activeSessions.values.count { snapshot in
            guard let config = whitelistConfig(for: snapshot.handle.bundleIdentifier),
                  let application = store.captureEngine.runningApplications[snapshot.handle.bundleIdentifier]
            else { return false }
            return CapturePresentationStatus(
                snapshot: snapshot,
                config: config,
                bundleIdentifier: application.bundleIdentifier,
                processIdentifier: application.processIdentifier
            ).isCapturing
        }
        return String(localized: "Capturing \(count) Apps")
    }

    private var totalScreenshotCountTitle: String {
        String(localized: "Total \(store.viewer.apps.reduce(0) { $0 + $1.screenshotCount }) Screenshots")
    }

    private var selectedScreenshotQualityPreset: ScreenshotQualityPreset {
        if selectedImageFormat == .png {
            return Self.pngScreenshotQualityPreset
        }

        return Self.screenshotQualityPresets.first {
            $0.format == selectedImageFormat && $0.heicQuality == selectedHEICQuality
        } ?? Self.defaultScreenshotQualityPreset
    }

    private func whitelistConfig(for bundleIdentifier: String) -> WhitelistedAppConfig? {
        store.whitelistConfigs.first { $0.bundleIdentifier == bundleIdentifier }
    }

    private func autoCaptureBinding(for bundleIdentifier: String) -> Binding<Bool> {
        Binding(
            get: {
                whitelistConfig(for: bundleIdentifier)?.isEnabled ?? false
            },
            set: {
                store.send(.whitelistEnabledChanged(bundleIdentifier, $0))
            }
        )
    }

    private func captureModeBinding(for bundleIdentifier: String) -> Binding<CaptureMode> {
        Binding(
            get: {
                whitelistConfig(for: bundleIdentifier)?.captureMode ?? .auto
            },
            set: {
                store.send(.whitelistCaptureModeChanged(bundleIdentifier, $0))
            }
        )
    }

    private func addToWhitelist(_ application: RunningApplication) {
        store.send(.captureEngine(.runningApplicationRegistered(application)))
        store.send(.addRunningApplicationButtonTapped(application.id))
    }

    private func removeFromWhitelist(_ application: RunningApplication) {
        store.send(.captureEngine(.runningApplicationRegistered(application)))
        store.send(
            .removeWhitelistButtonTapped(application.bundleIdentifier)
        )
    }

    private func toggleCapture(for context: FrontmostAppContext) {
        if context.hasSession {
            store.send(.captureEngine(.captureStop(context.application.bundleIdentifier)))
        } else {
            store.send(.captureEngine(.runningApplicationRegistered(context.application)))
            store.send(.captureEngine(.captureStart(context.application.bundleIdentifier)))
        }
    }

    private func applyScreenshotQualityPreset(_ preset: ScreenshotQualityPreset) {
        selectedImageFormat = preset.format
        selectedHEICQuality = preset.heicQuality
    }

    private struct ScreenshotQualityPreset: Equatable, Identifiable {
        var id: String
        var title: LocalizedStringKey
        var subtitle: LocalizedStringKey
        var format: CaptureImageFormat
        var heicQuality: Double
    }

    private struct FrontmostAppContext {
        var application: RunningApplication
        var config: WhitelistedAppConfig?
        var recordingStatus: CapturePresentationStatus
        var hasSession: Bool { recordingStatus.hasLiveSession }
    }

    private static let defaultScreenshotQualityPreset = ScreenshotQualityPreset(
        id: "balanced",
        title: "Balanced",
        subtitle: "HEIC, good clarity with moderate file size",
        format: .heic,
        heicQuality: 0.82
    )

    private static let pngScreenshotQualityPreset = ScreenshotQualityPreset(
        id: "png",
        title: "Lossless PNG",
        subtitle: "Largest files, exact pixels",
        format: .png,
        heicQuality: defaultScreenshotQualityPreset.heicQuality
    )

    private static let screenshotQualityPresets = [
        ScreenshotQualityPreset(
            id: "compact",
            title: "Compact",
            subtitle: "HEIC, smaller files with lighter detail",
            format: .heic,
            heicQuality: 0.60
        ),
        defaultScreenshotQualityPreset,
        ScreenshotQualityPreset(
            id: "clear",
            title: "Clear",
            subtitle: "HEIC, sharper frames with larger files",
            format: .heic,
            heicQuality: 0.95
        ),
        pngScreenshotQualityPreset,
    ]
}

private struct CheckForUpdatesButton: View {
    @StateObject private var viewModel: CheckForUpdatesViewModel
    private let updater: SPUUpdater

    init(updater: SPUUpdater) {
        self.updater = updater
        _viewModel = StateObject(wrappedValue: CheckForUpdatesViewModel(updater: updater))
    }

    var body: some View {
        Button("Check for Updates…", systemSymbol: .arrowTrianglehead2ClockwiseRotate90) {
            updater.checkForUpdates()
        }
        .disabled(!viewModel.canCheckForUpdates)
    }
}

private final class CheckForUpdatesViewModel: ObservableObject {
    @Published private(set) var canCheckForUpdates = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }
}
