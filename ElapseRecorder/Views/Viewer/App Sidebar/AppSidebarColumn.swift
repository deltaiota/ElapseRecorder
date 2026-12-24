import ComposableArchitecture
import Luminare
import SFSafeSymbols
import SwiftUI

/// Whitelisted and historical apps with per-app capture actions.
struct AppSidebarColumn: View {
    let store: StoreOf<ViewerFeature>
    var captureConfiguration: ViewerView.CaptureConfiguration
    var actions: ViewerView.Actions

    @State private var appPendingDeletion: AppCaptureSummary?
    @FocusState private var focusedGroup: String?

    var body: some View {
        let (whitelisted, history) = appRows
        LuminareSidebar {
            if !whitelisted.isEmpty {
                appSection("Whitelist", items: whitelisted)
            }
            if !history.isEmpty {
                appSection("History", items: history)
            }
        }
        .luminareSidebarOverflow(10)
        .libraryFocus(.apps, focused: focusedGroup != nil) {
            let preferHistory = history.contains { $0.id == store.selectedBundleIdentifier }
            focusedGroup = (preferHistory ? history.first : whitelisted.first ?? history.first)?.id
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
                store.send(.storageRequested(.deleteApp(app.id)))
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

    private func appSection(_ title: LocalizedStringKey, items: [AppSidebarRow.Model]) -> some View {
        LuminareSection(title) {
            LibraryList(items: items, selection: store.selectedBundleIdentifier) { selected in
                if selected?.id != store.selectedBundleIdentifier { store.send(.appSelected(selected?.id)) }
            } row: { context in
                appRow(context)
            }
            .focused($focusedGroup, equals: items[0].id)
            // The sidebar's fade margins are not rows in either child list.
            .luminareContentMargins(0)
            .luminareListFixedHeight(until: .infinity)
        }
    }

    private func appRow(_ context: AppSidebarRow.Model) -> some View {
        AppSidebarRow(model: context)
            .padding(.horizontal, 9)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                swipeButton(Text("Delete All Captures"), symbol: .trash, role: .destructive) {
                    appPendingDeletion = context.app
                }
                .disabled(store.isMediaBusy)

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
                .disabled(store.isMediaBusy)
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

    private var appRows: (whitelisted: [AppSidebarRow.Model], history: [AppSidebarRow.Model]) {
        var captures = Dictionary(store.apps.lazy.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var whitelisted = captureConfiguration.whitelistConfigs.map { config in
            let app = captures.removeValue(forKey: config.id) ?? AppCaptureSummary(
                bundleIdentifier: config.id, displayName: config.displayName,
                sessionCount: 0, screenshotCount: 0, lastCapturedAt: nil
            )
            return rowModel(app, config: config)
        }
        var history = captures.values.map { rowModel($0, config: nil) }
        whitelisted.sort(by: orderedByName)
        history.sort(by: orderedByName)
        return (whitelisted, history)
    }

    private func rowModel(_ app: AppCaptureSummary, config: WhitelistedAppConfig?) -> AppSidebarRow.Model {
        let status = captureConfiguration.recordingStatus(
            bundleIdentifier: app.id,
            config: config
        )
        return AppSidebarRow.Model(
            app: app,
            identity: InstalledAppIdentity(app: app),
            command: config.map {
                ViewerView.CaptureCommand(config: $0, hasLiveSession: status.hasLiveSession)
            },
            isRunning: captureConfiguration.runningApplications[app.id] != nil,
            recordingStatus: status
        )
    }

    private func orderedByName(_ lhs: AppSidebarRow.Model, _ rhs: AppSidebarRow.Model) -> Bool {
        let comparison = lhs.identity.localizedName.localizedStandardCompare(rhs.identity.localizedName)
        return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
    }
}

#Preview {
    let app = RunningApplication(bundleIdentifier: "com.apple.TextEdit", displayName: "TextEdit", processIdentifier: 1)
    let config = WhitelistedAppConfig(bundleIdentifier: app.id, displayName: app.displayName, captureInterval: 5, isEnabled: true)
    let session = RecordingSessionSnapshot(
        handle: .init(sessionID: UUID(), bundleIdentifier: app.id, processIdentifier: app.processIdentifier, generation: 1),
        application: app, config: config, isCaptureInFlight: false, captureUnavailableReason: nil, pauseReason: nil
    )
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
            whitelistConfigs: [config],
            runningApplications: [app.id: app],
            activeSessions: [app.id: session]
        ),
        actions: ViewerView.Actions()
    )
    .frame(width: 260, height: 500)
}
