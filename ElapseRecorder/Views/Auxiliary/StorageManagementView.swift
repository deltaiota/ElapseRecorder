import AppKit
import ComposableArchitecture
import Defaults
import Luminare
import SFSafeSymbols
import SwiftUI
import UniformTypeIdentifiers

struct StorageManagementView: View {
    let store: StoreOf<ViewerFeature>
    @Binding private var isPresented: Bool
    @Environment(\.luminareSectionHorizontalPadding) private var sectionPadding
    @Default(.customCaptureRootPath) private var customCaptureRootPath
    @Default(.retentionMaxAgeEnabled) private var retentionAgeEnabled
    @Default(.retentionMaxAgeDays) private var retentionAgeDays
    @Default(.retentionMaxSizeEnabled) private var retentionSizeEnabled
    @Default(.retentionMaxSizeMegabytes) private var retentionSizeMegabytes
    @Default(.retentionMaxCountEnabled) private var retentionCountEnabled
    @Default(.retentionMaxScreenshotCount) private var retentionMaxCount

    @State private var cutoff = Date()
    @State private var selectedIDs: Set<String>
    @State private var isSelectingApps = false
    @State private var isConfirmingDeletion = false
    @State private var isConfirmingRetention = false
    @State private var isConfirmingSweep = false
    @State private var isChoosingFolder = false
    @State private var proposedFolder: URL?
    @State private var isConfirmingLocation = false

    init(store: StoreOf<ViewerFeature>, isPresented: Binding<Bool>) {
        self.store = store
        _isPresented = isPresented
        let available = Set(store.apps.map(\.id))
        _selectedIDs = State(initialValue: store.selectedBundleIdentifier.map { available.intersection([$0]) } ?? available)
    }

    var body: some View {
        VStack(spacing: 0) {
            LuminarePane {
                LuminareForm {
                    captureLocation
                    retention
                    integritySweep
                    bulkDeletion
                }
                .disabled(store.storage.operation != nil)
            } header: {
                summary
            }

            Divider()

            HStack(spacing: 12) {
                feedback
                Spacer(minLength: 0)
                Button { isPresented = false } label: {
                    Text("Done").padding(.horizontal, 18)
                }
                .buttonStyle(.luminare(tinted: true))
                .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                .keyboardShortcut(.defaultAction)
                .disabled(store.storage.operation != nil)
            }
            .luminareCornerRadius(8)
            .padding(16)
        }
        .frame(width: 560, height: 610)
        .disabled(isSelectingApps)
        .onExitCommand {
            if store.storage.operation == nil, !isSelectingApps { isPresented = false }
        }
        .onChange(of: store.apps.map(\.id)) { _, ids in selectedIDs.formIntersection(ids) }
        .luminareModal(isPresented: $isSelectingApps) {
            ApplicationSelectionSheet(source: .captures(store.apps, selection: $selectedIDs), isPresented: $isSelectingApps)
        }
    }

    private var summary: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text("Manage Storage")
                .font(.title2.weight(.semibold))
            Spacer(minLength: 0)
            metric("Total Size", store.apps.reduce(0) { $0 + $1.sizeBytes }.formatted(.byteCount(style: .file)))
            metric("Screenshots", store.apps.reduce(0) { $0 + $1.screenshotCount }.formatted())
            metric("Apps", store.apps.count.formatted())
        }
        .padding(.trailing, 8)
    }

    private func metric(_ title: LocalizedStringKey, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private var captureLocation: some View {
        let location = FileStoragePaths.captureRootURL(customPath: customCaptureRootPath)
        return LuminareSection("Capture Location") {
            LuminareButton("Choose…", label: {
                FolderPathControl(url: location) { folder in
                    if !NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder.path) {
                        store.send(.storage(.failed(String(localized: "Could not open \(folder.path) in Finder."))))
                    }
                }
                .accessibilityLabel("Capture Location")
                .frame(maxWidth: .infinity, alignment: .leading)
                .contextMenu {
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(location.path, forType: .string)
                    }
                }
                if !customCaptureRootPath.isEmpty {
                    Button("Reset to Default") { proposeLocation(nil) }
                        .buttonStyle(.borderless)
                        .fixedSize()
                }
            }, action: { isChoosingFolder = true })
                .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
                    switch result {
                    case let .success(url): proposeLocation(url)
                    case let .failure(error): store.send(.storage(.failed(error.localizedDescription)))
                    }
                }
                .fileDialogDefaultDirectory(location)
                .confirmationDialog("Move existing captures?", isPresented: $isConfirmingLocation, titleVisibility: .visible) {
                    Button("Move Existing Captures") { store.send(.storageRequested(.changeLocation(proposedFolder, moveExisting: true))) }
                    Button("New Captures Only") { store.send(.storageRequested(.changeLocation(proposedFolder, moveExisting: false))) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    let destination = proposedFolder?.path(percentEncoded: false) ?? String(localized: "Default (Application Support)")
                    Text("New captures will be saved in \(destination). Recording pauses while existing captures are moved.")
                }
        }
    }

    private func proposeLocation(_ url: URL?) {
        if store.apps.isEmpty, !store.isLoading {
            store.send(.storageRequested(.changeLocation(url, moveExisting: false)))
        } else {
            proposedFolder = url
            isConfirmingLocation = true
        }
    }

    private var retention: some View {
        LuminareSection("Retention") {
            LuminareButton("Apply Now", label: {
                description("After each session ends, remove the oldest completed sessions first to meet these limits.")
            }, action: { isConfirmingRetention = true })
                .disabled(!retentionAgeEnabled && !retentionSizeEnabled && !retentionCountEnabled)
                .confirmationDialog("Apply retention limits now?", isPresented: $isConfirmingRetention, titleVisibility: .visible) {
                    Button("Apply Now", role: .destructive) { store.send(.storageRequested(.enforceRetention)) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Completed sessions that exceed these limits will be permanently deleted.")
                }
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                limit("Maximum age", enabled: $retentionAgeEnabled, value: $retentionAgeDays, unit: retentionAgeDays == 1 ? "day" : "days", maximum: 3650)
                Divider()
                limit("Limit total size", enabled: $retentionSizeEnabled, value: $retentionSizeMegabytes, unit: "MB", maximum: Int.max / 1_000_000)
                Divider()
                limit("Limit screenshot count", enabled: $retentionCountEnabled, value: $retentionMaxCount, unit: retentionMaxCount == 1 ? "screenshot" : "screenshots", maximum: Int.max)
            }
        }
    }

    private func limit(
        _ label: LocalizedStringKey,
        enabled: Binding<Bool>,
        value: Binding<Int>,
        unit: LocalizedStringKey,
        maximum: Int
    ) -> some View {
        let bounded = Binding(get: { value.wrappedValue }, set: { value.wrappedValue = min(maximum, max(1, $0)) })
        return GridRow {
            Toggle(label, isOn: enabled)
                .toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, sectionPadding)
            HStack(spacing: 6) {
                LuminareTextField(label, value: Binding(bounded), format: .number)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .luminareRoundingBehavior(top: true, bottom: true)
                    .frame(width: 108)
                Stepper(label, value: bounded, in: 1 ... maximum)
                    .controlSize(.small)
            }
            .labelsHidden()
            .disabled(!enabled.wrappedValue)
            Text(unit)
                .foregroundStyle(.secondary)
                .padding(.trailing, sectionPadding)
        }
    }

    private var integritySweep: some View {
        LuminareSection("Integrity Sweep") {
            LuminareButton("Run…", label: {
                description("Remove missing captures from the library and delete unused capture files.")
            }, action: { isConfirmingSweep = true })
                .confirmationDialog("Run integrity sweep?", isPresented: $isConfirmingSweep, titleVisibility: .visible) {
                    Button("Run", role: .destructive) { store.send(.storageRequested(.integritySweep)) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Connect your capture drives first. Removed files and library records can’t be restored.")
                }
        }
    }

    private func description(_ detail: LocalizedStringKey) -> some View {
        Text(detail)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bulkDeletion: some View {
        LuminareSection("Delete Old Captures") {
            LuminareButton("Select Apps…", label: {
                deletionScope
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                DatePicker("Sessions started before", selection: $cutoff, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .fixedSize()
            }, action: { isSelectingApps = true })
                .disabled(store.apps.isEmpty)

            Button(role: .destructive) { isConfirmingDeletion = true } label: {
                Label("Delete…", systemSymbol: .trash)
            }
            .luminareContentSize(hasFixedHeight: true)
            .luminareRoundingBehavior(bottom: true)
            .disabled(selectedIDs.isEmpty)
            .confirmationDialog(
                Text("Delete Captures Before \(cutoff.formatted(date: .abbreviated, time: .omitted))"),
                isPresented: $isConfirmingDeletion, titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    store.send(.storageRequested(.bulkDelete(before: Calendar.current.startOfDay(for: cutoff), bundleIdentifiers: selectedIDs)))
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Permanently delete completed sessions and their captures for \(selectedNames)?")
            }
        }
    }

    @ViewBuilder
    private var deletionScope: some View {
        if selectedIDs.count == 1, let app = store.apps.first(where: { selectedIDs.contains($0.id) }) {
            let identity = InstalledAppIdentity(app: app)
            Label {
                Text(identity.localizedName)
            } icon: {
                AppIconView(icon: identity.icon).frame(width: 22, height: 22)
            }
            .help(identity.localizedName)
        } else {
            Label(scopeTitle, systemSymbol: selectedIDs.isEmpty ? .appDashed : .squareGrid2x2)
                .help(selectedNames)
        }
    }

    private var selectedNames: String {
        guard !selectedIDs.isEmpty, selectedIDs.count <= 5 else { return scopeTitle }
        let apps = store.apps.filter { selectedIDs.contains($0.id) }
        return apps.map { InstalledAppIdentity(app: $0).localizedName }.formatted(.list(type: .and))
    }

    private var scopeTitle: String {
        if selectedIDs.isEmpty { return String(localized: "No apps selected") }
        if selectedIDs.count == store.apps.count { return String(localized: "All Apps") }
        return String(localized: "\(selectedIDs.count) apps")
    }

    @ViewBuilder
    private var feedback: some View {
        if case let .movingCaptures(progress) = store.storage.operation {
            ProgressView(value: progress) { Text("Moving Captures…") }
                .progressViewStyle(.linear)
                .controlSize(.small)
        } else if store.storage.operation != nil {
            ProgressView().controlSize(.small)
        } else if let result = store.storage.feedback {
            Group {
                switch result {
                case let .integrity(check):
                    if check.isEmpty {
                        Text("No issues found.")
                    } else {
                        let size = check.reclaimedBytes.formatted(.byteCount(style: .file))
                        Text("Removed \(check.removedRecordCount) records and \(check.removedFileCount) files · reclaimed \(size).")
                    }
                case let .sessionsRemoved(count):
                    Text("Sessions deleted: \(count)")
                case let .moved(remaining):
                    if remaining == 0 {
                        Text("Captures moved.")
                    } else {
                        Text("Captures moved. Original files that could not be removed: \(remaining)")
                            .foregroundStyle(.orange)
                    }
                case let .failure(message):
                    Label(message, systemSymbol: .exclamationmarkTriangle)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .help(message)
                }
            }
            .lineLimit(3)
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }
}
