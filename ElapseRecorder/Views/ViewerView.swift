import ComposableArchitecture
import SFSafeSymbols
import SwiftUI

struct ViewerView: View {
    @Bindable var store: StoreOf<ViewerFeature>

    var captureConfiguration = CaptureConfiguration()
    var actions = Actions()

    @State private var isShowingStorageManagement = false

    var body: some View {
        NavigationSplitView {
            AppSidebarColumn(
                store: store,
                captureConfiguration: captureConfiguration,
                actions: actions
            )
            .navigationSplitViewColumnWidth(min: 180, ideal: 225, max: 400)
        } content: {
            SessionListColumn(
                store: store,
                settingsContext: selectedAppContext,
                actions: actions
            )
            .navigationSplitViewColumnWidth(min: 228, ideal: 275)
        } detail: {
            DetailPaneView(store: store)
                .navigationSplitViewColumnWidth(min: 300, ideal: 500)
        }
        .navigationTitle("Elapse Recorder")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    store.send(.storageManagementPresented)
                    isShowingStorageManagement = true
                } label: {
                    Label("Manage Storage", systemSymbol: .externaldrive)
                }
                .help("Manage storage")
                .disabled(store.isExporting || store.storageOperation != nil)
            }
        }
        .sheet(isPresented: $isShowingStorageManagement) {
            StorageManagementView(store: store)
        }
        .alert(Text(store.errorMessage ?? ""), isPresented: Binding(
            get: { store.errorMessage != nil && !isShowingStorageManagement },
            set: { if !$0 { store.send(.errorDismissed) } }
        )) {}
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

        return CaptureSettingsView.Context(
            app: selectedApp,
            whitelistConfig: captureConfiguration.whitelistConfigs
                .first { $0.bundleIdentifier == selectedApp.bundleIdentifier },
            isRunning: captureConfiguration.runningApplicationBundleIdentifiers.contains(selectedApp.bundleIdentifier),
            isCapturing: captureConfiguration.hasSession(for: selectedApp.bundleIdentifier)
        )
    }
}

extension ViewerView {
    struct CaptureConfiguration {
        var whitelistConfigs: [WhitelistedAppConfig] = []
        var defaultCaptureInterval: TimeInterval = 5
        var activeCaptureBundleIdentifiers: Set<String> = []
        var runningApplicationBundleIdentifiers: Set<String> = []
        var unavailableReasonsByBundleIdentifier: [String: CaptureUnavailableReason] = [:]
        var pausedBundleIdentifiers: Set<String> = []

        func hasSession(for bundleIdentifier: String) -> Bool {
            activeCaptureBundleIdentifiers.contains(bundleIdentifier) || pausedBundleIdentifiers.contains(bundleIdentifier)
        }
    }

    enum CaptureCommand: Equatable {
        case pauseAuto, resumeAuto, startCapture, stopCapture

        init(config: WhitelistedAppConfig, isCapturing: Bool) {
            self = switch config.captureMode {
            case .auto: config.isEnabled ? .pauseAuto : .resumeAuto
            case .manual: isCapturing ? .stopCapture : .startCapture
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
        var whitelistApps: ([WhitelistedAppConfig]) -> Void = { _ in }
        var setCaptureState: (AppCaptureSummary, Bool) -> Void = { _, _ in }
        var setCaptureInterval: (AppCaptureSummary, TimeInterval) -> Void = { _, _ in }
        var setCaptureMode: (AppCaptureSummary, CaptureMode) -> Void = { _, _ in }
        var startCapture: (AppCaptureSummary) -> Void = { _ in }
        var stopCapture: (AppCaptureSummary) -> Void = { _ in }
        var removeFromWhitelist: (AppCaptureSummary) -> Void = { _ in }
        var addToWhitelist: (AppCaptureSummary) -> Void = { _ in }
        var deleteAllCaptures: (AppCaptureSummary) -> Void = { _ in }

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
    ViewerView(store: .init(initialState: ViewerFeature.State()) {
        ViewerFeature()
    })
    .frame(width: 1080, height: 720)
}
