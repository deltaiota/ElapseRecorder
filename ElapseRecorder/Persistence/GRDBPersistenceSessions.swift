import Foundation
import GRDB

nonisolated extension GRDBPersistenceStore {
    func openSession(_ session: CaptureSession) async throws {
        try await database.pool.write { db in
            try db.execute(
                sql: """
                INSERT INTO sessions
                    (id, bundle_identifier, display_name, process_identifier, started_at, ended_at, state)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    session.id.databaseID,
                    session.bundleIdentifier,
                    session.displayName,
                    Int64(session.processIdentifier),
                    session.startedAt.databaseTime,
                    session.endedAt?.databaseTime,
                    session.endedAt == nil ? CaptureSessionDatabaseState.open.rawValue : CaptureSessionDatabaseState.closed.rawValue,
                ]
            )
        }
    }

    func closeSession(_ sessionID: UUID, endedAt: Date) async throws {
        try await database.pool.write { db in
            guard try Self.sessionExists(sessionID, db: db) else {
                throw CaptureEngineError.sessionNotFound(sessionID)
            }
            if try Self.sessionIsEmpty(sessionID, db: db) {
                try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [sessionID.databaseID])
            } else {
                try db.execute(
                    sql: "UPDATE sessions SET ended_at = ?, state = 'closed' WHERE id = ?",
                    arguments: [endedAt.databaseTime, sessionID.databaseID]
                )
            }
        }
    }

    func closeOpenSessions(endedAt: Date) async throws -> Int {
        try await database.pool.write { db in
            let ids = try String.fetchAll(
                db,
                sql: "SELECT id FROM sessions WHERE state = 'open' AND started_at < ? ORDER BY started_at, id",
                arguments: [endedAt.databaseTime]
            )
            for id in ids {
                guard let sessionID = UUID(uuidString: id) else { continue }
                if try Self.sessionIsEmpty(sessionID, db: db) {
                    try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [id])
                } else {
                    try db.execute(
                        sql: "UPDATE sessions SET ended_at = ?, state = 'closed' WHERE id = ?",
                        arguments: [endedAt.databaseTime, id]
                    )
                }
            }
            return ids.count
        }
    }

    func deleteSession(_ sessionID: UUID) async throws {
        try await database.pool.write { db in
            guard try Self.sessionExists(sessionID, db: db) else {
                throw CaptureEngineError.sessionNotFound(sessionID)
            }
            try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [sessionID.databaseID])
        }
    }

    func discardMissingAssets(_ assetIDs: [UUID]) async throws -> Set<UUID> {
        guard !assetIDs.isEmpty else { return [] }
        return try await database.pool.write { db in
            var cancelled = Set<UUID>()
            // A spool asset initially shares its frame's UUID. After compaction the frame points
            // to a different asset, so only follow frames.asset_id, never match frames.id here.
            for start in stride(from: 0, to: assetIDs.count, by: 500) {
                let batch = assetIDs[start ..< min(start + 500, assetIDs.count)]
                let ids = Self.placeholders(batch.count)
                let values = StatementArguments(batch.map(\.databaseID))
                let jobs = try Row.fetchAll(db, sql: """
                SELECT DISTINCT j.id, j.asset_id FROM frames f
                JOIN segment_job_frames jf ON jf.frame_id = f.id
                JOIN segment_jobs j ON j.id = jf.job_id
                WHERE f.asset_id IN (\(ids)) AND j.state <> 'committed'
                """, arguments: values)
                for job in jobs {
                    if let id = UUID(uuidString: job["id"]) { cancelled.insert(id) }
                    try db.execute(sql: "DELETE FROM media_assets WHERE id = ?", arguments: [job["asset_id"] as String])
                }
                try db.execute(sql: "DELETE FROM media_assets WHERE id IN (\(ids))", arguments: values)
            }
            return cancelled
        }
    }

    func screenshotFileIndex() async throws -> [ScreenshotFileReference] {
        try await database.pool.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT a.id, a.path, a.byte_count,
                       (s.state = 'closed' AND a.state = 'ready' AND
                        EXISTS (SELECT 1 FROM frames f WHERE f.asset_id = a.id) AND
                        NOT EXISTS (SELECT 1 FROM segment_jobs j WHERE j.asset_id = a.id
                                    AND j.cleanup_completed_at IS NULL)) AS can_prune
                FROM media_assets a JOIN sessions s ON s.id = a.session_id
                WHERE s.state <> 'tombstoned'
                """
            ).compactMap { row in
                guard let id = UUID(uuidString: row["id"]) else { return nil }
                return ScreenshotFileReference(id: id, path: row["path"], sizeBytes: row["byte_count"], canPrune: row["can_prune"])
            }
        }
    }

    func closedSessionIDs(before cutoff: Date, bundleIdentifiers: Set<String>) async throws -> [UUID] {
        guard !bundleIdentifiers.isEmpty else { return [] }
        return try await database.pool.read { db in
            try String.fetchAll(
                db,
                sql: """
                SELECT id FROM sessions WHERE state = 'closed' AND started_at < ?
                  AND bundle_identifier IN (\(Self.placeholders(bundleIdentifiers.count)))
                """,
                arguments: [cutoff.databaseTime] + StatementArguments(bundleIdentifiers)
            ).compactMap(UUID.init(uuidString:))
        }
    }

    func screenshotPaths(sessionID: UUID) async throws -> [String] {
        try await database.pool.read { db in
            try String.fetchAll(
                db,
                sql: """
                SELECT DISTINCT a.path
                FROM media_assets a JOIN sessions s ON s.id = a.session_id
                WHERE s.state <> 'tombstoned' AND a.session_id = ?
                  AND EXISTS (SELECT 1 FROM frames f WHERE f.asset_id = a.id)
                ORDER BY a.path
                """,
                arguments: [sessionID.databaseID]
            )
        }
    }

    func screenshotPaths(bundleIdentifier: String) async throws -> [String] {
        try await database.pool.read { db in
            try String.fetchAll(
                db,
                sql: """
                SELECT DISTINCT a.path
                FROM media_assets a
                JOIN sessions s ON s.id = a.session_id
                WHERE s.state <> 'tombstoned' AND s.bundle_identifier = ?
                  AND EXISTS (SELECT 1 FROM frames f WHERE f.asset_id = a.id)
                ORDER BY a.path
                """,
                arguments: [bundleIdentifier]
            )
        }
    }

    func endedSessionsOldestFirst() async throws -> [CaptureSessionSummary] {
        try await database.pool.read { db in
            try Row.fetchAll(
                db,
                sql: Self.sessionSummarySQL + " WHERE s.state = 'closed' ORDER BY s.started_at, s.id"
            ).compactMap(Self.sessionSummary)
        }
    }

    func retentionSnapshot() async throws -> RetentionSnapshot {
        try await database.pool.read { db in
            let ended = try Row.fetchAll(
                db,
                sql: Self.sessionSummarySQL + " WHERE s.state = 'closed' ORDER BY s.started_at, s.id"
            ).compactMap(Self.sessionSummary)
            let activeSize = try Int.fetchOne(
                db,
                sql: """
                SELECT COALESCE(SUM(a.byte_count), 0)
                FROM media_assets a JOIN sessions s ON s.id = a.session_id
                WHERE s.state = 'open' AND (
                    a.state = 'ready' OR (a.kind = 'videoSegment' AND a.byte_count > 0)
                )
                """
            ) ?? 0
            let activeFrames = try Int.fetchOne(
                db,
                sql: """
                SELECT COUNT(*) FROM frames f
                JOIN sessions s ON s.id = f.session_id
                JOIN media_assets a ON a.id = f.asset_id AND a.state = 'ready'
                WHERE s.state = 'open'
                """
            ) ?? 0
            return RetentionSnapshot(
                endedSessionsOldestFirst: ended,
                activeSizeBytes: activeSize,
                activeFrameCount: activeFrames
            )
        }
    }

    func prepareSessionDeletion(_ sessionIDs: [UUID]) async throws -> StorageDeletionManifest? {
        guard !sessionIDs.isEmpty else { return nil }
        return try await database.pool.write { db -> StorageDeletionManifest? in
            let tombstoneID = UUID().databaseID
            try db.execute(
                sql: "INSERT INTO storage_deletion_tombstones (id, created_at) VALUES (?, ?)",
                arguments: [tombstoneID, Date().databaseTime]
            )
            for start in stride(from: 0, to: sessionIDs.count, by: 500) {
                let batch = sessionIDs[start ..< min(start + 500, sessionIDs.count)]
                try db.execute(sql: """
                INSERT OR IGNORE INTO storage_deletion_sessions (tombstone_id, session_id)
                SELECT ?, id FROM sessions WHERE state = 'closed' AND id IN (\(Self.placeholders(batch.count)))
                """, arguments: [tombstoneID] + StatementArguments(batch.map(\.databaseID)))
            }
            try db.execute(sql: """
            UPDATE sessions SET state = 'tombstoned'
            WHERE id IN (SELECT session_id FROM storage_deletion_sessions WHERE tombstone_id = ?)
            """, arguments: [tombstoneID])
            guard db.changesCount > 0 else {
                try db.execute(sql: "DELETE FROM storage_deletion_tombstones WHERE id = ?", arguments: [tombstoneID])
                return nil
            }
            // Record the exact assets across all past capture locations. A segment's final path
            // is already in media_assets; its in-progress path belongs to the job.
            try db.execute(sql: """
            INSERT OR IGNORE INTO storage_deletion_files (tombstone_id, path)
            SELECT d.tombstone_id, a.path FROM storage_deletion_sessions d
            JOIN media_assets a ON a.session_id = d.session_id WHERE d.tombstone_id = ?
            UNION ALL
            SELECT d.tombstone_id, j.partial_path FROM storage_deletion_sessions d
            JOIN segment_jobs j ON j.session_id = d.session_id WHERE d.tombstone_id = ?
            """, arguments: [tombstoneID, tombstoneID])
            return try Self.deletionManifest(id: tombstoneID, db: db)
        }
    }

    func pendingSessionDeletions() async throws -> [StorageDeletionManifest] {
        try await database.pool.read { db in
            let ids = try String.fetchAll(
                db,
                sql: "SELECT id FROM storage_deletion_tombstones ORDER BY created_at, id"
            )
            return try ids.compactMap { try Self.deletionManifest(id: $0, db: db) }
        }
    }

    func finalizeSessionDeletion(_ tombstoneID: UUID) async throws {
        try await database.pool.write { db in
            try db.execute(sql: """
            DELETE FROM sessions WHERE state = 'tombstoned'
              AND id IN (SELECT session_id FROM storage_deletion_sessions WHERE tombstone_id = ?)
            """, arguments: [tombstoneID.databaseID])
            try db.execute(
                sql: "DELETE FROM storage_deletion_tombstones WHERE id = ?",
                arguments: [tombstoneID.databaseID]
            )
        }
    }
}
