import ComposableArchitecture
@testable import ElapseRecorder
import Foundation
import XCTest

final class CaptureLocationTests: GRDBPersistenceTestCase {
    func testDisplayedCaptureRootResolvesDefaultWithoutCreatingCustomFolders() throws {
        let expected = URL.applicationSupportDirectory.appending(path: "ElapseRecorder/Captures", directoryHint: .isDirectory)
        XCTAssertEqual(FileStoragePaths.captureRootURL(customPath: ""), expected)
        XCTAssertEqual(FileStoragePaths.captureRootURL(customPath: "  \n"), expected)

        let base = try fixture().base
        let custom = base.appending(path: "目录 50%/Captures", directoryHint: .isDirectory)
        XCTAssertEqual(FileStoragePaths.captureRootURL(customPath: custom.path), custom)
        XCTAssertFalse(FileManager.default.fileExists(atPath: custom.path))
    }

    @MainActor
    func testMoveConsolidatesPreviousFoldersAndResetKeepsUnrelatedFiles() async throws {
        let library = try fixture()
        let service = MaintenanceService()
        let original = try await library.insert(app: "one", start: 100)
        let unrelated = library.initial.appending(path: "unrelated.mov")
        try Data([7]).write(to: unrelated)
        let next = library.base.appending(path: "New 50%_目录", directoryHint: .isDirectory)
        _ = try await service.changeCaptureLocation(next, moveExisting: false, environment: library.environment) { _ in }
        let second = try await library.insert(app: "two", start: 200)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.fileURL.path))
        XCTAssertTrue(second.fileURL.path.hasPrefix(next.path + "/"))
        let existing = try await library.client.framesByID([original.id, second.id])
        XCTAssertEqual(existing.map(\.fileURL), [original.fileURL, second.fileURL])

        let progress = LockIsolated<[Double]>([])
        let remaining = try await service.changeCaptureLocation(nil, moveExisting: true, environment: library.environment) { value in
            progress.withValue { $0.append(value) }
        }
        XCTAssertEqual(remaining, 0)
        XCTAssertNil(library.customRoot.value)
        XCTAssertEqual(progress.value.last, 1)
        let moved = try await library.client.framesByID([original.id, second.id])
        XCTAssertEqual(moved.map(\.id), [original.id, second.id])
        for (before, after) in zip(existing, moved) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: before.fileURL.path))
            XCTAssertTrue(after.fileURL.path.hasPrefix(library.defaultRoot.path + "/"))
            XCTAssertEqual(try Data(contentsOf: after.fileURL), Data(before.id.uuidString.utf8))
            XCTAssertEqual(after.frameSource, .file(after.fileURL))
        }
        XCTAssertEqual(try Data(contentsOf: unrelated), Data([7]))
        let new = try await library.insert(app: "three", start: 300)
        XCTAssertTrue(new.fileURL.path.hasPrefix(library.defaultRoot.path + "/"))
        let secondMove = try await service.changeCaptureLocation(nil, moveExisting: true, environment: library.environment) { _ in }
        XCTAssertEqual(secondMove, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: new.fileURL.path))
    }

    func testCollisionKeepsOldLocationAndDatabaseAndReleasesLease() async throws {
        let library = try fixture()
        let frame = try await library.insert(app: "one", start: 100)
        let target = library.defaultRoot.appending(path: String(frame.fileURL.path.dropFirst(library.initial.path.count + 1)))
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([42]).write(to: target)
        let service = MaintenanceService()
        do {
            _ = try await service.changeCaptureLocation(nil, moveExisting: true, environment: library.environment) { _ in }
            XCTFail("Must not overwrite the destination")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteFileExists)
        }
        XCTAssertEqual(try Data(contentsOf: target), Data([42]))
        XCTAssertEqual(library.customRoot.value, library.initial)
        let current = try await library.client.framesByID([frame.id])
        XCTAssertEqual(current, [frame])
        XCTAssertTrue(FileManager.default.fileExists(atPath: frame.fileURL.path))
        try FileManager.default.removeItem(at: target)
        _ = try await service.changeCaptureLocation(nil, moveExisting: true, environment: library.environment) { _ in }
        XCTAssertEqual(try Data(contentsOf: target), Data(frame.id.uuidString.utf8))
    }

    func testDeleteBeforeUsesExactSelectionAndExcludesOpenAndCutoffSessions() async throws {
        let library = try fixture()
        let first = try await library.insert(app: "one", start: 100)
        let second = try await library.insert(app: "two", start: 120)
        let other = try await library.insert(app: "three", start: 90)
        let open = try await library.insert(app: "one", start: 80, close: false)
        let boundary = try await library.insert(app: "two", start: 200)
        let service = MaintenanceService()
        let cutoff = Date(timeIntervalSince1970: 200)
        let none = try await service.deleteBefore(cutoff, bundleIdentifiers: [], environment: library.environment)
        XCTAssertEqual(none, 0)
        let count = try await service.deleteBefore(cutoff, bundleIdentifiers: ["one", "two"], environment: library.environment)
        XCTAssertEqual(count, 2)
        let all = [first, second, other, open, boundary]
        let remaining = try await library.client.framesByID(all.map(\.id))
        XCTAssertEqual(remaining.map(\.id), [other.id, open.id, boundary.id])
        for item in all {
            XCTAssertEqual(FileManager.default.fileExists(atPath: item.fileURL.path), remaining.contains(item))
        }
    }

    func testDeleteAcrossRootsLeavesUnrelatedFilesEvenInTheSessionDirectory() async throws {
        let library = try fixture()
        let service = MaintenanceService()
        let first = try await library.insert(app: "paint", start: 1)
        _ = try await service.changeCaptureLocation(nil, moveExisting: false, environment: library.environment) { _ in }
        let second = try await library.insert(app: "paint", start: 2)
        let other = try await library.insert(app: "other", start: 3)
        let note = second.fileURL.deletingLastPathComponent().appending(path: "notes.txt")
        try Data("keep".utf8).write(to: note)
        let count = try await service.deleteBefore(.distantFuture, bundleIdentifiers: ["paint"], environment: library.environment)
        XCTAssertEqual(count, 2)
        for frame in [first, second] { XCTAssertFalse(FileManager.default.fileExists(atPath: frame.fileURL.path)) }
        XCTAssertEqual(try Data(contentsOf: note), Data("keep".utf8))
        XCTAssertEqual(try Data(contentsOf: other.fileURL), Data(other.id.uuidString.utf8))
        let remaining = try await library.client.framesByID([first.id, second.id, other.id])
        XCTAssertEqual(remaining.map(\.id), [other.id])
    }

    func testSweepDoesNotMistakeAnOfflineRootForDeletedCaptures() async throws {
        let library = try fixture()
        let first = try await library.insert(app: "paint", start: 1)
        let offline = library.base.appending(path: "Offline")
        try FileManager.default.moveItem(at: library.initial, to: offline)
        let service = MaintenanceService()
        do {
            _ = try await service.integritySweep(environment: library.environment)
            XCTFail("The parent folder is unavailable; do not remove this record.")
        } catch {
            XCTAssertEqual((error as NSError).domain, NSCocoaErrorDomain)
        }
        try FileManager.default.moveItem(at: offline, to: library.initial)
        let restored = try await library.client.framesByID([first.id])
        XCTAssertEqual(restored, [first])
        let missing = try await library.insert(app: "paint", start: 2)
        try FileManager.default.removeItem(at: missing.fileURL)
        let orphan = first.fileURL.deletingLastPathComponent().appending(path: "\(UUID()).png")
        try Data([1, 2, 3]).write(to: orphan)
        let result = try await service.integritySweep(environment: library.environment)
        XCTAssertEqual(result, StorageIntegrityResult(removedRecordCount: 1, removedFileCount: 1, reclaimedBytes: 3))
        let remaining = try await library.client.framesByID([first.id, missing.id])
        XCTAssertEqual(remaining, [first])
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    @MainActor
    func testSweepRecognizesTheSameFileThroughDifferentRootAliases() async throws {
        let library = try fixture()
        let frame = try await library.insert(app: "paint", start: 1)
        let alias = library.base.appending(path: "Alias", directoryHint: .isDirectory)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: library.initial)
        let aliasFile = alias.appending(path: String(frame.fileURL.path.dropFirst(library.initial.path.count + 1)))
        var files = library.environment.fileStorage
        files.captureFileURLs = { [aliasFile] }
        let environment = MaintenanceEnvironment(persistence: library.client, fileStorage: files, storageCoordinator: .testValue)
        let result = try await MaintenanceService().integritySweep(environment: environment)
        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(try Data(contentsOf: frame.fileURL), Data(frame.id.uuidString.utf8))
    }

    func testSessionDeletionRefusesToRecursivelyRemoveAReplacementFolderAndRetries() async throws {
        let library = try fixture()
        let frame = try await library.insert(app: "paint", start: 1)
        try FileManager.default.removeItem(at: frame.fileURL)
        try FileManager.default.createDirectory(at: frame.fileURL, withIntermediateDirectories: false)
        let note = frame.fileURL.appending(path: "notes.txt")
        try Data("keep".utf8).write(to: note)
        let service = MaintenanceService()
        do {
            _ = try await service.deleteSessions([frame.sessionID], environment: library.environment)
            XCTFail("Expected a retryable cleanup failure")
        } catch {
            XCTAssertEqual(try Data(contentsOf: note), Data("keep".utf8))
        }
        let pending = try await library.client.pendingSessionDeletions()
        XCTAssertEqual(pending.first?.sessions.map(\.id), [frame.sessionID])
        try FileManager.default.moveItem(at: frame.fileURL, to: library.base.appending(path: "Preserved"))
        try await service.recover(environment: library.environment)
        let recovered = try await library.client.pendingSessionDeletions()
        XCTAssertTrue(recovered.isEmpty)
    }

    func testOrphanSweepOnlyConsidersRecorderLayout() throws {
        let base = try fixture().initial
        let session = "app/\(UUID())/"
        let frame = base.appending(path: session + "Spool/\(UUID())/\(UUID()).png")
        let movie = base.appending(path: session + "Media/Segments/\(UUID()).mov")
        let other = base.appending(path: session + "Media/Segments/vacation.mov")
        let unrelated = base.appending(path: "Photos/Travel/sunset.heic")
        let personalMovie = base.appending(path: session + "window-family.mov")
        let personalImage = base.appending(path: session + "window-1/photo.heic")
        let legacyMovie = base.appending(path: session + "window-1.mov")
        let legacyImage = base.appending(path: session + "window-1/\(CaptureFilenameFormatter.string(from: Date(timeIntervalSince1970: 1))).heic")
        for url in [frame, movie, other, unrelated, personalMovie, personalImage, legacyMovie, legacyImage] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        XCTAssertEqual(Set(FileStoragePaths.captureFileURLs(in: base)), [frame, movie, legacyMovie, legacyImage])
    }

    private func fixture() throws -> Library {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let initial = base.appending(path: "Previous", directoryHint: .isDirectory)
        let defaultRoot = base.appending(path: "Default", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: initial, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        let root = LockIsolated<URL?>(initial)
        var files = FileStorageClient.liveValue
        let prepare = files.prepareCaptureRoot
        files.prepareCaptureRoot = { try prepare($0 ?? defaultRoot) }
        files.selectCaptureRoot = { root.setValue($0) }
        files.captureRoot = { root.value ?? defaultRoot }
        files.captureFileURLs = { FileStoragePaths.captureFileURLs(in: root.value ?? defaultRoot) }
        let environment = try MaintenanceEnvironment(
            persistence: temporaryClient(), fileStorage: files, storageCoordinator: .testValue
        )
        return Library(base: base, initial: initial, defaultRoot: defaultRoot, customRoot: root, environment: environment)
    }

    private struct Library {
        let base: URL
        let initial: URL
        let defaultRoot: URL
        let customRoot: LockIsolated<URL?>
        let environment: MaintenanceEnvironment
        var client: PersistenceClient { environment.persistence }

        func insert(app: String, start: TimeInterval, close: Bool = true) async throws -> ScreenshotRecord {
            let date = Date(timeIntervalSince1970: start)
            let session = CaptureSession(id: UUID(), bundleIdentifier: app, displayName: app, processIdentifier: 1, startedAt: date)
            try await client.openSession(session)
            let window = MonitoredWindow(
                id: UUID(), sessionID: session.id, systemWindowID: 1, displayNumber: 1, label: nil, firstSeenAt: date, lastSeenAt: date
            )
            try await client.upsertWindow(window)
            let id = UUID()
            let root = try environment.fileStorage.captureRoot()
            let url = root.appending(path: "\(app)/\(session.id)/Spool/\(window.id)/\(id).png")
            let bytes = try await environment.fileStorage.write(Data(id.uuidString.utf8), url)
            let frame = ScreenshotRecord(id: id, windowID: window.id, sessionID: session.id, capturedAt: date, fileURL: url, fileSizeBytes: bytes)
            try await client.recordScreenshot(frame)
            if close { try await client.closeSession(session.id, date.addingTimeInterval(1)) }
            return frame
        }
    }
}
