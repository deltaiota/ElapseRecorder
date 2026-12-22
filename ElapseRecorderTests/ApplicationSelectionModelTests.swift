@testable import ElapseRecorder
import Foundation
import XCTest

final class ApplicationSelectionModelTests: XCTestCase {
    private typealias Item = ApplicationSelectionModel.Item

    func testFilteredBulkChangesPreserveHiddenSelection() {
        var model = ApplicationSelectionModel(selection: ["app.alpha", "app.gamma"])
        model.update([.init(id: .captures, items: [
            Item(id: "app.alpha", displayName: "Draw"),
            Item(id: "app.beta", displayName: "Draw Pro"),
            Item(id: "app.gamma", displayName: "Paint"),
        ])])
        model.searchText = "  APP.beta "
        model.setAllMatching(true)
        XCTAssertEqual(model.selection, ["app.alpha", "app.beta", "app.gamma"])
        model.searchText = "draw"
        model.setAllMatching(false)
        XCTAssertEqual(model.selection, ["app.gamma"])
        model.searchText = "missing"
        model.setAllMatching(false)
        XCTAssertTrue(model.visibleGroups.isEmpty)
        model.searchText = "   "
        XCTAssertEqual(model.visibleGroups.first?.items.map(\.id), ["app.alpha", "app.beta", "app.gamma"])
        XCTAssertEqual(model.selection, ["app.gamma"])
    }

    func testReplacingFilteredRowsKeepsSelectionsFromHiddenAppsAndOtherSources() throws {
        let alpha = Item(id: "app.alpha", displayName: "Draw")
        let beta = Item(id: "app.beta", displayName: "Sketch")
        let gamma = Item(id: "app.gamma", displayName: "Draw Pro")
        let added = Item(id: "app.added", displayName: "Draw Lite")
        var model = ApplicationSelectionModel(selection: [alpha.id, beta.id, gamma.id])
        model.update([
            .init(id: .running, items: [alpha, beta, added]),
            .init(id: .installed, items: [gamma]),
        ], excluding: [added.id])
        model.searchText = "draw"
        let running = try XCTUnwrap(model.visibleGroups.first { $0.id == .running })
        model.replaceSelection(in: running, with: [added.id])
        XCTAssertEqual(model.selection, [beta.id, gamma.id])
        model.searchText = ""
        let allRunning = try XCTUnwrap(model.visibleGroups.first { $0.id == .running })
        model.replaceSelection(in: allRunning, with: [alpha.id, beta.id])
        XCTAssertEqual(model.whitelistConfigs(defaultInterval: 2).map(\.id), [alpha.id, gamma.id, beta.id])
        model.searchText = "no matches"
        model.replaceSelection(in: allRunning, with: [])
        XCTAssertEqual(model.selection, [alpha.id, beta.id, gamma.id])
    }

    func testReconcileDropsRemovedAppsWithoutSelectingNewApps() {
        var model = ApplicationSelectionModel(selection: ["app.alpha", "app.beta", "app.unavailable"])
        let beta = Item(id: "app.beta", displayName: "Beta")
        model.update([.init(id: .captures, items: [Item(id: "app.alpha", displayName: "Alpha"), beta])])
        XCTAssertEqual(model.selection, ["app.alpha", "app.beta"])
        model.update([.init(id: .captures, items: [beta, Item(id: "app.gamma", displayName: "Gamma")])])
        XCTAssertEqual(model.selection, ["app.beta"])
    }

    func testWhitelistPrefersChosenCopyAndCannotReenableAlreadyAddedApps() {
        let chosen = Item(id: "app.draw", displayName: "Draw Beta", appURL: URL(filePath: "/Test Builds/Draw.app"))
        let running = Item(id: chosen.id, displayName: "Draw")
        let existing = Item(id: "app.existing", displayName: "Existing")
        let groups: [ApplicationSelectionModel.Group] = [
            .init(id: .chosen, items: [chosen]),
            .init(id: .running, items: [running]),
            .init(id: .installed, items: [running, existing]),
        ]
        var model = ApplicationSelectionModel()
        model.update(groups, excluding: [existing.id])
        XCTAssertEqual(model.visibleGroups.flatMap(\.items), [chosen, existing])
        model.setSelected(true, id: existing.id)
        model.setAllMatching(true)
        XCTAssertEqual(model.selection, [chosen.id])
        model.searchText = "Test Builds"
        XCTAssertEqual(model.matchingIDs, [chosen.id])
        model.searchText = "Existing"
        XCTAssertTrue(model.matchingIDs.isEmpty)
        XCTAssertEqual(model.whitelistConfigs(defaultInterval: 7), [
            WhitelistedAppConfig(bundleIdentifier: chosen.id, displayName: chosen.displayName, captureInterval: 7, isEnabled: true),
        ])
        model.update(groups, excluding: [chosen.id, existing.id])
        XCTAssertTrue(model.selection.isEmpty)
    }

    @MainActor
    func testCaptureCountsUpdateWithoutLosingRecordedNameMatchesOrSelection() {
        var app = AppCaptureSummary(bundleIdentifier: "com.apple.TextEdit", displayName: "Old Editor", sessionCount: 1, screenshotCount: 9, lastCapturedAt: nil)
        var model = ApplicationSelectionModel()
        model.updateCaptures([app])
        model.searchText = "old editor"
        model.setAllMatching(true)
        app.screenshotCount = 10
        model.updateCaptures([app])
        XCTAssertEqual(model.selection, [app.id])
        XCTAssertEqual(model.visibleGroups.first?.items.first?.id, app.id)
        XCTAssertEqual(model.captureSummaries[app.id]?.screenshotCount, 10)
        app.displayName = "New Editor"
        model.updateCaptures([app])
        XCTAssertTrue(model.visibleGroups.isEmpty)
        XCTAssertEqual(model.selection, [app.id])
        model.updateCaptures([])
        XCTAssertTrue(model.selection.isEmpty)
    }
}
