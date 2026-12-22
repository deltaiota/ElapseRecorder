import ComposableArchitecture
import Luminare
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
        let (whitelisted, stale) = appRows
        List(selection: $store.selectedBundleIdentifier.sending(\.appSelected)) {
            if !whitelisted.isEmpty {
                Section("Whitelist") {
                    ForEach(whitelisted, content: appRow)
                }
            }

            if !stale.isEmpty {
                Section("Stale") {
                    ForEach(stale, content: appRow)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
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
                    button.buttonStyle(.luminare(tinted: true))
                        .luminareContentSize(hasFixedHeight: true)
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
            .buttonStyle(.automatic)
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

    private func appRow(_ context: AppSidebarRow.Model) -> some View {
        AppSidebarRow(model: context)
            .tag(context.id)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                swipeButton(Text("Delete All Captures"), symbol: .trash, role: .destructive) {
                    appPendingDeletion = context.app
                }
                .disabled(store.isExporting || store.storageOperation != nil)

                if let action = context.command {
                    swipeButton(Text(action.title), symbol: action.systemSymbol) {
                        actions.perform(action, for: context.app)
                    }
                    .disabled(action == .startCapture && !context.isRunning)
                    .tint(action.tint)

                    swipeButton(Text("Remove \(context.app.displayName) from Whitelist"), symbol: .minusCircle) {
                        actions.removeFromWhitelist(context.app)
                    }
                    .tint(.gray)
                } else {
                    swipeButton(Text("Add \(context.app.displayName) to Whitelist"), symbol: .plusCircleFill) {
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

    private func swipeButton(
        _ title: Text, symbol: SFSymbol, role: ButtonRole? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: action) {
            Image(systemSymbol: symbol)
        }
        .accessibilityLabel(title)
        .help(title)
    }

    private var whitelistedBundleIdentifiers: Set<String> {
        Set(captureConfiguration.whitelistConfigs.map(\.bundleIdentifier))
    }

    private var appRows: (whitelisted: [AppSidebarRow.Model], stale: [AppSidebarRow.Model]) {
        var captures = Dictionary(store.apps.lazy.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var whitelisted = captureConfiguration.whitelistConfigs.map { config in
            let app = captures.removeValue(forKey: config.id) ?? AppCaptureSummary(
                bundleIdentifier: config.id, displayName: config.displayName,
                sessionCount: 0, screenshotCount: 0, lastCapturedAt: nil
            )
            return rowModel(app, config: config)
        }
        var stale = captures.values.map { rowModel($0, config: nil) }
        whitelisted.sort(by: orderedByName)
        stale.sort(by: orderedByName)
        return (whitelisted, stale)
    }

    private func rowModel(_ app: AppCaptureSummary, config: WhitelistedAppConfig?) -> AppSidebarRow.Model {
        AppSidebarRow.Model(
            app: app,
            identity: InstalledAppIdentity(app: app),
            command: config.map { ViewerView.CaptureCommand(config: $0, isCapturing: captureConfiguration.hasSession(for: app.id)) },
            isRunning: captureConfiguration.runningApplicationBundleIdentifiers.contains(app.id),
            isCapturing: captureConfiguration.activeCaptureBundleIdentifiers.contains(app.id),
            unavailableReason: captureConfiguration.unavailableReasonsByBundleIdentifier[app.id]
        )
    }

    private func orderedByName(_ lhs: AppSidebarRow.Model, _ rhs: AppSidebarRow.Model) -> Bool {
        let comparison = lhs.identity.localizedName.localizedStandardCompare(rhs.identity.localizedName)
        return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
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
