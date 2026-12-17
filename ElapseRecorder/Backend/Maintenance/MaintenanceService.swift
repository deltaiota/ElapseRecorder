import ComposableArchitecture
import Foundation

nonisolated struct MaintenanceEnvironment {
    let persistence: PersistenceClient
    let fileStorage: FileStorageClient
    let storageCoordinator: StorageCoordinatorClient
}

typealias RetentionPolicyProvider = @Sendable () -> RetentionPolicy
typealias CaptureMoveProgress = @Sendable (_ fraction: Double) async -> Void

nonisolated struct MaintenanceServiceClient {
    var startDailyRetention: @Sendable (
        _ environment: MaintenanceEnvironment,
        _ policy: @escaping RetentionPolicyProvider
    ) async -> Void
    var withExportAccess: @Sendable (_ operation: @Sendable () async -> Void) async -> Void
    var recover: @Sendable (_ environment: MaintenanceEnvironment) async throws -> Void
    var integritySweep: @Sendable (_ environment: MaintenanceEnvironment) async throws -> StorageIntegrityResult
    var deleteSessions: @Sendable (_ ids: [UUID], _ environment: MaintenanceEnvironment) async throws -> Int
    var deleteBefore: @Sendable (_ cutoff: Date, _ bundleIdentifiers: Set<String>, _ environment: MaintenanceEnvironment) async throws -> Int
    var changeCaptureLocation: @Sendable (
        _ directory: URL?, _ moveExisting: Bool, _ environment: MaintenanceEnvironment, _ progress: @escaping CaptureMoveProgress
    ) async throws -> Int
    var enforceRetention: @Sendable (_ policy: RetentionPolicy, _ now: Date, _ environment: MaintenanceEnvironment) async throws -> Int
}

extension MaintenanceServiceClient: DependencyKey {
    static let liveValue: Self = {
        let service = MaintenanceService()
        return Self(
            startDailyRetention: { environment, policy in
                await service.startDailyRetention(environment: environment, policy: policy)
            },
            withExportAccess: { await service.withExportAccess($0) },
            recover: { try await service.recover(environment: $0) },
            integritySweep: { try await service.integritySweep(environment: $0) },
            deleteSessions: { try await service.deleteSessions($0, environment: $1) },
            deleteBefore: { try await service.deleteBefore($0, bundleIdentifiers: $1, environment: $2) },
            changeCaptureLocation: { try await service.changeCaptureLocation($0, moveExisting: $1, environment: $2, progress: $3) },
            enforceRetention: { try await service.enforceRetention($0, now: $1, environment: $2) }
        )
    }()

    static let testValue = Self(
        startDailyRetention: { _, _ in },
        withExportAccess: { await $0() },
        recover: { _ in },
        integritySweep: { _ in .empty },
        deleteSessions: { _, _ in 0 },
        deleteBefore: { _, _, _ in 0 },
        changeCaptureLocation: { _, _, _, _ in 0 },
        enforceRetention: { _, _, _ in 0 }
    )
}

extension DependencyValues {
    var maintenanceServiceClient: MaintenanceServiceClient {
        get { self[MaintenanceServiceClient.self] }
        set { self[MaintenanceServiceClient.self] = newValue }
    }
}

/// One process-wide actor owns every destructive maintenance operation. Its explicit FIFO gate is
/// required because actor methods are reentrant across filesystem awaits. The storage lease then
/// drains segment work and prevents a segment commit from racing any tombstone/file deletion.
actor MaintenanceService {
    private var isRunning = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var dailyRetentionTask: Task<Void, Never>?

    func startDailyRetention(
        environment: MaintenanceEnvironment,
        policy: @escaping RetentionPolicyProvider
    ) {
        guard dailyRetentionTask == nil else { return }
        dailyRetentionTask = Task { [weak self] in
            let clock = ContinuousClock()
            while !Task.isCancelled {
                do {
                    try await clock.sleep(for: .seconds(86400))
                } catch {
                    break
                }
                guard let self else { break }
                _ = try? await self.enforceRetention(
                    policy(),
                    now: Date(),
                    environment: environment
                )
            }
        }
    }

    /// Keep retention and relocation out of a multi-pass export, without pausing capture.
    func withExportAccess(_ operation: @Sendable () async -> Void) async {
        await acquire()
        defer { release() }
        if !Task.isCancelled { await operation() }
    }

    func recover(environment: MaintenanceEnvironment) async throws {
        try await serialized(environment: environment) {
            try await self.recoverPending(environment: environment)
        }
    }

    func integritySweep(environment: MaintenanceEnvironment) async throws -> StorageIntegrityResult {
        try await serialized(environment: environment) {
            try await self.recoverPending(environment: environment)

            let index = try await environment.persistence.screenshotFileIndex()
            let files = try await environment.fileStorage.captureFileURLs()
            let inspection = try await environment.fileStorage.inspectCaptureFiles(index, files)
            if !inspection.missing.isEmpty {
                let jobs = try await environment.persistence.discardMissingAssets(inspection.missing.map(\.id))
                let missingURLs = inspection.missing.map { URL(filePath: $0.path, directoryHint: .notDirectory) }
                await environment.storageCoordinator.mediaRemoved(missingURLs, [], jobs)
            }
            let reclaimed = try await environment.fileStorage.removeFilesStrict(inspection.orphans)
            return StorageIntegrityResult(
                removedRecordCount: inspection.missing.count,
                removedFileCount: inspection.orphans.count,
                reclaimedBytes: reclaimed
            )
        }
    }

    func deleteSessions(_ ids: [UUID], environment: MaintenanceEnvironment) async throws -> Int {
        try await serialized(environment: environment) {
            try await self.recoverPending(environment: environment)
            return try await self.prepareAndDelete(ids: ids, environment: environment)
        }
    }

    func deleteBefore(
        _ cutoff: Date,
        bundleIdentifiers: Set<String>,
        environment: MaintenanceEnvironment
    ) async throws -> Int {
        guard !bundleIdentifiers.isEmpty else { return 0 }
        return try await serialized(environment: environment) {
            try await self.recoverPending(environment: environment)
            let ids = try await environment.persistence.closedSessionIDsBefore(cutoff, bundleIdentifiers)
            return try await self.prepareAndDelete(ids: ids, environment: environment)
        }
    }

    /// A nil directory restores the default. Keep the old preference and media authoritative
    /// until the copies are verified and every persistent reference has switched in one write.
    func changeCaptureLocation(
        _ directory: URL?,
        moveExisting: Bool,
        environment: MaintenanceEnvironment,
        progress: @escaping CaptureMoveProgress
    ) async throws -> Int {
        let storage = environment.fileStorage
        let root = try storage.prepareCaptureRoot(directory)
        let preference = directory == nil ? nil : root
        // No file is being migrated in this case. Do not stall a live recording or wait
        // for the current video segment to finish just to switch future writes.
        guard moveExisting else {
            await acquire()
            defer { release() }
            await storage.selectCaptureRoot(preference)
            return 0
        }
        return try await serialized(environment: environment) {
            try await self.recoverPending(environment: environment)
            let files = try await environment.persistence.captureFilesForMove(root)
            let stride = max(1, files.count / 100)
            return try await CaptureFileTransfer.move(files, into: root) { completed in
                if completed.isMultiple(of: stride) || completed == files.count {
                    await progress(Double(completed) / Double(files.count))
                }
            } commit: {
                try await environment.persistence.commitCaptureMove(files, root)
                await environment.storageCoordinator.captureFilesMoved(files)
                await storage.selectCaptureRoot(preference)
            }
        }
    }

    func enforceRetention(
        _ policy: RetentionPolicy,
        now: Date,
        environment: MaintenanceEnvironment
    ) async throws -> Int {
        guard policy.hasAnyLimit else { return 0 }
        return try await serialized(environment: environment) {
            try await self.recoverPending(environment: environment)
            let snapshot = try await environment.persistence.retentionSnapshot()
            let ids = policy.sessionIDsToPrune(snapshot: snapshot, now: now)
            return try await self.prepareAndDelete(ids: ids, environment: environment)
        }
    }

    private func prepareAndDelete(ids: [UUID], environment: MaintenanceEnvironment) async throws -> Int {
        guard !ids.isEmpty,
              let manifest = try await environment.persistence.prepareSessionDeletion(ids)
        else { return 0 }
        try await removeFilesAndFinalize(manifest, environment: environment)
        return manifest.sessions.count
    }

    private func recoverPending(environment: MaintenanceEnvironment) async throws {
        for manifest in try await environment.persistence.pendingSessionDeletions() {
            try await removeFilesAndFinalize(manifest, environment: environment)
        }
    }

    private func removeFilesAndFinalize(
        _ manifest: StorageDeletionManifest,
        environment: MaintenanceEnvironment
    ) async throws {
        // Tombstoned jobs cannot run again, even if an unavailable disk delays physical cleanup.
        await environment.storageCoordinator.mediaRemoved(manifest.fileURLs, manifest.sessions, [])
        _ = try await environment.fileStorage.removeFilesStrict(manifest.fileURLs)
        try await environment.persistence.finalizeSessionDeletion(manifest.id)
    }

    private func serialized<T: Sendable>(
        environment: MaintenanceEnvironment,
        operation: () async throws -> T
    ) async throws -> T {
        await acquire()
        let lease = await environment.storageCoordinator.beginMaintenance()
        do {
            let result = try await operation()
            try await environment.storageCoordinator.endMaintenance(lease)
            release()
            return result
        } catch {
            try? await environment.storageCoordinator.endMaintenance(lease)
            release()
            throw error
        }
    }

    private func acquire() async {
        guard isRunning else {
            isRunning = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        if waiters.isEmpty {
            isRunning = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}
