@preconcurrency import AVFoundation
import CoreGraphics
@testable import ElapseRecorder
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class TimelapseEncoderTests: XCTestCase {
    func testSuccessfulOverwritePublishesPlayableVideoWithCompleteFrameCount() async throws {
        try await withTemporaryDirectory { directory in
            let oldFrame = try Self.writeFrame(named: "old.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let destination = directory.appending(path: "timelapse.mp4")
            try await Self.encode(frames: [oldFrame], to: destination)
            let oldContents = try Data(contentsOf: destination)

            let frames = try [
                Self.writeFrame(named: "one.png", color: .init(red: 0, green: 1, blue: 0, alpha: 1), in: directory),
                Self.writeFrame(named: "two.png", color: .init(red: 0, green: 0, blue: 1, alpha: 1), in: directory),
                Self.writeFrame(named: "three.png", color: .init(red: 1, green: 1, blue: 0, alpha: 1), in: directory),
            ]

            try await Self.encode(frames: frames, to: destination, interpolationFrames: 1)

            XCTAssertNotEqual(try Data(contentsOf: destination), oldContents)
            let frameCount = try await Self.videoFrameCount(at: destination)
            XCTAssertEqual(frameCount, 5)
        }
    }

    func testExactTimestampsAndDurationAtCustomAndHighFrameRates() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "frame.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            for (rate, count) in [(35, 8), (240, 8), (240, 1), (24, 1), (12, 1), (1, 1)] {
                let destination = directory.appending(path: "\(rate)-\(count).mp4")
                let request = TimelapseExportRequest(
                    frames: Array(repeating: frame, count: count), destinationURL: destination,
                    codec: .h264, container: .mp4, framesPerSecond: rate, interpolationFrames: 0
                )
                try await TimelapseEncoder.encode(request) { _ in }
                let decoded = try await Self.videoFrameCount(at: destination, framesPerSecond: Int32(rate))
                XCTAssertEqual(decoded, count)
                let duration = try await AVURLAsset(url: destination).load(.duration)
                XCTAssertEqual(duration, CMTime(value: Int64(count), timescale: Int32(rate)))
            }
        }
    }

    func testFailedOverwritePreservesExistingVideoAndLeavesNoPartialFile() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "available.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let destination = directory.appending(path: "timelapse.mp4")
            try await Self.encode(frames: [frame], to: destination)
            let oldContents = try Data(contentsOf: destination)
            let missing = ExportFrame(
                url: directory.appending(path: "offline.png"),
                pixelWidth: 16,
                pixelHeight: 16
            )
            let originalEntries = try Self.entryNames(in: directory)

            do {
                try await Self.encode(frames: [frame, missing], to: destination)
                XCTFail("Expected export to fail when a source frame is offline")
            } catch let error as TimelapseExportError {
                guard case .unreadableImage = error else {
                    return XCTFail("Unexpected export error: \(error)")
                }
            }

            XCTAssertEqual(try Data(contentsOf: destination), oldContents)
            XCTAssertEqual(try Self.entryNames(in: directory), originalEntries)
            let frameCount = try await Self.videoFrameCount(at: destination)
            XCTAssertEqual(frameCount, 1)
        }
    }

    func testCancellingLiveExportDuringProgressDoesNotPublishMovie() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "frame.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let originalEntries = try Self.entryNames(in: directory)
            let request = TimelapseExportRequest(
                frames: [frame, frame], destinationURL: directory.appending(path: "cancelled.mp4"),
                codec: .h264, container: .mp4, framesPerSecond: 30, interpolationFrames: 0
            )
            let started = expectation(description: "First frame written")
            let gate = AsyncStream<Void>.makeStream()
            let export = Task {
                try await TimelapseExportClient.liveValue.export(request) { update in
                    guard update.emittedFrames == 1 else { return }
                    started.fulfill()
                    // Keep the writer mid-export until the caller cancels, regardless of encoder speed.
                    for await _ in gate.stream {}
                }
            }
            await fulfillment(of: [started], timeout: 2)
            export.cancel()
            gate.continuation.finish()
            do {
                try await export.value
                XCTFail("A cancelled export completed")
            } catch is CancellationError {
                XCTAssertEqual(try Self.entryNames(in: directory), originalEntries)
            }
        }
    }

    func testCancelledOverwritePreservesExistingVideoAndLeavesNoPartialFile() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "frame.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let destination = directory.appending(path: "timelapse.mp4")
            try await Self.encode(frames: [frame], to: destination)
            let oldContents = try Data(contentsOf: destination)
            let originalEntries = try Self.entryNames(in: directory)

            let request = TimelapseExportRequest(
                frames: [frame, frame], destinationURL: destination, codec: .h264,
                container: .mp4, framesPerSecond: 30, interpolationFrames: 0
            )
            let exportTask = Task {
                try await TimelapseEncoder.encode(request) { progress in
                    if progress.emittedFrames == 1 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            do {
                try await exportTask.value
                XCTFail("Expected export cancellation")
            } catch is CancellationError {
                // Expected.
            }

            XCTAssertEqual(try Data(contentsOf: destination), oldContents)
            XCTAssertEqual(try Self.entryNames(in: directory), originalEntries)
        }
    }

    func testDestinationThatIsSourceVideoIsRejectedWithoutMutation() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "frame.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let destination = directory.appending(path: "source.mp4")
            try await Self.encode(frames: [frame], to: destination)
            let oldContents = try Data(contentsOf: destination)
            let sourceFrame = ExportFrame(
                url: destination,
                pixelWidth: 16,
                pixelHeight: 16,
                videoURL: destination,
                videoFrameIndex: 0,
                videoPTSValue: 0,
                videoPTSTimescale: 30
            )

            do {
                try await Self.encode(frames: [sourceFrame], to: destination)
                XCTFail("Expected a source video destination to be rejected")
            } catch let error as TimelapseExportError {
                XCTAssertEqual(error, .destinationIsSource)
            }

            XCTAssertEqual(try Data(contentsOf: destination), oldContents)
            let frameCount = try await Self.videoFrameCount(at: destination)
            XCTAssertEqual(frameCount, 1)
        }
    }

    func testAliasToAStillImageCannotReplaceItsSource() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "frame.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let alias = directory.appending(path: "alias.mp4")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: frame.url)
            let before = try Data(contentsOf: frame.url)
            do {
                try await Self.encode(frames: [frame], to: alias)
                XCTFail("The destination aliases an input image")
            } catch let error as TimelapseExportError {
                XCTAssertEqual(error, .destinationIsSource)
            }
            XCTAssertEqual(try Data(contentsOf: alias), before)
        }
    }

    func testExistingFolderDestinationIsPreservedWhenPublicationFails() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "frame.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let destination = directory.appending(path: "timelapse.mp4", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            let marker = destination.appending(path: "keep.txt")
            try Data("keep".utf8).write(to: marker)
            let originalEntries = try Self.entryNames(in: directory)

            do {
                try await Self.encode(frames: [frame], to: destination)
                XCTFail("Expected publication over a folder to fail")
            } catch let error as TimelapseExportError {
                guard case .publishingFailed = error else {
                    return XCTFail("Unexpected export error: \(error)")
                }
            }

            var isDirectory: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path, isDirectory: &isDirectory))
            XCTAssertTrue(isDirectory.boolValue)
            XCTAssertEqual(try Data(contentsOf: marker), Data("keep".utf8))
            XCTAssertEqual(try Self.entryNames(in: directory), originalEntries)
        }
    }

    func testFewerFramesThanPromisedFailsWithoutReplacingExistingVideo() async throws {
        try await withTemporaryDirectory { directory in
            let frame = try Self.writeFrame(named: "frame.png", color: .init(red: 1, green: 0, blue: 0, alpha: 1), in: directory)
            let destination = directory.appending(path: "timelapse.mp4")
            try await Self.encode(frames: [frame], to: destination)
            let oldContents = try Data(contentsOf: destination)
            let source = ExportFrameStream(selection: .ids([]), count: 2) {
                AsyncThrowingStream { continuation in
                    continuation.yield(frame)
                    continuation.finish()
                }
            }
            let request = TimelapseExportRequest(
                source: source,
                destinationURL: destination,
                codec: .h264,
                container: .mp4,
                framesPerSecond: 30,
                interpolationFrames: 0
            )

            do {
                try await TimelapseEncoder.encode(request) { _ in }
                XCTFail("Expected an incomplete source stream to fail")
            } catch let error as TimelapseExportError {
                XCTAssertEqual(error, .sourceChanged(expectedFrameCount: 2, actualFrameCount: 1))
            }

            XCTAssertEqual(try Data(contentsOf: destination), oldContents)
            let frameCount = try await Self.videoFrameCount(at: destination)
            XCTAssertEqual(frameCount, 1)
        }
    }

    private func withTemporaryDirectory(
        _ operation: (URL) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "timelapse-encoder-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await operation(directory)
    }

    private static func encode(
        frames: [ExportFrame],
        to destination: URL,
        interpolationFrames: Int = 0
    ) async throws {
        let request = TimelapseExportRequest(
            frames: frames,
            destinationURL: destination,
            codec: .h264,
            container: .mp4,
            framesPerSecond: 30,
            interpolationFrames: interpolationFrames
        )
        try await TimelapseEncoder.encode(request) { _ in }
    }

    private static func writeFrame(named name: String, color: CGColor, in directory: URL) throws -> ExportFrame {
        let url = directory.appending(path: name)
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: 16,
            height: 16,
            bitsPerComponent: 8,
            bytesPerRow: 64,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ))
        try CGImageDestinationAddImage(destination, XCTUnwrap(context.makeImage()), nil)
        guard CGImageDestinationFinalize(destination) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return ExportFrame(url: url, pixelWidth: 16, pixelHeight: 16)
    }

    private static func videoFrameCount(at url: URL, framesPerSecond: Int32 = 30) async throws -> Int {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let nominalRate = try await track.load(.nominalFrameRate)
        let frameDuration = try await track.load(.minFrameDuration)
        let expectedRate = Float(framesPerSecond)
        XCTAssertEqual(nominalRate, expectedRate, accuracy: expectedRate.ulp)
        XCTAssertEqual(frameDuration, CMTime(value: 1, timescale: framesPerSecond))
        let reader = try AVAssetReader(asset: asset)
        // Compressed passthrough can return timing markers as well as actual pictures.
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw CocoaError(.featureUnsupported)
        }
        reader.add(output)
        guard reader.startReading() else {
            throw try XCTUnwrap(reader.error)
        }
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            XCTAssertNotNil(CMSampleBufferGetImageBuffer(sample))
            XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sample), CMTime(value: Int64(count), timescale: framesPerSecond))
            count += 1
        }
        guard reader.status == .completed else {
            throw try XCTUnwrap(reader.error)
        }
        return count
    }

    private static func entryNames(in directory: URL) throws -> Set<String> {
        try Set(FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).map(\.lastPathComponent))
    }
}
