import ComposableArchitecture
import Luminare
import SFSafeSymbols
import SwiftUI

struct ViewerView: View {
    let store: StoreOf<ViewerFeature>
    var captureConfiguration = CaptureConfiguration()
    var actions = Actions()

    var body: some View {
        let destination = Binding {
            store.sessionListSelection
        } set: { selection in
            store.send(.sessionListSelectionChanged(selection))
        }
        NavigationStack {
            sessions
                .navigationDestination(item: destination) { _ in
                    DetailPaneView(store: store, onRefresh: actions.refresh)
                        .navigationBarBackButtonHidden()
                }
        }
    }

    private var sessions: some View {
        let context = selectedAppContext
        return VStack(spacing: 0) {
            LuminarePane {
                SessionListColumn(store: store, captureConfiguration: captureConfiguration)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } header: {
                HStack(spacing: 10) {
                    if let context {
                        let identity = InstalledAppIdentity(app: context.app)
                        AppIconView(icon: identity.icon)
                            .frame(width: 22, height: 22)
                            .accessibilityHidden(true)
                        Text(identity.localizedName)
                            .font(.title2.weight(.semibold))
                            .lineLimit(1)
                            .help(identity.localizedName)
                    } else {
                        Text("Sessions").font(.title2.weight(.semibold))
                    }
                    Spacer(minLength: 0)
                    LibraryRefreshButton(action: actions.refresh)
                        .buttonStyle(.luminareToolbar)
                }
            }
            if let context {
                Divider()
                CaptureSettingsView(context: context, actions: actions)
                    .id(context.app.id)
                    .padding(16)
            }
        }
    }

    /// The selected app, resolved from captured apps or synthesized from a whitelist entry
    /// that has no captures yet. Drives the capture-settings inspector in the session column.
    private var selectedApp: AppCaptureSummary? {
        guard let selectedBundleIdentifier = store.selectedBundleIdentifier else {
            return nil
        }

        if let captured = store.apps.first(where: { $0.bundleIdentifier == selectedBundleIdentifier }) {
            return captured
        }

        guard let config = captureConfiguration.whitelistConfigs
            .first(where: { $0.bundleIdentifier == selectedBundleIdentifier })
        else {
            return nil
        }

        return AppCaptureSummary(
            bundleIdentifier: config.bundleIdentifier,
            displayName: config.displayName,
            sessionCount: 0,
            screenshotCount: 0,
            lastCapturedAt: nil
        )
    }

    private var selectedAppContext: CaptureSettingsView.Context? {
        guard let selectedApp else {
            return nil
        }

        let config = captureConfiguration.whitelistConfigs
            .first { $0.bundleIdentifier == selectedApp.bundleIdentifier }
        return CaptureSettingsView.Context(
            app: selectedApp,
            whitelistConfig: config,
            isRunning: captureConfiguration.runningApplications[selectedApp.id] != nil,
            recordingStatus: captureConfiguration.recordingStatus(
                bundleIdentifier: selectedApp.id,
                config: config
            )
        )
    }
}

struct LibraryRefreshButton: View {
    let action: () -> Void
    @State private var refreshTrigger = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            action()
            if !reduceMotion { refreshTrigger += 1 }
        } label: {
            Image(systemSymbol: .arrowCounterclockwise)
                .symbolEffect(.rotate, options: .speed(8), value: refreshTrigger)
        }
        .accessibilityLabel("Refresh")
        .help("Refresh")
    }
}

extension ViewerView {
    struct CaptureConfiguration {
        var whitelistConfigs: [WhitelistedAppConfig] = []
        var runningApplications: [String: RunningApplication] = [:]
        var activeSessions: [String: RecordingSessionSnapshot] = [:]

        func recordingStatus(
            bundleIdentifier: String,
            config: WhitelistedAppConfig?,
            sessionID: UUID? = nil
        ) -> CapturePresentationStatus {
            guard let application = runningApplications[bundleIdentifier] else { return .idle }
            return CapturePresentationStatus(
                snapshot: activeSessions[bundleIdentifier],
                config: config,
                bundleIdentifier: bundleIdentifier,
                processIdentifier: application.processIdentifier,
                sessionID: sessionID
            )
        }
    }

    enum CaptureCommand: Equatable {
        case pauseAuto, resumeAuto, startCapture, stopCapture

        init(config: WhitelistedAppConfig, hasLiveSession: Bool) {
            self = switch config.captureMode {
            case .auto: config.isEnabled ? .pauseAuto : .resumeAuto
            case .manual: hasLiveSession ? .stopCapture : .startCapture
            }
        }

        var title: String {
            switch self {
            case .pauseAuto: String(localized: "Pause Capture")
            case .resumeAuto: String(localized: "Resume Capture")
            case .startCapture: String(localized: "Start Capture")
            case .stopCapture: String(localized: "Stop Capture")
            }
        }

        var shortTitle: LocalizedStringKey {
            switch self {
            case .pauseAuto: "Pause"
            case .resumeAuto: "Resume"
            case .startCapture: "Start"
            case .stopCapture: "Stop"
            }
        }

        var systemSymbol: SFSymbol {
            switch self {
            case .pauseAuto: .pauseFill
            case .resumeAuto: .playFill
            case .startCapture: .recordCircle
            case .stopCapture: .stopCircle
            }
        }

        var tint: Color {
            switch self {
            case .pauseAuto, .resumeAuto: .orange
            case .startCapture, .stopCapture: .red
            }
        }
    }

    struct Actions {
        var refresh: () -> Void = {}
        var setCaptureState: (AppCaptureSummary, Bool) -> Void = { _, _ in }
        var setCaptureInterval: (AppCaptureSummary, TimeInterval) -> Void = { _, _ in }
        var setCaptureMode: (AppCaptureSummary, CaptureMode) -> Void = { _, _ in }
        var startCapture: (AppCaptureSummary) -> Void = { _ in }
        var stopCapture: (AppCaptureSummary) -> Void = { _ in }
        var removeFromWhitelist: (AppCaptureSummary) -> Void = { _ in }
        var addToWhitelist: (AppCaptureSummary) -> Void = { _ in }

        func perform(_ command: CaptureCommand, for app: AppCaptureSummary) {
            switch command {
            case .pauseAuto: setCaptureState(app, false)
            case .resumeAuto: setCaptureState(app, true)
            case .startCapture: startCapture(app)
            case .stopCapture: stopCapture(app)
            }
        }
    }
}

#Preview {
    LuminareView {
        ViewerView(store: .init(initialState: ViewerFeature.State()) {
            ViewerFeature()
        })
    }
    .frame(width: 630, height: 660)
}
