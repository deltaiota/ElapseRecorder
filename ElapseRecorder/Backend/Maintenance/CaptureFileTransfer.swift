import Darwin
import Foundation

/// File spelling is not an identity on volumes with aliases or case-insensitive names.
nonisolated struct CaptureFileIdentity: Hashable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }

    init?(following url: URL) {
        var info = stat()
        guard Darwin.fstatat(AT_FDCWD, url.path(percentEncoded: false), &info, 0) == 0 else { return nil }
        self.init(info)
    }
}

nonisolated enum CaptureFileTransfer {
    struct File: Equatable, Sendable {
        let source: URL
        let destination: URL
        let required: Bool
    }

    /// Never use a recursive directory move: a capture root may also contain the user's files.
    /// Only remove originals once every copy and the metadata transaction have succeeded.
    static func move(
        _ files: [File],
        into root: URL,
        progress: @Sendable (Int) async -> Void,
        commit: @Sendable () async throws -> Void
    ) async throws -> Int {
        try Task.checkCancellation()
        let rootFD = Darwin.open(root.path(percentEncoded: false), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard rootFD >= 0 else { throw failure(at: root) }
        defer { Darwin.close(rootFD) }

        let rootPath = root.standardizedFileURL.pathComponents
        let caseSensitive = try root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            .volumeSupportsCaseSensitiveNames == true
        var reserved = Set<String>()
        var sources: [Stamp?] = []
        sources.reserveCapacity(files.count)
        for file in files {
            try Task.checkCancellation()
            let path = file.destination.standardizedFileURL.pathComponents
            guard file.destination.isFileURL, path.count > rootPath.count, path.starts(with: rootPath),
                  !path.dropFirst(rootPath.count).contains("..")
            else { throw TransferError.unsafeDestination }
            let name = file.destination.path(percentEncoded: false)
            // Even a queued job with no file yet must not adopt or overwrite an unrelated movie.
            guard reserved.insert(caseSensitive ? name : name.lowercased()).inserted,
                  try stamp(file.destination) == nil
            else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: name]) }
            let original = try stamp(file.source)
            if original == nil, file.required {
                throw CocoaError(.fileNoSuchFile, userInfo: [NSURLErrorKey: file.source])
            }
            sources.append(original)
        }

        var copies: [(index: Int, stamp: Stamp)] = []
        do {
            for (index, file) in files.enumerated() {
                try Task.checkCancellation()
                let parent = try openParent(of: file.destination, rootFD: rootFD, depth: rootPath.count)
                defer { Darwin.close(parent) }
                if let original = sources[index] {
                    let copy = try copyFile(file, original: original, into: parent)
                    copies.append((index, copy))
                } else if try stamp(file.destination) != nil || stamp(file.source) != nil {
                    throw TransferError.fileChanged
                }
                await progress(index + 1)
            }
            // A removable volume may have disappeared during a long transfer.
            for (index, copy) in copies {
                guard try stamp(files[index].destination) == copy, try stamp(files[index].source) == sources[index]
                else { throw TransferError.fileChanged }
            }
            try Task.checkCancellation()
            try await commit()
        } catch {
            for (index, copy) in copies {
                _ = remove(files[index].destination, matching: copy)
            }
            throw error
        }

        // After commit the new locations are authoritative, even if cleanup is interrupted.
        var remaining = 0
        for (index, copy) in copies {
            guard let original = sources[index], (try? stamp(files[index].destination)) == copy,
                  remove(files[index].source, matching: original)
            else {
                remaining += 1
                continue
            }
        }
        return remaining
    }

    private struct Stamp: Equatable {
        let identity: CaptureFileIdentity
        let bytes: off_t
        let seconds: time_t
        let nanoseconds: Int

        init(_ status: stat) throws {
            guard status.st_mode & S_IFMT == S_IFREG else { throw TransferError.notRegular }
            identity = CaptureFileIdentity(status)
            bytes = status.st_size
            seconds = status.st_mtimespec.tv_sec
            nanoseconds = status.st_mtimespec.tv_nsec
        }
    }

    private static func stamp(_ url: URL) throws -> Stamp? {
        var status = stat()
        guard Darwin.lstat(url.path(percentEncoded: false), &status) == 0 else {
            if errno == ENOENT { return nil }
            throw failure(at: url)
        }
        return try Stamp(status)
    }

    /// Open each subdirectory relative to its parent so a symlink cannot redirect writes
    /// outside the chosen folder. A missing future segment still needs its parent folder.
    private static func openParent(of url: URL, rootFD: Int32, depth: Int) throws -> Int32 {
        var parent = Darwin.dup(rootFD)
        guard parent >= 0 else { throw failure(at: url) }
        for component in url.standardizedFileURL.pathComponents.dropFirst(depth).dropLast() {
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            var child = Darwin.openat(parent, component, flags)
            if child < 0, errno == ENOENT {
                if Darwin.mkdirat(parent, component, 0o700) == 0 || errno == EEXIST {
                    child = Darwin.openat(parent, component, flags)
                }
            }
            let code = errno
            Darwin.close(parent)
            guard child >= 0 else {
                if code == ELOOP || code == ENOTDIR { throw TransferError.unsafeDestination }
                throw failure(at: url, code: code)
            }
            parent = child
        }
        return parent
    }

    private static func copyFile(_ file: File, original: Stamp, into parent: Int32) throws -> Stamp {
        let source = Darwin.open(file.source.path(percentEncoded: false), O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard source >= 0 else { throw failure(at: file.source) }
        defer { Darwin.close(source) }
        var status = stat()
        guard Darwin.fstat(source, &status) == 0, try Stamp(status) == original else { throw TransferError.fileChanged }

        let name = file.destination.lastPathComponent
        // APFS clones are atomic snapshots. Other volumes require a real copy and a byte comparison.
        let cloned = Darwin.fclonefileat(source, parent, name, 0) == 0
        if !cloned, errno != EXDEV, errno != ENOTSUP, errno != EINVAL, errno != ENOSYS {
            throw failure(at: file.destination)
        }
        let flags = (cloned ? O_RDONLY : O_WRONLY | O_CREAT | O_EXCL) | O_NOFOLLOW | O_CLOEXEC
        let destination = Darwin.openat(parent, name, flags, 0o600)
        guard destination >= 0 else { throw failure(at: file.destination) }
        defer { Darwin.close(destination) }
        guard Darwin.fstat(destination, &status) == 0 else { throw failure(at: file.destination) }
        let created = try Stamp(status)
        do {
            if !cloned {
                guard Darwin.fcopyfile(source, destination, nil, copyfile_flags_t(COPYFILE_DATA)) == 0,
                      Darwin.fsync(destination) == 0 else { throw failure(at: file.destination) }
                guard FileManager.default.contentsEqual(
                    atPath: file.source.path(percentEncoded: false), andPath: file.destination.path(percentEncoded: false)
                ) else { throw TransferError.verificationFailed }
            }
            guard Darwin.fstat(destination, &status) == 0, status.st_size == original.bytes else {
                throw TransferError.verificationFailed
            }
            return try Stamp(status)
        } catch {
            var entry = stat()
            if Darwin.fstatat(parent, name, &entry, AT_SYMLINK_NOFOLLOW) == 0,
               CaptureFileIdentity(entry) == created.identity
            {
                Darwin.unlinkat(parent, name, 0)
            }
            throw error
        }
    }

    private static func remove(_ url: URL, matching expected: Stamp) -> Bool {
        do {
            guard let current = try stamp(url) else { return true }
            return current == expected && Darwin.unlink(url.path(percentEncoded: false)) == 0
        } catch {
            return false
        }
    }

    private static func failure(at url: URL, code: Int32 = errno) -> CocoaError {
        let error: CocoaError.Code = switch code {
        case EACCES, EPERM: .fileWriteNoPermission
        case ENOSPC: .fileWriteOutOfSpace
        case EEXIST: .fileWriteFileExists
        default: .fileWriteUnknown
        }
        return CocoaError(error, userInfo: [NSURLErrorKey: url, NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))])
    }

    private enum TransferError: LocalizedError {
        case unsafeDestination, notRegular, fileChanged, verificationFailed

        var errorDescription: String? {
            switch self {
            case .unsafeDestination: String(localized: "A capture file destination is not safe to use.")
            case .notRegular: String(localized: "A capture file source is not a regular file.")
            case .fileChanged: String(localized: "A capture file changed while it was being moved.")
            case .verificationFailed: String(localized: "A copied capture file could not be verified.")
            }
        }
    }
}
