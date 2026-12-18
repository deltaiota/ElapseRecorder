@preconcurrency import AppKit
import ApplicationServices
import AVFoundation
import Chronicle
import ComposableArchitecture
import CoreGraphics
import Darwin
import Defaults
import Foundation
import ImageIO
import ScreenCaptureKit
import System
import UniformTypeIdentifiers

extension FileStorageClient: DependencyKey {
    static let liveValue = Self(
        captureRoot: { try FileStoragePaths.captureRoot() },
        prepareCaptureRoot: { directory in
            let root = (directory ?? FileStoragePaths.defaultCaptureRoot).standardizedFileURL
            guard root.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
            try FileStorageClient.probeWritable(in: root)
            return root
        },
        selectCaptureRoot: { directory in
            Defaults[.customCaptureRootPath] = directory?.path ?? ""
        },
        screenshotURL: { session, window, capturedAt, format in
            let timestamp = CaptureFilenameFormatter.string(from: capturedAt)
            let directory = try FileStoragePaths.sessionDirectory(
                bundleIdentifier: session.bundleIdentifier,
                sessionID: session.id,
                create: true
            )
            .appending(path: "window-\(window.displayNumber)", directoryHint: .isDirectory)

            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

            return directory.appending(path: "\(timestamp).\(format.fileExtension)")
        },
        write: { data, url in
            do {
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: url, options: .atomic)
                let values = try url.resourceValues(forKeys: [.fileSizeKey])
                return values.fileSize ?? data.count
            } catch {
                throw CaptureEngineError.fileWriteFailed(url)
            }
        },
        spoolFrameURL: { handle, windowID, frameID, format in
            try FileStoragePaths.spoolFrameURL(handle: handle, windowID: windowID, frameID: frameID, format: format)
        },
        segmentAssetURLs: { handle, assetID in
            try FileStoragePaths.segmentAssetURLs(handle: handle, assetID: assetID)
        },
        publishSegment: { partialURL, finalURL in
            guard !FileManager.default.fileExists(atPath: finalURL.path(percentEncoded: false)) else {
                throw StorageCoordinatorError.readyAssetAlreadyExists(finalURL)
            }
            try FileManager.default.moveItem(at: partialURL, to: finalURL)
        },
        fileExists: { url in
            FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
        },
        fileSize: { url in
            // A recovery retry can reuse a URL whose cached size predates a restore or truncation.
            guard let file = try FileStoragePaths.captureFile(at: url.path(percentEncoded: false)) else {
                throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: url])
            }
            return Int(file.st_size)
        },
        availableCapacity: {
            let root = try FileStoragePaths.captureRoot()
            let values = try root.resourceValues(forKeys: [
                .volumeAvailableCapacityForImportantUsageKey,
                .volumeAvailableCapacityKey,
            ])
            return values.volumeAvailableCapacityForImportantUsage
                ?? values.volumeAvailableCapacity.map(Int64.init)
                ?? 0
        },
        probeWritable: {
            try FileStorageClient.probeWritable(in: FileStoragePaths.captureRoot())
        },
        captureFileURLs: {
            FileStoragePaths.allCaptureFileURLs()
        },
        // Swift 6.2.4 crashes inferring isolation when converting this method reference to async.
        inspectCaptureFiles: { index, candidates in
            try FileStoragePaths.inspectCaptureFiles(index, candidates: candidates)
        },
        removeFilesStrict: { urls in
            var reclaimed = 0
            for url in urls {
                let path = url.path(percentEncoded: false)
                guard let file = try FileStoragePaths.captureFile(at: path) else { continue }
                // A path in the ledger must never turn into a recursive directory deletion.
                if Darwin.unlink(path) == 0 {
                    reclaimed += Int(file.st_size)
                } else if errno != ENOENT {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path])
                }
            }
            return reclaimed
        }
    )

    nonisolated static func probeWritable(in root: URL) throws {
        let directory = root.appending(path: ".health", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "\(UUID().uuidString).probe", directoryHint: .notDirectory)
        // Create exclusively before installing cleanup, so a failed write leaves no partial probe
        // and a name collision never removes someone else's file.
        let file = try FileDescriptor.open(
            FilePath(url.path(percentEncoded: false)), .writeOnly,
            options: [.create, .exclusiveCreate, .closeOnExec], permissions: .ownerReadWrite
        )
        defer { try? FileManager.default.removeItem(at: url) }
        try file.closeAfter {
            _ = try withUnsafeBytes(of: UInt8(0)) { try file.writeAll($0) }
        }
    }

    static let testValue = Self(
        captureRoot: {
            reportIssue("FileStorageClient.captureRoot is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        prepareCaptureRoot: { _ in
            reportIssue("FileStorageClient.prepareCaptureRoot is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        selectCaptureRoot: { _ in reportIssue("FileStorageClient.selectCaptureRoot is unimplemented") },
        screenshotURL: { _, _, _, _ in
            reportIssue("FileStorageClient.screenshotURL is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        write: { _, _ in
            reportIssue("FileStorageClient.write is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        spoolFrameURL: { _, _, _, _ in
            reportIssue("FileStorageClient.spoolFrameURL is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        segmentAssetURLs: { _, _ in
            reportIssue("FileStorageClient.segmentAssetURLs is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        publishSegment: { _, _ in
            reportIssue("FileStorageClient.publishSegment is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        fileExists: { _ in
            reportIssue("FileStorageClient.fileExists is unimplemented")
            return false
        },
        fileSize: { _ in
            reportIssue("FileStorageClient.fileSize is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        availableCapacity: {
            reportIssue("FileStorageClient.availableCapacity is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        probeWritable: {
            reportIssue("FileStorageClient.probeWritable is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        captureFileURLs: {
            reportIssue("FileStorageClient.captureFileURLs is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        inspectCaptureFiles: { _, _ in
            reportIssue("FileStorageClient.inspectCaptureFiles is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        },
        removeFilesStrict: { _ in
            reportIssue("FileStorageClient.removeFilesStrict is unimplemented")
            throw CaptureEngineError.persistenceUnavailable
        }
    )
}

/// Reads each window's real size from Accessibility so the capture engine can tell a
/// genuinely visible window from a Stage Manager-stowed proxy. Accessibility reports the
/// window's true geometry regardless of how Stage Manager scales its on-screen
/// presentation, which is the only public, sandbox-free signal that survives stowing.
nonisolated enum AccessibilityWindowInspector {
    /// Real sizes of the app's non-minimized windows, or `nil` when Accessibility hasn't
    /// been granted (the caller then captures normally instead of treating everything as
    /// unavailable). Triggers the system permission prompt the first time it's missing.
    static func realWindowSizes(pid: pid_t) -> [CGSize]? {
        guard AXIsProcessTrusted() else {
            requestAccessOnce()
            return nil
        }

        let appElement = AXUIElementCreateApplication(pid)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let axWindows = windowsValue as? [AXUIElement]
        else {
            return nil
        }

        return axWindows.compactMap { axWindow in
            if boolAttribute(axWindow, kAXMinimizedAttribute) == true { return nil }
            return sizeAttribute(axWindow)
        }
    }

    /// Whether a presented frame size matches one of the real Accessibility sizes within a
    /// small tolerance (rounding between the two coordinate sources).
    static func size(_ size: CGSize, matchesAnyOf realSizes: [CGSize]) -> Bool {
        let tolerance: CGFloat = 2
        return realSizes.contains { real in
            abs(real.width - size.width) <= tolerance && abs(real.height - size.height) <= tolerance
        }
    }

    private static let accessRequested = LockIsolated(false)

    private static func requestAccessOnce() {
        let shouldPrompt = accessRequested.withValue { requested -> Bool in
            defer { requested = true }
            return !requested
        }
        guard shouldPrompt else { return }

        DispatchQueue.main.async {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
    }

    private static func sizeAttribute(_ element: AXUIElement) -> CGSize? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXValueGetTypeID()
        else { return nil }

        let value = unsafeBitCast(ref, to: AXValue.self)
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &ref) == .success else { return nil }
        return ref as? Bool
    }
}

nonisolated enum FileStoragePaths {
    static let defaultCaptureRoot = URL.applicationSupportDirectory
        .appending(path: "ElapseRecorder/Captures", directoryHint: .isDirectory)

    /// Resolve without creating a folder when only displaying the current location.
    static func captureRootURL(customPath: String) -> URL {
        guard !customPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return defaultCaptureRoot }
        return URL(filePath: customPath, directoryHint: .isDirectory)
    }

    static func captureRoot() throws -> URL {
        let root = captureRootURL(customPath: Defaults[.customCaptureRootPath])
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func captureFile(at path: String) throws -> stat? {
        var info = stat()
        guard Darwin.lstat(path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: path])
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: path])
        }
        return info
    }

    static func inspectCaptureFiles(_ index: [ScreenshotFileReference], candidates: [URL]) throws -> CaptureFileInspection {
        var inspection = CaptureFileInspection()
        var known = Set<CaptureFileIdentity>()
        known.reserveCapacity(index.count)
        for reference in index {
            if let info = try captureFile(at: reference.path) {
                known.insert(CaptureFileIdentity(info))
            } else if reference.canPrune {
                // ENOENT can mean an unmounted drive or a temporarily unavailable parent.
                let parent = URL(filePath: reference.path, directoryHint: .notDirectory).deletingLastPathComponent()
                guard try parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
                    throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: parent])
                }
                inspection.missing.append(reference)
            }
        }
        for url in candidates where !url.lastPathComponent.hasSuffix(".partial.mov") {
            guard let info = try captureFile(at: url.path(percentEncoded: false)),
                  known.insert(CaptureFileIdentity(info)).inserted else { continue }
            inspection.orphans.append(url)
        }
        return inspection
    }

    /// A chosen folder can already contain unrelated documents, images or movies. Never
    /// consider them orphans just because they aren't in the capture database.
    static func allCaptureFileURLs() -> [URL] {
        let active = captureRootURL(customPath: Defaults[.customCaptureRootPath])
        var files = captureFileURLs(in: active)
        if active != defaultCaptureRoot {
            files.append(contentsOf: captureFileURLs(in: defaultCaptureRoot))
        }
        return files
    }

    static func captureFileURLs(in root: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var urls: [URL] = []
        for case let url as URL in enumerator {
            let depth = enumerator.level
            if depth == 2, UUID(uuidString: url.lastPathComponent) == nil {
                enumerator.skipDescendants()
                continue
            }
            guard depth >= 3, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let parent = url.deletingLastPathComponent()
            let stem = url.deletingPathExtension().lastPathComponent
            switch (depth, url.pathExtension.lowercased()) {
            case (5, "heic"), (5, "png"):
                guard parent.deletingLastPathComponent().lastPathComponent == "Spool",
                      UUID(uuidString: parent.lastPathComponent) != nil, UUID(uuidString: stem) != nil else { continue }
            case (5, "mov"):
                guard parent.lastPathComponent == "Segments", parent.deletingLastPathComponent().lastPathComponent == "Media",
                      UUID(uuidString: stem) != nil else { continue }
            case (4, "heic"), (4, "png"):
                guard parent.lastPathComponent.wholeMatch(of: #/window-[0-9]+/#) != nil,
                      stem.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}-[0-9]{2}-[0-9]{2}\.[0-9]{3}Z/#) != nil
                else { continue }
            case (3, "mov"):
                guard stem.wholeMatch(of: #/window-[0-9]+/#) != nil else { continue }
            default:
                continue
            }
            // Directory enumeration can expand aliases such as /var to /private/var.
            // Keep the same root spelling used when creating the database records.
            urls.append(root.appending(path: url.pathComponents.suffix(depth).joined(separator: "/"), directoryHint: .notDirectory))
        }
        return urls
    }

    /// Deterministic app-owned location for the GRDB database.
    static func legacyStoreURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appending(path: "ElapseRecorder/ElapseRecorder.store", directoryHint: .notDirectory)
    }

    static func databaseURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = base.appending(path: "ElapseRecorder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: CaptureDatabaseSchema.fileName, directoryHint: .notDirectory)
    }

    static func sessionDirectory(
        bundleIdentifier: String,
        sessionID: UUID,
        create: Bool
    ) throws -> URL {
        let directory = try appDirectory(bundleIdentifier: bundleIdentifier, create: create)
            .appending(path: sessionID.uuidString, directoryHint: .isDirectory)

        if create {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        return directory
    }

    static func spoolFrameURL(
        handle: RecordingSessionHandle,
        windowID: UUID,
        frameID: UUID,
        format: CaptureImageFormat
    ) throws -> URL {
        let directory = try sessionDirectory(
            bundleIdentifier: handle.bundleIdentifier,
            sessionID: handle.sessionID,
            create: true
        )
        .appending(path: "Spool", directoryHint: .isDirectory)
        .appending(path: windowID.uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "\(frameID.uuidString).\(format.fileExtension)", directoryHint: .notDirectory)
    }

    static func segmentAssetURLs(
        handle: RecordingSessionHandle,
        assetID: UUID
    ) throws -> (partial: URL, final: URL) {
        let directory = try sessionDirectory(
            bundleIdentifier: handle.bundleIdentifier,
            sessionID: handle.sessionID,
            create: true
        )
        .appending(path: "Media/Segments", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stem = assetID.uuidString
        return (
            directory.appending(path: "\(stem).partial.mov", directoryHint: .notDirectory),
            directory.appending(path: "\(stem).mov", directoryHint: .notDirectory)
        )
    }

    static func appDirectory(
        bundleIdentifier: String,
        create: Bool
    ) throws -> URL {
        let directory = try captureRoot()
            .appending(path: bundleIdentifier, directoryHint: .isDirectory)

        if create {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        return directory
    }
}
