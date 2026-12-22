import Foundation

nonisolated struct ApplicationSelectionModel {
    struct Item: Identifiable, Equatable {
        let id: String
        let displayName: String
        var appURL: URL?
        var recordedName: String?

        func matches(_ query: String) -> Bool {
            displayName.localizedStandardContains(query)
                || id.localizedStandardContains(query)
                || recordedName?.localizedStandardContains(query) == true
                || appURL?.path(percentEncoded: false).localizedStandardContains(query) == true
        }

        static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
            let order = lhs.displayName.localizedStandardCompare(rhs.displayName)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    struct Group: Identifiable {
        enum Origin { case chosen, running, installed, captures }

        let id: Origin
        let items: [Item]
    }

    private(set) var groups: [Group] = []
    private(set) var selectableIDs: Set<String> = []
    private(set) var selection: Set<String>
    private(set) var visibleGroups: [Group] = []
    private(set) var matchingIDs: Set<String> = []
    private(set) var isFiltering = false
    private(set) var captureSummaries: [String: AppCaptureSummary] = [:]

    var searchText = "" {
        didSet { filter() }
    }

    init(selection: Set<String> = []) {
        self.selection = selection
    }

    /// Resolve duplicates before searching: a manually chosen copy wins over discovery.
    mutating func update(_ sources: [Group], excluding disabled: Set<String> = []) {
        var seen = Set<String>()
        groups = sources.compactMap { source in
            var items = source.items.filter { seen.insert($0.id).inserted }
            guard !items.isEmpty else { return nil }
            items.sort(by: Item.ordered)
            return Group(id: source.id, items: items)
        }
        selectableIDs = seen.subtracting(disabled)
        selection.formIntersection(selectableIDs)
        filter()
    }

    @MainActor
    mutating func updateCaptures(_ apps: [AppCaptureSummary]) {
        // A frame commit changes counts, not app identities or the current search results.
        if !apps.isEmpty, captureSummaries.count == apps.count,
           apps.allSatisfy({ captureSummaries[$0.id]?.displayName == $0.displayName })
        {
            for app in apps where captureSummaries[app.id] != app {
                captureSummaries[app.id] = app
            }
            return
        }
        captureSummaries = Dictionary(uniqueKeysWithValues: apps.lazy.map { ($0.id, $0) })
        update([Group(id: .captures, items: apps.map { ApplicationCatalog.recordedItem($0) })])
    }

    mutating func setSelected(_ selected: Bool, id: String) {
        guard selectableIDs.contains(id) else { return }
        if selected {
            selection.insert(id)
        } else {
            selection.remove(id)
        }
    }

    /// A native list replaces its entire selection. Other sources and filtered-out apps
    /// still belong to the pending selection when this group changes.
    mutating func replaceSelection(in group: Group, with ids: Set<String>) {
        for app in group.items where matchingIDs.contains(app.id) {
            setSelected(ids.contains(app.id), id: app.id)
        }
    }

    mutating func setAllMatching(_ selected: Bool) {
        if selected {
            selection.formUnion(matchingIDs)
        } else {
            selection.subtract(matchingIDs)
        }
    }

    func whitelistConfigs(defaultInterval: TimeInterval) -> [WhitelistedAppConfig] {
        let chosen = groups.lazy.map(\.items).joined().filter { selection.contains($0.id) }
        return chosen.sorted(by: Item.ordered).map { item in
            WhitelistedAppConfig(bundleIdentifier: item.id, displayName: item.displayName, captureInterval: defaultInterval, isEnabled: true)
        }
    }

    private mutating func filter() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        isFiltering = !query.isEmpty
        guard isFiltering else {
            visibleGroups = groups
            matchingIDs = selectableIDs
            return
        }
        visibleGroups = groups.compactMap { group in
            let items = group.items.filter { $0.matches(query) }
            return items.isEmpty ? nil : Group(id: group.id, items: items)
        }
        matchingIDs = selectableIDs.intersection(visibleGroups.lazy.map(\.items).joined().map(\.id))
    }
}
