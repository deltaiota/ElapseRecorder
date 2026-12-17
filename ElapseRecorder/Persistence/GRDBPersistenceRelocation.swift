import Foundation
import GRDB

nonisolated extension GRDBPersistenceStore {
    /// Plan once per asset, not once per screenshot: a single movie can back thousands of frames.
    /// Older sessions may span multiple capture roots after a previous new-captures-only change.
    func captureFilesForMove(to root: URL) async throws -> [CaptureFileTransfer.File] {
        try await database.pool.read { db in
            let cursor = try Row.fetchCursor(db, sql: """
            SELECT a.path, a.kind, a.window_id, a.session_id, s.bundle_identifier, j.partial_path,
                   CASE WHEN j.state = 'published' OR (a.state = 'ready' AND
                       EXISTS (SELECT 1 FROM frames f WHERE f.asset_id = a.id)) THEN 1 ELSE 0 END AS required
            FROM media_assets a JOIN sessions s ON s.id = a.session_id
            LEFT JOIN segment_jobs j ON j.asset_id = a.id
            WHERE s.state <> 'tombstoned'
            """)
            var files: [CaptureFileTransfer.File] = []
            while let row = try cursor.next() {
                let bundle: String = row["bundle_identifier"]
                let sessionID: String = row["session_id"]
                let session = "\(bundle)/\(sessionID)/"
                let fallback = row["kind"] as String == MediaAssetKind.videoSegment.rawValue
                    ? "Media/Segments/" : "Spool/\(row["window_id"] as String)/"
                func append(_ path: String, required: Bool) throws {
                    let source = URL(filePath: path, directoryHint: .notDirectory)
                    let suffix: String
                    if let match = path.range(of: "/" + session, options: .backwards) {
                        suffix = String(path[match.upperBound...])
                    } else {
                        // Imports need not have been stored in the current session layout.
                        suffix = fallback + source.lastPathComponent
                    }
                    let destination = root.appending(path: session + suffix, directoryHint: .notDirectory)
                    guard source.path(percentEncoded: false) == path,
                          !bundle.contains("/"), !["", ".", ".."].contains(bundle),
                          UUID(uuidString: sessionID) != nil,
                          !suffix.split(separator: "/").contains("..")
                    else { throw CocoaError(.fileReadInvalidFileName, userInfo: [NSFilePathErrorKey: path]) }
                    guard destination.path(percentEncoded: false) != path else { return }
                    files.append(.init(source: source, destination: destination, required: required))
                }
                try append(row["path"], required: row["required"])
                // An unstarted job has paths but no movie yet. Both names must be reserved
                // before it can safely resume in the new directory.
                if let partial: String = row["partial_path"] { try append(partial, required: false) }
            }
            return files
        }
    }

    func commitCaptureMove(_ files: [CaptureFileTransfer.File], to root: URL) async throws {
        guard !files.isEmpty else { return }
        try await database.pool.write { db in
            // The temporary index keeps the unindexed spool_path column to a single pass,
            // without expanding one SQL parameter per frame or matching paths with LIKE.
            try db.execute(sql: "CREATE TEMP TABLE capture_moves (source TEXT PRIMARY KEY, destination TEXT NOT NULL UNIQUE) WITHOUT ROWID")
            let insert = try db.makeStatement(sql: "INSERT INTO capture_moves VALUES (?, ?)")
            for file in files {
                try insert.execute(arguments: [file.source.path(percentEncoded: false), file.destination.path(percentEncoded: false)])
            }
            try db.execute(sql: """
            UPDATE media_assets SET path = m.destination FROM capture_moves m WHERE path = m.source;
            UPDATE segment_jobs SET final_path = m.destination FROM capture_moves m WHERE final_path = m.source;
            UPDATE segment_jobs SET partial_path = m.destination FROM capture_moves m WHERE partial_path = m.source;
            """)
            // After segment cleanup, a frame retains its original spool name but no longer has
            // a spool asset. Rebase that historical reference without trying to copy a deleted file.
            let prefix = root.path == "/" ? "/" : root.path + "/"
            try db.execute(sql: """
            UPDATE frames AS f SET spool_path = COALESCE(
                (SELECT destination FROM capture_moves WHERE source = f.spool_path),
                ? || s.bundle_identifier || substr(f.spool_path, instr(f.spool_path, '/' || f.session_id || '/'))
            )
            FROM sessions s WHERE f.session_id = s.id AND s.state <> 'tombstoned' AND (
                f.spool_path IN (SELECT source FROM capture_moves) OR
                (f.asset_frame_index IS NOT NULL AND instr(f.spool_path, '/' || f.session_id || '/') > 0
                 AND instr(f.spool_path, ? || s.bundle_identifier || '/' || f.session_id || '/') <> 1)
            )
            """, arguments: [prefix, prefix])
            try db.execute(sql: "DROP TABLE capture_moves")
        }
    }
}
