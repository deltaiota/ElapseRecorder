import AppKit
import Luminare
import SFSafeSymbols
import SwiftUI
import UniformTypeIdentifiers

struct ApplicationSelectionSheet: View {
    enum Source {
        case whitelist(excluding: Set<String>, defaultInterval: TimeInterval, add: ([WhitelistedAppConfig]) -> Void)
        case captures([AppCaptureSummary], selection: Binding<Set<String>>)
    }

    let source: Source
    @Binding private var isPresented: Bool
    @State private var model: ApplicationSelectionModel
    @State private var catalog = ApplicationCatalog()
    @State private var isImporting = false
    @State private var importError: String?

    init(source: Source, isPresented: Binding<Bool>) {
        self.source = source
        _isPresented = isPresented
        switch source {
        case .whitelist:
            _model = State(initialValue: ApplicationSelectionModel())
        case let .captures(_, selection):
            _model = State(initialValue: ApplicationSelectionModel(selection: selection.wrappedValue))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            LuminarePane {
                if model.visibleGroups.isEmpty {
                    emptyResults.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LuminareForm {
                        ForEach(model.visibleGroups) { group in
                            applicationList(group)
                        }
                    }
                }
            } header: {
                HStack(spacing: 8) {
                    (isAdding ? Text("Whitelist Applications") : Text("Select Apps"))
                        .font(.title2.weight(.semibold))
                    Spacer()
                    if isAdding {
                        Button("Refresh", systemSymbol: .arrowCounterclockwise, action: refreshRunning)
                            .labelStyle(.iconOnly)
                            .luminareContentSize(aspectRatio: 1, contentMode: .fit, hasFixedHeight: true)
                            .help("Refresh")
                        Button { isImporting = true } label: {
                            Label("Choose App Files…", systemSymbol: .folderBadgePlus)
                                .padding(.horizontal, 10)
                        }
                        .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                    }
                }
                .luminareMinHeight(32)
                .padding(.trailing, 8)
            }

            Divider()

            if let importError {
                Label(importError, systemSymbol: .exclamationmarkTriangle)
                    .foregroundStyle(.orange)
                    .padding([.horizontal, .top], 16)
            }
            HStack(spacing: 8) {
                searchField
                Spacer(minLength: 0)
                Button { isPresented = false } label: {
                    Text("Cancel").padding(.horizontal, 12)
                }
                .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                .keyboardShortcut(.cancelAction)
                Button(action: confirm) {
                    (isAdding ? Text("Add to Whitelist") : Text("Done")).padding(.horizontal, 12)
                }
                .buttonStyle(.luminare(tinted: true))
                .luminareContentSize(contentMode: .fit, hasFixedHeight: true)
                .keyboardShortcut(.defaultAction)
                .disabled(isAdding && model.selection.isEmpty)
            }
            .luminareCornerRadius(8)
            .padding(16)
        }
        .frame(width: 560, height: isAdding ? 500 : 430)
        .onChange(of: captures, initial: true) {
            if let captures { model.updateCaptures(captures) }
        }
        .onChange(of: excludedIDs) { model.update(catalog.groups, excluding: excludedIDs) }
        .task {
            guard isAdding else { return }
            refreshRunning()
            let installed = await ApplicationCatalog.installedApplications()
            guard !Task.isCancelled else { return }
            catalog.installed = installed
            model.update(catalog.groups, excluding: excludedIDs)
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.applicationBundle], allowsMultipleSelection: true) { result in
            importApplications(result)
        }
        .fileDialogDefaultDirectory(.applicationDirectory)
    }

    private var searchField: some View {
        ApplicationSearchField(text: $model.searchText)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: isAdding ? 200 : 265)
            .background {
                // Let only the glass deform, not the field editor or its layout slot.
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular.interactive())
                }
            }
    }

    private var columnTitles: some View {
        HStack(spacing: 8) {
            Text("Apps")
            Spacer()
            metrics(for: nil)
        }
        .fontWeight(.medium)
    }

    private func applicationList(_ group: ApplicationSelectionModel.Group) -> some View {
        let isFirst = group.id == model.visibleGroups.first?.id
        let rows = group.items.map { LibraryRow($0, isSelectable: model.selectableIDs.contains($0.id)) }
        let selected = Binding {
            Set(rows.lazy.filter { model.selection.contains($0.id) })
        } set: { selection in
            model.replaceSelection(in: group, with: Set(selection.lazy.map(\.id)))
        }
        return LuminareSection {
            if isFirst { selectionActions }
            LuminareList(items: .constant(rows), selection: selected, id: \.id) { entry in
                let row = entry.wrappedValue
                applicationRow(row.item, isAdded: !row.isSelectable)
                    .selectionDisabled(!row.isSelectable)
            }
            // Filtering can remove thousands of points of rows in one keystroke.
            .transaction(value: model.searchText) { $0.disablesAnimations = true }
            .moveDisabled(true)
            .luminareRoundingBehavior(top: !isFirst, bottom: true)
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(group.id.title).fontWeight(.medium)
                if isFirst {
                    Spacer()
                    selectionCount
                }
            }
        }
    }

    private func applicationRow(_ item: ApplicationSelectionModel.Item, isAdded: Bool) -> some View {
        HStack(spacing: 10) {
            ApplicationIcon(url: item.appURL)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName).help(item.displayName)
                Text(item.id)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .help(item.id)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            if isAdded { Text("Added").font(.caption).foregroundStyle(.secondary) }
            if let capture = model.captureSummaries[item.id] { metrics(for: capture) }
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    private func metrics(for app: AppCaptureSummary?) -> some View {
        HStack(spacing: 8) {
            Text(app?.sessionCount.formatted() ?? String(localized: "Sessions"))
                .frame(width: 62, alignment: .trailing)
            Text(app?.screenshotCount.formatted() ?? String(localized: "Screenshots"))
                .frame(width: 86, alignment: .trailing)
            Text(app?.sizeBytes.formatted(.byteCount(style: .file)) ?? String(localized: "Disk Space"))
                .frame(width: 86, alignment: .trailing)
        }
        .font(.callout.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    private var selectionCount: Text {
        Text("\(model.selection.count) applications selected").monospacedDigit()
    }

    private var selectionActions: some View {
        let select: LocalizedStringKey = model.isFiltering ? "Select Matches" : "Select All"
        let deselect: LocalizedStringKey = model.isFiltering ? "Deselect Matches" : "Deselect All"
        return HStack(spacing: 8) {
            LuminareButtonRow {
                Button { model.setAllMatching(true) } label: { Text(select).padding(.horizontal, 6) }
                    .disabled(model.matchingIDs.isSubset(of: model.selection))
                Button { model.setAllMatching(false) } label: { Text(deselect).padding(.horizontal, 6) }
                    .disabled(model.selection.isDisjoint(with: model.matchingIDs))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .luminareContentSize(hasFixedHeight: true)
            .luminareRoundingBehavior(top: true)
            if !isAdding {
                metrics(for: nil)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 8)
            }
        }
    }

    @ViewBuilder
    private var emptyResults: some View {
        if !model.groups.isEmpty {
            ContentUnavailableView {
                Label("No matching applications", systemSymbol: .appDashed)
            } description: {
                Text("Try a different application name or bundle identifier.")
                if !model.selection.isEmpty { selectionCount }
            }
        } else {
            ContentUnavailableView("No applications available", systemSymbol: .appDashed, description: isAdding ? Text("Choose application files manually if the application you want is not listed.") : nil)
        }
    }

    private var captures: [AppCaptureSummary]? {
        guard case let .captures(apps, _) = source else { return nil }
        return apps
    }

    private var excludedIDs: Set<String> {
        guard case let .whitelist(excluding, _, _) = source else { return [] }
        return excluding
    }

    private var isAdding: Bool { captures == nil }

    private func refreshRunning() {
        catalog.refreshRunning()
        model.update(catalog.groups, excluding: excludedIDs)
    }

    private func importApplications(_ result: Result<[URL], Error>) {
        do {
            let items = try catalog.choose(result.get())
            model.update(catalog.groups, excluding: excludedIDs)
            for item in items { model.setSelected(true, id: item.id) }
            importError = items.isEmpty ? String(localized: "No usable app bundles were found.") : nil
        } catch {
            importError = error.localizedDescription
        }
    }

    private func confirm() {
        switch source {
        case let .whitelist(_, interval, add):
            add(model.whitelistConfigs(defaultInterval: interval))
        case let .captures(apps, selection):
            selection.wrappedValue = model.selection.intersection(apps.lazy.map(\.id))
        }
        isPresented = false
    }
}

private extension ApplicationSelectionModel.Group.Origin {
    var title: LocalizedStringKey {
        switch self {
        case .chosen: "Chosen Applications"
        case .running: "Running Applications"
        case .installed: "Installed Applications"
        case .captures: "Apps"
        }
    }
}

private struct ApplicationIcon: View {
    let url: URL?
    @State private var icon: NSImage?

    var body: some View {
        AppIconView(icon: icon)
            .frame(width: 32, height: 32)
            .onChange(of: url, initial: true) { icon = InstalledAppIdentity.icon(appURL: url) }
    }
}

private struct ApplicationSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSSearchField {
        let field = SearchField()
        field.placeholderString = String(localized: "Search Applications")
        field.setAccessibilityLabel(field.placeholderString)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context _: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    private final class SearchField: NSSearchField {
        override func draw(_ dirtyRect: NSRect) {
            if #available(macOS 26.0, *) {
                // Disabling the bezel also lets the field editor cover the search and clear buttons.
                cell?.drawInterior(withFrame: bounds, in: self)
            } else {
                super.draw(dirtyRect)
            }
        }
    }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}

#Preview {
    LuminareView {
        ApplicationSelectionSheet(source: .whitelist(excluding: ["com.apple.Safari", "com.apple.finder"], defaultInterval: 5, add: { _ in }), isPresented: .constant(true))
    }
}
