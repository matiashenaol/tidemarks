import Foundation
import SQLite3

public struct SyncHistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var startedAt: Date
    public var completedAt: Date
    public var sources: [SourceID]
    public var isFirstSync: Bool
    public var statsBySource: [SourceID: OpStats]
    public var conflictsUnresolved: Int
    public var conflictsResolved: Int
    public var success: Bool
    public var errorMessage: String?

    public init(
        id: String = UUID().uuidString,
        startedAt: Date = Date(),
        completedAt: Date = Date(),
        sources: [SourceID],
        isFirstSync: Bool,
        statsBySource: [SourceID: OpStats],
        conflictsUnresolved: Int = 0,
        conflictsResolved: Int = 0,
        success: Bool = true,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.sources = sources
        self.isFirstSync = isFirstSync
        self.statsBySource = statsBySource
        self.conflictsUnresolved = conflictsUnresolved
        self.conflictsResolved = conflictsResolved
        self.success = success
        self.errorMessage = errorMessage
    }

    public var totalOperations: Int {
        statsBySource.values.reduce(0) { $0 + $1.total }
    }
}

public struct BackupRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var source: SourceID
    public var filePath: String
    public var createdAt: Date
    public var bookmarkCount: Int
    public var syncID: String

    public init(
        id: String = UUID().uuidString,
        source: SourceID,
        filePath: String,
        createdAt: Date = Date(),
        bookmarkCount: Int,
        syncID: String
    ) {
        self.id = id
        self.source = source
        self.filePath = filePath
        self.createdAt = createdAt
        self.bookmarkCount = bookmarkCount
        self.syncID = syncID
    }
}

public enum StateStoreError: LocalizedError {
    case openFailed(String)
    case queryFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .openFailed(m): return "Could not open state database: \(m)"
        case let .queryFailed(m): return "Database error: \(m)"
        }
    }
}

/// Local SQLite store for Tidemarks state (identity maps, base snapshot, history, conflicts, backups).
/// Never stores anything outside Application Support (or the test directory passed to `init`).
public final class StateStore {
    public let databaseURL: URL
    private var db: OpaquePointer?
    private let lock = NSRecursiveLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public static func defaultDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("Tidemarks", isDirectory: true)
    }

    public init(directory: URL? = nil) throws {
        let dir = directory ?? StateStore.defaultDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.databaseURL = dir.appendingPathComponent("state.sqlite")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec

        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if sqlite3_open_v2(databaseURL.path, &db, flags, nil) != SQLITE_OK {
            let msg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            throw StateStoreError.openFailed(msg)
        }
        try exec("PRAGMA busy_timeout = 5000;")
        try exec("PRAGMA journal_mode = WAL;")
        try exec("PRAGMA foreign_keys = ON;")
        try migrate()
    }

    deinit {
        lock.lock()
        defer { lock.unlock() }
        if let db { sqlite3_close(db) }
    }

    private func migrate() throws {
        try exec("""
        CREATE TABLE IF NOT EXISTS kv (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS identity_maps (
            source TEXT NOT NULL,
            tid TEXT NOT NULL,
            native_id TEXT NOT NULL,
            PRIMARY KEY (source, tid),
            UNIQUE (source, native_id)
        );
        CREATE TABLE IF NOT EXISTS sync_history (
            id TEXT PRIMARY KEY,
            completed_at REAL NOT NULL,
            payload TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS conflicts (
            id TEXT PRIMARY KEY,
            tid TEXT NOT NULL,
            severity TEXT NOT NULL,
            resolved INTEGER NOT NULL DEFAULT 0,
            detected_at REAL NOT NULL,
            payload TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS backups (
            id TEXT PRIMARY KEY,
            source TEXT NOT NULL,
            created_at REAL NOT NULL,
            payload TEXT NOT NULL
        );
        """)
    }

    // MARK: - Base Snapshot

    public func loadBaseTree() throws -> CanonTree? {
        guard let json = try getKV("base_tree"), let data = json.data(using: .utf8) else { return nil }
        return try decoder.decode(CanonTree.self, from: data)
    }

    public func saveBaseTree(_ tree: CanonTree) throws {
        let data = try encoder.encode(tree)
        try setKV("base_tree", String(decoding: data, as: UTF8.self))
    }

    // MARK: - Identity Maps

    public func loadIdentityMap(for source: SourceID) throws -> IdentityMap {
        lock.lock()
        defer { lock.unlock() }
        var map = IdentityMap()
        let sql = "SELECT tid, native_id FROM identity_maps WHERE source = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, source.rawValue)
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c1 = sqlite3_column_text(stmt, 0), let c2 = sqlite3_column_text(stmt, 1) {
                map.link(tid: String(cString: c1), native: String(cString: c2))
            }
        }
        return map
    }

    public func saveIdentityMap(_ map: IdentityMap, for source: SourceID) throws {
        lock.lock()
        defer { lock.unlock() }
        try inTransaction {
            try self.deleteRows(sql: "DELETE FROM identity_maps WHERE source = ?;", arg: source.rawValue)
            let sql = "INSERT INTO identity_maps (source, tid, native_id) VALUES (?, ?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw StateStoreError.queryFailed(self.lastError())
            }
            defer { sqlite3_finalize(stmt) }
            for (tid, native) in map.tidToNative {
                sqlite3_reset(stmt)
                self.bindText(stmt, 1, source.rawValue)
                self.bindText(stmt, 2, tid)
                self.bindText(stmt, 3, native)
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw StateStoreError.queryFailed(self.lastError())
                }
            }
        }
    }

    // MARK: - History

    public func appendHistory(_ entry: SyncHistoryEntry) throws {
        lock.lock()
        defer { lock.unlock() }
        let data = try encoder.encode(entry)
        let json = String(decoding: data, as: UTF8.self)
        let sql = "INSERT OR REPLACE INTO sync_history (id, completed_at, payload) VALUES (?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, entry.id)
        sqlite3_bind_double(stmt, 2, entry.completedAt.timeIntervalSince1970)
        bindText(stmt, 3, json)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StateStoreError.queryFailed(lastError()) }
    }

    public func loadHistory(limit: Int = 50) throws -> [SyncHistoryEntry] {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT payload FROM sync_history ORDER BY completed_at DESC LIMIT ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var out: [SyncHistoryEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0), let data = String(cString: c).data(using: .utf8) {
                out.append(try decoder.decode(SyncHistoryEntry.self, from: data))
            }
        }
        return out
    }

    // MARK: - Conflicts

    public func recordConflicts(_ conflicts: [SyncConflict]) throws {
        guard !conflicts.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        try inTransaction {
            let sql = "INSERT OR REPLACE INTO conflicts (id, tid, severity, resolved, detected_at, payload) VALUES (?, ?, ?, ?, ?, ?);"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(self.db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw StateStoreError.queryFailed(self.lastError())
            }
            defer { sqlite3_finalize(stmt) }
            for c in conflicts {
                let data = try self.encoder.encode(c)
                sqlite3_reset(stmt)
                self.bindText(stmt, 1, c.id)
                self.bindText(stmt, 2, c.tidemarksID)
                self.bindText(stmt, 3, c.severity.rawValue)
                sqlite3_bind_int(stmt, 4, c.severity == .resolved ? 1 : 0)
                sqlite3_bind_double(stmt, 5, c.detectedAt.timeIntervalSince1970)
                self.bindText(stmt, 6, String(decoding: data, as: UTF8.self))
                guard sqlite3_step(stmt) == SQLITE_DONE else {
                    throw StateStoreError.queryFailed(self.lastError())
                }
            }
        }
    }

    public func loadConflicts(includeResolved: Bool = true) throws -> [SyncConflict] {
        lock.lock()
        defer { lock.unlock() }
        let sql = includeResolved
            ? "SELECT payload FROM conflicts ORDER BY detected_at DESC;"
            : "SELECT payload FROM conflicts WHERE resolved = 0 ORDER BY detected_at DESC;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        var out: [SyncConflict] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0), let data = String(cString: c).data(using: .utf8) {
                out.append(try decoder.decode(SyncConflict.self, from: data))
            }
        }
        return out
    }

    public func markConflictResolved(id: String, resolution: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let all = try loadConflicts(includeResolved: true)
        guard var conflict = all.first(where: { $0.id == id }) else { return }
        conflict.severity = .resolved
        conflict.resolution = resolution
        let data = try encoder.encode(conflict)
        let sql = "UPDATE conflicts SET severity = 'resolved', resolved = 1, payload = ? WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, String(decoding: data, as: UTF8.self))
        bindText(stmt, 2, id)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StateStoreError.queryFailed(lastError()) }
    }

    // MARK: - Backups

    public func recordBackup(_ backup: BackupRecord) throws {
        lock.lock()
        defer { lock.unlock() }
        let data = try encoder.encode(backup)
        let sql = "INSERT OR REPLACE INTO backups (id, source, created_at, payload) VALUES (?, ?, ?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, backup.id)
        bindText(stmt, 2, backup.source.rawValue)
        sqlite3_bind_double(stmt, 3, backup.createdAt.timeIntervalSince1970)
        bindText(stmt, 4, String(decoding: data, as: UTF8.self))
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StateStoreError.queryFailed(lastError()) }
    }

    public func loadBackups(limit: Int = 100) throws -> [BackupRecord] {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT payload FROM backups ORDER BY created_at DESC LIMIT ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        var out: [BackupRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 0), let data = String(cString: c).data(using: .utf8) {
                out.append(try decoder.decode(BackupRecord.self, from: data))
            }
        }
        return out
    }

    // MARK: - Settings KV

    public func getKV(_ key: String) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        let sql = "SELECT value FROM kv WHERE key = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        if sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) {
            return String(cString: c)
        }
        return nil
    }

    public func setKV(_ key: String, _ value: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let sql = "INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, key)
        bindText(stmt, 2, value)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StateStoreError.queryFailed(lastError()) }
    }

    /// Resets sync state (base tree & identity maps) while keeping backups intact.
    public func resetSyncState() throws {
        lock.lock()
        defer { lock.unlock() }
        try inTransaction {
            try self.exec("DELETE FROM identity_maps;")
            try self.exec("DELETE FROM kv WHERE key = 'base_tree';")
        }
    }

    // MARK: - SQLite helpers

    private func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &err) != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? lastError()
            sqlite3_free(err)
            throw StateStoreError.queryFailed(msg)
        }
    }

    private func deleteRows(sql: String, arg: String) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StateStoreError.queryFailed(lastError())
        }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, 1, arg)
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StateStoreError.queryFailed(lastError()) }
    }

    private func inTransaction(_ body: () throws -> Void) throws {
        try exec("BEGIN IMMEDIATE;")
        do {
            try body()
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    private func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, index, value, -1, transient)
    }

    private func lastError() -> String {
        db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
    }
}
