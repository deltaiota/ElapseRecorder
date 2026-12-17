import ComposableArchitecture
import Foundation
import IssueReporting
import SFSafeSymbols
import SwiftUI
import TranslateKit

struct AppView: View {
    @Bindable var store: StoreOf<AppFeature>
    @State private var isShowingDiagnosticsPopover = false
    @State private var isShowingRecordingPermissionHint = false
    @State private var refreshButtonAnimationTrigger: Int = 0

    var body: some View {
        let configuration = viewerCaptureConfiguration
        ViewerView(
            store: store.scope(
                state: \.viewer,
                action: \.viewer
            ),
            captureConfiguration: configuration,
            actions: viewerActions
        )
        .navigationSubtitle(String(localized: "Capturing \(configuration.activeCaptureBundleIdentifiers.count) Apps"))
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                screenRecordingStatus()
            }

            ToolbarItemGroup(placement: .primaryAction) {
                diagnosticsPopoverButton()
                refreshButton()
                revealCapturesButton()
            }
        }
        .onAppear {
            updateRecordingPermissionHint(for: store.captureEngine.permissionStatus)
        }
        .onChange(of: store.captureEngine.permissionStatus) { _, permissionStatus in
            updateRecordingPermissionHint(for: permissionStatus)
        }
    }

    private func screenRecordingStatus() -> some View {
        Button {
            store.send(.requestCapturePermissionButtonTapped)
        } label: {
            HStack(spacing: -8) {
                Image(systemSymbol: .recordCircle)
                    .foregroundStyle(.red)
                    .zIndex(-1)

                Group {
                    switch store.captureEngine.permissionStatus {
                    case .authorized:
                        Label("Screen Recording Ready", systemSymbol: .checkmarkSealFill)
                            .foregroundStyle(.green)

                    case .notDetermined:
                        Label("Request Screen Recording Permission", systemSymbol: .questionmarkCircleFill)
                            .foregroundStyle(.yellow)

                    case .denied:
                        Label("Request Screen Recording Permission", systemSymbol: .exclamationmarkTriangleFill)
                            .foregroundStyle(.red)
                    }
                }
            }
        }
        .background(.selection.secondary, in: .buttonBorder)
        .popover(isPresented: $isShowingRecordingPermissionHint, arrowEdge: .bottom) {
            recordingPermissionHint()
        }
        .disabled(store.captureEngine.permissionStatus == .authorized)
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

            Text("Screen Recording permission needs to be granted before capturing app windows.")
                .foregroundStyle(.secondary)

            if store.captureEngine.permissionStatus == .denied {
                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Text("If granting permission failed, open System Settings > Privacy & Security > Screen & System Audio Recording (click to open), remove Elapse Recorder and add it back, then reopen the app.")
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                store.send(.requestCapturePermissionButtonTapped)
            } label: {
                Label("Grant Permission", systemSymbol: .checkmarkSealFill)
            }
            .controlSize(.large)
        }
        .padding(12)
        .frame(width: Self.recordingPermissionHintWidth, alignment: .leading)
    }

    private func diagnosticsPopoverButton() -> some View {
        Button {
            isShowingDiagnosticsPopover.toggle()
        } label: {
            Label(diagnosticsButtonTitle, systemSymbol: .stethoscope)
        }
        .popover(isPresented: $isShowingDiagnosticsPopover, arrowEdge: .bottom) {
            diagnosticsPopover()
        }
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
        .padding(16)
        .textSelection(.enabled)

        return ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .frame(width: 356)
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

    private func refreshButton() -> some View {
        Button("Refresh", systemSymbol: .arrowCounterclockwise) {
            store.send(.refreshViewerButtonTapped)
            store.send(.refreshRunningApplicationsButtonTapped)
            refreshButtonAnimationTrigger += 1
        }
        .symbolEffect(.rotate, options: .speed(8), value: refreshButtonAnimationTrigger)
    }

    private func revealCapturesButton() -> some View {
        Button {
            store.send(.revealCaptureRootButtonTapped)
        } label: {
            Label("Reveal Captures", systemSymbol: .folder)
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
            defaultCaptureInterval: store.draftIntervalSeconds,
            activeCaptureBundleIdentifiers: Set(
                store.captureEngine.activeSessions.compactMap { bundleIdentifier, session in
                    session.pauseReason == nil ? bundleIdentifier : nil
                }
            ),
            runningApplicationBundleIdentifiers: Set(store.captureEngine.runningApplications.keys),
            unavailableReasonsByBundleIdentifier: store.captureEngine.activeSessions.compactMapValues(\.captureUnavailableReason)
        )
    }

    private var viewerActions: ViewerView.Actions {
        ViewerView.Actions(
            whitelistApps: { configs in
                store.send(.addWhitelistConfigsButtonTapped(configs))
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

    private func updateRecordingPermissionHint(for permissionStatus: CapturePermissionStatus) {
        // Only auto-present the hint when permission is explicitly denied (the case that
        // needs a trip to System Settings). The initial startup status is `.notDetermined`
        // and resolves asynchronously to `.authorized`; treating that transient state as
        // "show the hint" made the popover flash for a tick on every launch. `.notDetermined`
        // is still surfaced by the always-visible toolbar button.
        isShowingRecordingPermissionHint = permissionStatus == .denied
    }

    private static let recordingPermissionHintWidth: CGFloat = 300
}

#Preview {
    AppView(store: .init(initialState: AppFeature.State()) {
        AppFeature()
    })
    .frame(width: 1080, height: 720)
}
