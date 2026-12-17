import AppKit
import Foundation

struct ApplicationCatalog {
    typealias Item = ApplicationSelectionModel.Item

    private var chosen: [String: Item] = [:]
    private var running: [Item] = []
    var installed: [Item] = []

    var groups: [ApplicationSelectionModel.Group] {
        [
            .init(id: .chosen, items: Array(chosen.values)),
            .init(id: .running, items: running),
            .init(id: .installed, items: installed),
        ]
    }

    mutating func choose(_ urls: [URL]) -> [Item] {
        let items = urls.compactMap(Self.appFile)
        for item in items { chosen[item.id] = item }
        return items
    }

    mutating func refreshRunning() {
        running = NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier else { return nil }
            let url = app.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            return Item(id: id, displayName: InstalledAppIdentity.localizedName(appURL: url) ?? app.localizedName ?? id, appURL: url)
        }
    }

    @concurrent
    static func installedApplications() async -> [Item] {
        let manager = FileManager.default
        var items: [Item] = []
        for folder in manager.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask, .systemDomainMask]) {
            guard let enumerator = manager.enumerator(
                at: folder,
                includingPropertiesForKeys: [.isPackageKey, .localizedNameKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            while let url = enumerator.nextObject() as? URL {
                if Task.isCancelled { return [] }
                if url.pathExtension == "app", let item = appFile(url) { items.append(item) }
            }
        }
        return items
    }

    private nonisolated static func appFile(_ url: URL) -> Item? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let id = Bundle(url: url)?.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return Item(id: id, displayName: InstalledAppIdentity.localizedName(appURL: url) ?? id, appURL: url)
    }

    static func recordedItem(_ app: AppCaptureSummary) -> Item {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id)
        let name = InstalledAppIdentity.localizedName(appURL: url) ?? app.displayName
        return Item(id: app.id, displayName: name, appURL: url, recordedName: app.displayName)
    }
}
