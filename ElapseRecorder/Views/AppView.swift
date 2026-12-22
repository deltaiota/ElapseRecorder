import ComposableArchitecture
import Foundation
import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

struct AppView: View {
    let store: StoreOf<AppFeature>
    @Binding var showsDetail: Bool
    @Environment(\.luminareTitleBarHeight) private var titleBarHeight
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @State private var isShowingRecordingPermissionHint = false
    @State private var isShowingStorageManagement = false
    @State private var isShowingApplicationSelection = false

    var body: some View {
        let viewer = store.scope(state: \.viewer, action: \.viewer)
        let configuration = viewerCaptureConfiguration
        let actions = viewerActions
        LuminareDividedStack {
            VStack(spacing: 0) {
                statusBar
                AppSidebarColumn(store: viewer, captureConfiguration: configuration, actions: actions)
                VStack(spacing: 8) {
                    storageActions
                    moreApps
                }
                .padding(12)
            }
            .frame(width: 230)
            .luminareBackground()

            ViewerView(store: viewer, showsDetail: $showsDetail, captureConfiguration: configuration, actions: actions)
        }
        .disabled(isShowingStorageManagement || isShowingApplicationSelection || viewer.exportStatus != nil)
        .luminareModal(isPresented: $isShowingStorageManagement) {
            StorageManagementView(store: viewer, isPresented: $isShowingStorageManagement)
        }
        .luminareModal(isPresented: $isShowingApplicationSelection) {
            ApplicationSelectionSheet(source: .whitelist(
                excluding: Set(store.whitelistConfigs.map(\.bundleIdentifier)),
                defaultInterval: store.draftIntervalSeconds,
                add: { store.send(.addWhitelistConfigsButtonTapped($0)) }
            ), isPresented: $isShowingApplicationSelection)
        }
        .alert(Text(viewer.errorMessage ?? ""), isPresented: Binding(
            get: { viewer.errorMessage != nil && !isShowingStorageManagement && !isShowingApplicationSelection },
            set: { if !$0 { viewer.send(.errorDismissed) } }
        )) {}
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Spacer()
            if store.captureEngine.permissionStatus != .authorized {
                Button {
                    if store.captureEngine.permissionStatus == .denied {
                        isShowingRecordingPermissionHint = true
                    } else {
                        store.send(.requestCapturePermissionButtonTapped)
                    }
                } label: {
                    Image(systemSymbol: .exclamationmarkTriangleFill)
                        .foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Request Screen Recording Permission")
                .help("Request Screen Recording Permission")
                .luminarePopover(isPresented: $isShowingRecordingPermissionHint) {
                    recordingPermissionHint()
                }
            }

            LuminareToolTip(arrowEdge: .bottom, trigger: voiceOverEnabled ? .click : .hover) {
                diagnosticsPopover()
            } label: {
                Image(systemSymbol: .stethoscope)
                    .font(.title3)
                    .frame(width: 24, height: 24)
                    .accessibilityLabel(diagnosticsButtonTitle)
            }
        }
        .padding(.trailing, 16)
        .frame(height: titleBarHeight)
    }

    private var storageActions: some View {
        LuminareButtonRow {
            Button("Manage Storage", systemSymbol: .externaldrive) {
                store.send(.viewer(.storageManagementPresented))
                isShowingStorageManagement = true
            }
            .disabled(store.viewer.isExporting || store.viewer.storageOperation != nil)
            Button("Reveal Captures", systemSymbol: .folder) {
                store.send(.revealCaptureRootButtonTapped)
            }
            .labelStyle(.iconOnly)
            .luminareContentSize(aspectRatio: 1, contentMode: .fit, hasFixedHeight: true)
            .help("Reveal Captures")
        }
        .luminareContentSize(hasFixedHeight: true)
    }

    private var moreApps: some View {
        let button = Button {
            isShowingApplicationSelection = true
        } label: {
            Label("More Apps…", systemSymbol: .plusApp)
                .frame(maxWidth: .infinity)
        }
        return Group {
            if #available(macOS 26.0, *) {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.luminare(tinted: true))
                    .luminareContentSize(hasFixedHeight: true)
            }
        }
        .controlSize(.extraLarge)
    }

    private func recordingPermissionHint() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Screen Recording Permission Required")
            } icon: {
                Image(systemSymbol: .recordCircle)
                    .foregroundStyle(.red)
            }
            .font(.headline)

            Text("Allow Elapse Recorder in Privacy & Security → Screen & System Audio Recording, then reopen the app if prompted.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Check Again") { store.send(.requestCapturePermissionButtonTapped) }
                Spacer()
                Button("Open System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(width: Self.recordingPermissionHintWidth, alignment: .leading)
    }

    private func diagnosticsPopover() -> some View {
        let sessions = activeCaptureSessions
        let recent = store.captureEngine.recentDiagnostics
        let permission = store.captureEngine.permissionStatus
        let content = VStack(alignment: .leading, spacing: 12) {
            Text("Diagnostics").font(.headline)

            VStack(alignment: .leading, spacing: 7) {
                LabeledContent("Screen Recording") {
                    Label(permissionStatusText, systemSymbol: permission == .authorized ? .checkmarkCircleFill : .exclamationmarkCircle)
                        .foregroundStyle(permission == .authorized ? Color.green : .orange)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                diagnosticCount("Whitelist", store.whitelistConfigs.count)
                diagnosticCount("Running Apps", store.captureEngine.runningApplications.count)
                if store.captureEngine.schedulerDeadlineMissCount > 0 {
                    diagnosticCount("Missed Captures", store.captureEngine.schedulerDeadlineMissCount)
                }
                if let event = store.captureEngine.lastWorkspaceEvent {
                    Text(workspaceEventSummary(event))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()
            diagnosticCount("Active Sessions", sessions.count)
                .font(.headline)
            ForEach(sessions, id: \.session.id) { active in
                diagnosticSession(active)
            }

            if !recent.isEmpty || store.whitelistError != nil || store.captureRootError != nil || store.captureEngine.storageDegradation != nil {
                Divider()
                Text("Recent Diagnostics").font(.headline)
                VStack(alignment: .leading, spacing: 8) {
                    if let issue = store.captureEngine.storageDegradation {
                        diagnosticMessage(issue == .maintenanceInProgress
                            ? Text("Capture paused for storage maintenance.")
                            : Text("Capture paused because storage is unavailable."))
                    }
                    if let error = store.whitelistError {
                        diagnosticMessage(Text("Whitelist: \(error)"))
                    }
                    if let error = store.captureRootError {
                        diagnosticMessage(Text("Capture folder: \(error)"))
                    }
                    forEachDiagnostic(recent)
                }
                .font(.callout)
            }
        }
        .multilineTextAlignment(.leading)
        .textSelection(.enabled)

        return ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(width: 324)
        .frame(maxHeight: 480)
    }

    private func diagnosticCount(_ title: LocalizedStringKey, _ count: Int) -> some View {
        LabeledContent(title) {
            Text(count, format: .number)
                .monospacedDigit()
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func diagnosticSession(_ active: CaptureEngineFeature.State.ActiveSession) -> some View {
        let sessionID = String(active.session.id.uuidString.prefix(8))
        let app = active.application
        return HStack(spacing: 9) {
            AppIconView(icon: InstalledAppIdentity(bundleIdentifier: app.bundleIdentifier, recordedName: app.displayName).icon)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(active.config.displayName).fontWeight(.medium)
                Text("PID \(String(app.processIdentifier)) · Session \(sessionID)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                if active.captureUnavailableReason != nil {
                    Text("Window unavailable").foregroundStyle(.orange)
                } else if active.isCaptureInFlight {
                    Text("Capturing").foregroundStyle(.red)
                } else {
                    Text("Waiting")
                }
                Text("Every \(Int(active.config.captureInterval))s")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .fixedSize()
        }
    }

    private func forEachDiagnostic(_ recent: [CaptureDiagnostic]) -> some View {
        ForEach(recent.indices.reversed(), id: \.self) { index in
            let diagnostic = recent[index]
            if case .closedStaleSessions = diagnostic {
                diagnosticMessage(diagnosticText(diagnostic), informational: true)
            } else {
                diagnosticMessage(diagnosticText(diagnostic))
            }
        }
    }

    private func diagnosticMessage(_ message: Text, informational: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemSymbol: informational ? .infoCircle : .exclamationmarkTriangle)
                .foregroundStyle(informational ? Color.secondary : .orange)
            message.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func diagnosticText(_ diagnostic: CaptureDiagnostic) -> Text {
        switch diagnostic {
        case let .failure(message):
            Text(message)
        case .appNotRunning, .closedStaleSessions, .permissionRequired:
            Text(diagnostic.resource ?? "")
        }
    }

    private var activeCaptureSessions: [CaptureEngineFeature.State.ActiveSession] {
        store.captureEngine.activeSessions.values
            .filter { $0.pauseReason == nil }
            .sorted { $0.config.displayName < $1.config.displayName }
    }

    private var viewerCaptureConfiguration: ViewerView.CaptureConfiguration {
        ViewerView.CaptureConfiguration(
            whitelistConfigs: store.whitelistConfigs,
            activeCaptureBundleIdentifiers: Set(
                store.captureEngine.activeSessions.compactMap { bundleIdentifier, session in
                    session.pauseReason == nil ? bundleIdentifier : nil
                }
            ),
            runningApplicationBundleIdentifiers: Set(store.captureEngine.runningApplications.keys),
            unavailableReasonsByBundleIdentifier: store.captureEngine.activeSessions.compactMapValues(\.captureUnavailableReason),
            pausedBundleIdentifiers: Set(store.captureEngine.activeSessions.compactMap { $1.pauseReason == nil ? nil : $0 })
        )
    }

    private var viewerActions: ViewerView.Actions {
        ViewerView.Actions(
            refresh: {
                store.send(.refreshViewerButtonTapped)
                store.send(.refreshRunningApplicationsButtonTapped)
            },
            setCaptureState: { app, isEnabled in
                store.send(.whitelistEnabledChanged(app.bundleIdentifier, isEnabled))
            },
            setCaptureInterval: { app, interval in
                store.send(.whitelistIntervalChanged(app.bundleIdentifier, interval))
            },
            setCaptureMode: { app, captureMode in
                store.send(.whitelistCaptureModeChanged(app.bundleIdentifier, captureMode))
            },
            startCapture: { app in
                store.send(.captureEngine(.captureStart(app.bundleIdentifier)))
            },
            stopCapture: { app in
                store.send(.captureEngine(.captureStop(app.bundleIdentifier)))
            },
            removeFromWhitelist: { app in
                store.send(.removeViewerAppFromWhitelistButtonTapped(app))
            },
            addToWhitelist: { app in
                store.send(.addViewerAppToWhitelistButtonTapped(app))
            },
            deleteAllCaptures: { app in
                store.send(.deleteViewerAppButtonTapped(app))
            }
        )
    }

    private var diagnosticsButtonTitle: String {
        store.captureEngine.recentDiagnostics.isEmpty
            ? String(localized: "Diagnostics")
            : String(localized: "Diagnostics \(store.captureEngine.recentDiagnostics.count)")
    }

    private var permissionStatusText: String {
        switch store.captureEngine.permissionStatus {
        case .authorized:
            String(localized: "Authorized")
        case .notDetermined:
            String(localized: "Not determined")
        case .denied:
            String(localized: "Denied")
        }
    }

    private func workspaceEventSummary(_ event: WorkspaceEvent) -> String {
        switch event {
        case let .launched(application):
            #tk("Last event: launched \(application.displayName)")
        case let .terminated(application):
            #tk("Last event: quit \(application.displayName)")
        case let .activated(application):
            #tk("Last event: activated \(application.displayName)")
        }
    }

    private static let recordingPermissionHintWidth: CGFloat = 300
}

#Preview {
    LuminareView {
        AppView(store: .init(initialState: AppFeature.State()) {
            AppFeature()
        }, showsDetail: .constant(false))
    }
    .frame(width: 580, height: 660)
}
