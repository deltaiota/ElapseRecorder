import ComposableArchitecture
@testable import ElapseRecorder
import Foundation
import XCTest

final class CaptureFileTransferTests: XCTestCase {
    func testMoveCopiesAndVerifiesPresentFilesAndPreparesOptionalDirectories() async throws {
        let fixture = try makeFixture()
        let firstSource = fixture.oldRoot.appending(path: "first.heic")
        let secondSource = fixture.oldRoot.appending(path: "second.mov")
        let missingOptional = fixture.oldRoot.appending(path: "future.partial.mov")
        let firstDestination = fixture.newRoot.appending(path: "app/session/first.heic")
        let secondDestination = fixture.newRoot.appending(path: "app/session/second.mov")
        let futureDestination = fixture.newRoot.appending(path: "future/session/future.partial.mov")
        let unrelated = fixture.newRoot.appending(path: "unrelated.txt")
        try Data("first capture".utf8).write(to: firstSource)
        try Data(repeating: 0xA5, count: 2 * 1024 * 1024 + 17).write(to: secondSource)
        try Data("leave me".utf8).write(to: unrelated)

        let progressValues = LockIsolated<[Int]>([])
        let commitObservations = LockIsolated<[Bool]>([])
        let commitCount = LockIsolated(0)
        let notRemoved = try await CaptureFileTransfer.move(
            [
                .init(source: firstSource, destination: firstDestination, required: true),
                .init(source: secondSource, destination: secondDestination, required: false),
                .init(source: missingOptional, destination: futureDestination, required: false),
            ],
            into: fixture.newRoot,
            progress: { value in
                await Task.yield()
                progressValues.withValue { $0.append(value) }
            },
            commit: {
                commitCount.withValue { $0 += 1 }
                commitObservations.withValue {
                    $0 = [
                        FileManager.default.fileExists(atPath: firstSource.path),
                        FileManager.default.fileExists(atPath: secondSource.path),
                        FileManager.default.fileExists(atPath: firstDestination.path),
                        FileManager.default.fileExists(atPath: secondDestination.path),
                        !FileManager.default.fileExists(atPath: futureDestination.path),
                    ]
                }
            }
        )

        XCTAssertEqual(notRemoved, 0)
        XCTAssertEqual(progressValues.value, [1, 2, 3])
        XCTAssertEqual(commitCount.value, 1)
        XCTAssertEqual(commitObservations.value, [true, true, true, true, true])
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstSource.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondSource.path))
        XCTAssertEqual(try Data(contentsOf: firstDestination), Data("first capture".utf8))
        XCTAssertEqual(
            try Data(contentsOf: secondDestination),
            Data(repeating: 0xA5, count: 2 * 1024 * 1024 + 17)
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: futureDestination.path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: futureDestination.deletingLastPathComponent().path
            )
        )
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("leave me".utf8))
    }

    func testOptionalMissingSourceStillRejectsOccupiedDestination() async throws {
        let fixture = try makeFixture()
        let source = fixture.oldRoot.appending(path: "future.mov")
        let destination = fixture.newRoot.appending(path: "app/session/future.mov")
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let unrelatedContents = Data("unrelated existing capture".utf8)
        try unrelatedContents.write(to: destination)
        let commitCount = LockIsolated(0)

        do {
            _ = try await CaptureFileTransfer.move(
                [.init(source: source, destination: destination, required: false)],
                into: fixture.newRoot,
                progress: { _ in },
                commit: { commitCount.withValue { $0 += 1 } }
            )
            XCTFail("Expected destination collision")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileWriteFileExists)
        }

        XCTAssertEqual(commitCount.value, 0)
        XCTAssertEqual(try Data(contentsOf: destination), unrelatedContents)
    }

    func testMissingRequiredSourceFailsBeforeCopyOrCommit() async throws {
        let fixture = try makeFixture()
        let presentSource = fixture.oldRoot.appending(path: "present.heic")
        let missingSource = fixture.oldRoot.appending(path: "missing.heic")
        let firstDestination = fixture.newRoot.appending(path: "app/session/present.heic")
        let secondDestination = fixture.newRoot.appending(path: "app/session/missing.heic")
        try Data("present".utf8).write(to: presentSource)
        let progressValues = LockIsolated<[Int]>([])
        let commitCount = LockIsolated(0)

        do {
            _ = try await CaptureFileTransfer.move(
                [
                    .init(source: presentSource, destination: firstDestination, required: true),
                    .init(source: missingSource, destination: secondDestination, required: true),
                ],
                into: fixture.newRoot,
                progress: { _ in progressValues.withValue { $0.append($0.count + 1) } },
                commit: { commitCount.withValue { $0 += 1 } }
            )
            XCTFail("Expected missing source failure")
        } catch let error as CocoaError {
            XCTAssertEqual(error.code, .fileNoSuchFile)
        }

        XCTAssertEqual(progressValues.value, [])
        XCTAssertEqual(commitCount.value, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: presentSource.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstDestination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondDestination.path))
    }

    func testDestinationsOutsideRootOrThroughSymlinkAreRejected() async throws {
        let fixture = try makeFixture()
        let source = fixture.oldRoot.appending(path: "capture.heic")
        let outsideDirectory = fixture.base.appending(path: "outside", directoryHint: .isDirectory)
        let outsideDestination = outsideDirectory.appending(path: "capture.heic")
        let sentinel = outsideDirectory.appending(path: "sentinel.txt")
        try FileManager.default.createDirectory(at: outsideDirectory, withIntermediateDirectories: true)
        try Data("capture".utf8).write(to: source)
        try Data("sentinel".utf8).write(to: sentinel)
        let commitCount = LockIsolated(0)

        do {
            _ = try await CaptureFileTransfer.move(
                [.init(source: source, destination: outsideDestination, required: true)],
                into: fixture.newRoot,
                progress: { _ in },
                commit: { commitCount.withValue { $0 += 1 } }
            )
            XCTFail("Expected outside-root destination failure")
        } catch {
            XCTAssertNotNil(error as? LocalizedError)
        }

        let link = fixture.newRoot.appending(path: "escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outsideDirectory)
        do {
            _ = try await CaptureFileTransfer.move(
                [
                    .init(
                        source: source,
                        destination: link.appending(path: "escaped.heic"),
                        required: true
                    ),
                ],
                into: fixture.newRoot,
                progress: { _ in },
                commit: { commitCount.withValue { $0 += 1 } }
            )
            XCTFail("Expected symlink destination failure")
        } catch {
            XCTAssertNotNil(error as? LocalizedError)
        }

        XCTAssertEqual(commitCount.value, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outsideDestination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outsideDirectory.appending(path: "escaped.heic").path))
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("sentinel".utf8))
    }

    func testPrecommitSourceReplacementIsNotCopiedOrDeleted() async throws {
        let fixture = try makeFixture()
        let firstSource = fixture.oldRoot.appending(path: "first.heic")
        let secondSource = fixture.oldRoot.appending(path: "second.heic")
        let preservedSecond = fixture.oldRoot.appending(path: "preserved-second.heic")
        let firstDestination = fixture.newRoot.appending(path: "app/session/first.heic")
        let secondDestination = fixture.newRoot.appending(path: "app/session/second.heic")
        let originalSecond = Data("second".utf8)
        let unrelatedReplacement = Data("unrelated replacement".utf8)
        try Data("first".utf8).write(to: firstSource)
        try originalSecond.write(to: secondSource)
        let commitCount = LockIsolated(0)

        do {
            _ = try await CaptureFileTransfer.move(
                [
                    .init(source: firstSource, destination: firstDestination, required: true),
                    .init(source: secondSource, destination: secondDestination, required: true),
                ],
                into: fixture.newRoot,
                progress: { value in
                    guard value == 1 else { return }
                    try? FileManager.default.moveItem(at: secondSource, to: preservedSecond)
                    try? unrelatedReplacement.write(to: secondSource)
                },
                commit: { commitCount.withValue { $0 += 1 } }
            )
            XCTFail("Expected changed source failure")
        } catch {
            XCTAssertNotNil(error as? LocalizedError)
        }

        XCTAssertEqual(commitCount.value, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstSource.path))
        XCTAssertEqual(try Data(contentsOf: preservedSecond), originalSecond)
        XCTAssertEqual(try Data(contentsOf: secondSource), unrelatedReplacement)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstDestination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondDestination.path))
    }

    func testCancellationRollsBackCreatedCopiesWithoutRemovingSources() async throws {
        let fixture = try makeFixture()
        let firstSource = fixture.oldRoot.appending(path: "first.heic")
        let secondSource = fixture.oldRoot.appending(path: "second.heic")
        let firstDestination = fixture.newRoot.appending(path: "app/session/first.heic")
        let secondDestination = fixture.newRoot.appending(path: "app/session/second.heic")
        try Data("first".utf8).write(to: firstSource)
        try Data("second".utf8).write(to: secondSource)
        let progressValues = LockIsolated<[Int]>([])
        let commitCount = LockIsolated(0)

        do {
            _ = try await CaptureFileTransfer.move(
                [
                    .init(source: firstSource, destination: firstDestination, required: true),
                    .init(source: secondSource, destination: secondDestination, required: true),
                ],
                into: fixture.newRoot,
                progress: { value in
                    progressValues.withValue { $0.append(value) }
                    if value == 1 {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                    await Task.yield()
                },
                commit: { commitCount.withValue { $0 += 1 } }
            )
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        }

        XCTAssertEqual(progressValues.value, [1])
        XCTAssertEqual(commitCount.value, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstSource.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondSource.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstDestination.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondDestination.path))
    }

    func testCommitFailureRollsBackCopiesAndKeepsOriginals() async throws {
        let fixture = try makeFixture()
        let source = fixture.oldRoot.appending(path: "capture.heic")
        let destination = fixture.newRoot.appending(path: "app/session/capture.heic")
        try Data("capture".utf8).write(to: source)
        let commitCount = LockIsolated(0)

        do {
            _ = try await CaptureFileTransfer.move(
                [.init(source: source, destination: destination, required: true)],
                into: fixture.newRoot,
                progress: { _ in },
                commit: {
                    commitCount.withValue { $0 += 1 }
                    throw CaptureFileTransferTestError.commitFailed
                }
            )
            XCTFail("Expected commit failure")
        } catch CaptureFileTransferTestError.commitFailed {
            // Expected.
        }

        XCTAssertEqual(commitCount.value, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testPostCommitReplacementIsNotDeletedAndIsReported() async throws {
        let fixture = try makeFixture()
        let source = fixture.oldRoot.appending(path: "capture.heic")
        let preservedOriginal = fixture.oldRoot.appending(path: "preserved.heic")
        let destination = fixture.newRoot.appending(path: "app/session/capture.heic")
        let originalContents = Data("original".utf8)
        let replacementContents = Data("unrelated replacement".utf8)
        try originalContents.write(to: source)

        let notRemoved = try await CaptureFileTransfer.move(
            [.init(source: source, destination: destination, required: true)],
            into: fixture.newRoot,
            progress: { _ in },
            commit: {
                try FileManager.default.moveItem(at: source, to: preservedOriginal)
                try replacementContents.write(to: source)
            }
        )

        XCTAssertEqual(notRemoved, 1)
        XCTAssertEqual(try Data(contentsOf: destination), originalContents)
        XCTAssertEqual(try Data(contentsOf: preservedOriginal), originalContents)
        XCTAssertEqual(try Data(contentsOf: source), replacementContents)
    }

    func testEmptyPlanStillCommitsExactlyOnce() async throws {
        let fixture = try makeFixture()
        let progressValues = LockIsolated<[Int]>([])
        let commitCount = LockIsolated(0)

        let notRemoved = try await CaptureFileTransfer.move(
            [],
            into: fixture.newRoot,
            progress: { _ in progressValues.withValue { $0.append($0.count + 1) } },
            commit: { commitCount.withValue { $0 += 1 } }
        )

        XCTAssertEqual(notRemoved, 0)
        XCTAssertEqual(progressValues.value, [])
        XCTAssertEqual(commitCount.value, 1)
    }

    private func makeFixture() throws -> CaptureFileTransferFixture {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "capture-file-transfer-\(UUID().uuidString)", directoryHint: .isDirectory)
        let oldRoot = base.appending(path: "old", directoryHint: .isDirectory)
        let newRoot = base.appending(path: "new", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: oldRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newRoot, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: base) }
        return CaptureFileTransferFixture(base: base, oldRoot: oldRoot, newRoot: newRoot)
    }
}

private struct CaptureFileTransferFixture {
    let base: URL
    let oldRoot: URL
    let newRoot: URL
}

private enum CaptureFileTransferTestError: Error {
    case commitFailed
}
