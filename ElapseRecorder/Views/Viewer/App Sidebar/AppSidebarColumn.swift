import ComposableArchitecture
import SFSafeSymbols
import SwiftUI

/// Sidebar column: whitelisted and stale apps with per-app capture actions, plus the
/// "More Apps…" picker sheet.
struct AppSidebarColumn: View {
    @Bindable var store: StoreOf<ViewerFeature>
    var captureConfiguration: ViewerView.CaptureConfiguration
    var actions: ViewerView.Actions

    @State private var isShowingApplicationSelection = false
    @State private var appPendingDeletion: AppCaptureSummary?

    var body: some View {
        List(selection: $store.selectedBundleIdentifier.sending(\.appSelected)) {
            if !whitelistedApps.isEmpty {
                Section("Whitelist") {
                    ForEach(whitelistedApps) { app in
                        appRow(app, whitelistConfig: whitelistConfig(for: app.bundleIdentifier))
                    }
                }
            }

            if !staleApps.isEmpty {
                Section("Stale") {
                    ForEach(staleApps) { app in
                        appRow(app, whitelistConfig: nil)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            let button = Button {
                isShowingApplicationSelection = true
            } label: {
                Label("More Apps…", systemSymbol: .plusApp)
                    .frame(maxWidth: .infinity)
            }
            Group {
                if #available(macOS 26.0, *) {
                    button.buttonStyle(.glassProminent)
                } else {
                    button.buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.extraLarge)
            .padding(12)
        }
        .sheet(isPresented: $isShowingApplicationSelection) {
            ApplicationSelectionSheet(source: .whitelist(
                excluding: whitelistedBundleIdentifiers,
                defaultInterval: captureConfiguration.defaultCaptureInterval,
                add: actions.whitelistApps
            ))
        }
        .confirmationDialog(
            Text("Delete All Captures"),
            isPresented: Binding(
                get: { appPendingDeletion != nil },
                set: { if !$0 { appPendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: appPendingDeletion
        ) { app in
            Button("Delete", role: .destructive) {
                actions.deleteAllCaptures(app)
                appPendingDeletion = nil
            }
            Button("Cancel", role: .cancel) { appPendingDeletion = nil }
        } message: { app in
            if whitelistedBundleIdentifiers.contains(app.id) {
                Text("This removes \(app.displayName) from the whitelist and permanently deletes all its sessions and screenshots.")
            } else {
                Text("This permanently deletes every session and screenshot captured for \(app.displayName).")
            }
        }
    }

    @ViewBuilder
    private func appRow(
        _ app: AppCaptureSummary,
        whitelistConfig: WhitelistedAppConfig?
    ) -> some View {
        let context = appRowContext(app, whitelistConfig: whitelistConfig)

        AppSidebarRow(
            model: .init(
                app: context.app,
                whitelistConfig: context.whitelistConfig,
                isRunning: context.isRunning,
                isCapturing: context.isCapturing,
                isPaused: captureConfiguration.pausedBundleIdentifiers.contains(context.app.id),
                unavailableReason: context.unavailableReason
            ),
            actions: .init(
                setAutoCaptureEnabled: { isEnabled in
                    actions.setCaptureState(context.app, isEnabled)
                },
                startCapture: {
                    actions.startCapture(context.app)
                },
                stopCapture: {
                    actions.stopCapture(context.app)
                }
            )
        )
        .tag(context.app.bundleIdentifier)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                appPendingDeletion = context.app
            } label: {
                Label("Delete All Captures", systemSymbol: .trash)
            }
            .disabled(store.isExporting || store.storageOperation != nil)

            if let action = context.command {
                Button(action.title, systemSymbol: action.systemSymbol) {
                    actions.perform(action, for: context.app)
                }
                .disabled(action == .startCapture && !context.isRunning)
                .tint(action.tint)

                Button("Remove \(context.app.displayName) from Whitelist", systemSymbol: .minusCircle) {
                    actions.removeFromWhitelist(context.app)
                }
                .tint(.gray)
            } else {
                Button("Add \(context.app.displayName) to Whitelist", systemSymbol: .plusCircleFill) {
                    actions.addToWhitelist(context.app)
                }
                .tint(.green)
            }
        }
        .contextMenu {
            if let action = context.command {
                Button(action.title, systemSymbol: action.systemSymbol) {
                    actions.perform(action, for: context.app)
                }
                .disabled(action == .startCapture && !context.isRunning)

                Button("Remove \(context.app.displayName) from Whitelist", systemSymbol: .minusCircle) {
                    actions.removeFromWhitelist(context.app)
                }
            } else {
                Button("Add \(context.app.displayName) to Whitelist", systemSymbol: .plusCircle) {
                    actions.addToWhitelist(context.app)
                }
            }

            Divider()

            Button(role: .destructive) {
                appPendingDeletion = context.app
            } label: {
                Label("Delete All Captures", systemSymbol: .trash)
            }
            .disabled(store.isExporting || store.storageOperation != nil)
        }
    }

    private func appRowContext(
        _ app: AppCaptureSummary,
        whitelistConfig: WhitelistedAppConfig?
    ) -> AppRowContext {
        AppRowContext(
            app: app,
            whitelistConfig: whitelistConfig,
            isRunning: captureConfiguration.runningApplicationBundleIdentifiers.contains(app.bundleIdentifier),
            isCapturing: captureConfiguration.hasSession(for: app.bundleIdentifier),
            unavailableReason: captureConfiguration.unavailableReasonsByBundleIdentifier[app.bundleIdentifier]
        )
    }

    // MARK: Derived app lists

    private var whitelistedApps: [AppCaptureSummary] {
        let capturedAppsByBundleIdentifier = Dictionary(
            store.apps.map { ($0.bundleIdentifier, $0) },
            uniquingKeysWith: { _, latest in latest }
        )

        return sortedApps(captureConfiguration.whitelistConfigs.map { config in
            capturedAppsByBundleIdentifier[config.bundleIdentifier]
                ?? AppCaptureSummary(
                    bundleIdentifier: config.bundleIdentifier,
                    displayName: config.displayName,
                    sessionCount: 0,
                    screenshotCount: 0,
                    lastCapturedAt: nil
                )
        })
    }

    private var staleApps: [AppCaptureSummary] {
        sortedApps(
            store.apps.filter { !whitelistedBundleIdentifiers.contains($0.bundleIdentifier) }
        )
    }

    private var whitelistedBundleIdentifiers: Set<String> {
        Set(captureConfiguration.whitelistConfigs.map(\.bundleIdentifier))
    }

    private func whitelistConfig(for bundleIdentifier: String) -> WhitelistedAppConfig? {
        captureConfiguration.whitelistConfigs.first { $0.bundleIdentifier == bundleIdentifier }
    }

    private func sortedApps(_ apps: [AppCaptureSummary]) -> [AppCaptureSummary] {
        apps.sorted { lhs, rhs in
            let lhsName = InstalledAppIdentity(app: lhs).localizedName
            let rhsName = InstalledAppIdentity(app: rhs).localizedName
            let comparison = lhsName.localizedStandardCompare(rhsName)
            if comparison == .orderedSame {
                return lhs.bundleIdentifier < rhs.bundleIdentifier
            }
            return comparison == .orderedAscending
        }
    }
}

extension AppSidebarColumn {
    private struct AppRowContext {
        var app: AppCaptureSummary
        var whitelistConfig: WhitelistedAppConfig?
        var isRunning: Bool
        var isCapturing: Bool
        var unavailableReason: CaptureUnavailableReason?

        var command: ViewerView.CaptureCommand? {
            whitelistConfig.map { ViewerView.CaptureCommand(config: $0, isCapturing: isCapturing) }
        }
    }
}

#Preview {
    AppSidebarColumn(
        store: Store(
            initialState: {
                var state = ViewerFeature.State()
                state.apps = [
                    AppCaptureSummary(bundleIdentifier: "com.apple.TextEdit", displayName: "TextEdit", sessionCount: 3, screenshotCount: 128, lastCapturedAt: .now),
                    AppCaptureSummary(bundleIdentifier: "com.apple.Safari", displayName: "Safari", sessionCount: 1, screenshotCount: 20, lastCapturedAt: .now),
                ]
                return state
            }()
        ) {
            ViewerFeature()
        },
        captureConfiguration: ViewerView.CaptureConfiguration(
            whitelistConfigs: [
                WhitelistedAppConfig(bundleIdentifier: "com.apple.TextEdit", displayName: "TextEdit", captureInterval: 5, isEnabled: true),
            ],
            defaultCaptureInterval: 5,
            activeCaptureBundleIdentifiers: ["com.apple.TextEdit"],
            runningApplicationBundleIdentifiers: ["com.apple.TextEdit"],
            unavailableReasonsByBundleIdentifier: [:]
        ),
        actions: ViewerView.Actions()
    )
    .frame(width: 260, height: 500)
}
