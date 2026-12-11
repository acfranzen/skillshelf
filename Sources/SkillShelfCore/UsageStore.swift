import Foundation
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum UsageSignalKind: String, Codable, Sendable, CaseIterable, Hashable {
    case skillTool = "skill_tool"
    case slashCommand = "slash_command"
    case codexSkillTag = "codex_skill_tag"
    case cursorAttached = "cursor_attached"
    case skillMdRead = "skill_md_read"
    case hook = "hook"

    public var label: String {
        switch self {
        case .skillTool: return "Skill tool"
        case .slashCommand: return "Slash command"
        case .codexSkillTag: return "Codex skill"
        case .cursorAttached: return "Attached skill"
        case .skillMdRead: return "SKILL.md read"
        case .hook: return "Hook"
        }
    }
}

public enum UsageConfidence: String, Codable, Sendable, CaseIterable, Hashable {
    case high
    case medium
}

public enum UsageTimeRange: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case last7Days = "7d"
    case last30Days = "30d"
    case allTime = "all"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .last7Days: return "7d"
        case .last30Days: return "30d"
        case .allTime: return "All"
        }
    }

    public var days: Int? {
        switch self {
        case .last7Days: return 7
        case .last30Days: return 30
        case .allTime: return nil
        }
    }

    /// Returns the local start-of-day boundary for an inclusive `days`-day calendar window
    /// ending today (so `days == 7` starts at local midnight 6 days ago and includes today).
    public static func calendarWindowStart(
        days: Int,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        let clamped = max(1, days)
        let startOfToday = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(clamped - 1), to: startOfToday) ?? startOfToday
    }

    public func cutoffDate(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let days else { return nil }
        return Self.calendarWindowStart(days: days, now: now, calendar: calendar)
    }

    public func cutoffISO(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let cutoff = cutoffDate(now: now, calendar: calendar) else { return nil }
        return UsageDateFormat.isoString(from: cutoff)
    }
}

public enum UsageDateFormat {
    public static func isoString(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    public static func parseISO(_ raw: String) -> Date? {
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = frac.date(from: raw) { return d }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: raw)
    }

    /// Normalizes ISO-8601 timestamps to UTC with millisecond precision so SQLite lexicographic
    /// string comparisons (`>=`, `ORDER BY`, `MAX`) remain accurate across harnesses.
    public static func normalizeISO(_ raw: String?, fallback: Date) -> String {
        if let raw, !raw.isEmpty, let parsed = parseISO(raw) {
            return isoString(from: parsed)
        }
        return isoString(from: fallback)
    }
}

public struct SkillInvocationRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var skillSlug: String
    public var rawSkillName: String
    public var harness: String
    public var invokedAt: String
    public var sessionId: String?
    public var projectPath: String?
    public var sourcePath: String
    public var sourceOffset: Int64
    public var signalKind: UsageSignalKind
    public var confidence: UsageConfidence
    public var sourceEventId: String?

    public init(
        id: String,
        skillSlug: String,
        rawSkillName: String,
        harness: String,
        invokedAt: String,
        sessionId: String? = nil,
        projectPath: String? = nil,
        sourcePath: String,
        sourceOffset: Int64,
        signalKind: UsageSignalKind,
        confidence: UsageConfidence,
        sourceEventId: String? = nil
    ) {
        self.id = id
        self.skillSlug = skillSlug
        self.rawSkillName = rawSkillName
        self.harness = harness
        self.invokedAt = invokedAt
        self.sessionId = sessionId
        self.projectPath = projectPath
        self.sourcePath = sourcePath
        self.sourceOffset = sourceOffset
        self.signalKind = signalKind
        self.confidence = confidence
        self.sourceEventId = sourceEventId
    }

    public static func deterministicId(
        harness: String,
        sessionId: String?,
        eventAnchor: String,
        skillSlug: String
    ) -> String {
        let payload = "skillshelf.usage.v1\0\(harness)\0\(sessionId ?? "")\0\(eventAnchor)\0\(skillSlug.lowercased())"
        return String(PathUtils.sha256Hex(Data(payload.utf8)).prefix(32))
    }
}

public struct UsageScanCursor: Codable, Sendable, Hashable {
    public var filePath: String
    public var harness: String
    public var inode: UInt64
    public var byteOffset: Int64
    public var fileSize: Int64
    public var mtimeNs: Int64
    public var parserVersion: Int
    public var lastScannedAt: String

    public init(
        filePath: String,
        harness: String,
        inode: UInt64,
        byteOffset: Int64,
        fileSize: Int64,
        mtimeNs: Int64,
        parserVersion: Int,
        lastScannedAt: String
    ) {
        self.filePath = filePath
        self.harness = harness
        self.inode = inode
        self.byteOffset = byteOffset
        self.fileSize = fileSize
        self.mtimeNs = mtimeNs
        self.parserVersion = parserVersion
        self.lastScannedAt = lastScannedAt
    }
}

public struct SkillUsageSummary: Codable, Sendable, Hashable {
    public var skillSlug: String
    public var totalCount: Int
    public var byHarness: [String: Int]
    public var lastUsedAt: String?
    public var firstUsedAt: String?

    public init(
        skillSlug: String,
        totalCount: Int,
        byHarness: [String: Int] = [:],
        lastUsedAt: String? = nil,
        firstUsedAt: String? = nil
    ) {
        self.skillSlug = skillSlug
        self.totalCount = totalCount
        self.byHarness = byHarness
        self.lastUsedAt = lastUsedAt
        self.firstUsedAt = firstUsedAt
    }

    public func count(forHarness key: String) -> Int {
        byHarness[key] ?? 0
    }
}

public struct UsageDailyBucket: Codable, Sendable, Hashable, Identifiable {
    public var id: String { dayKey }
    /// Local calendar day key in `YYYY-MM-DD` format.
    public var dayKey: String
    /// Display label such as `Dec 10`.
    public var label: String
    public var totalCount: Int
    public var byHarness: [String: Int]

    public init(
        dayKey: String,
        label: String,
        totalCount: Int = 0,
        byHarness: [String: Int] = [:]
    ) {
        self.dayKey = dayKey
        self.label = label
        self.totalCount = totalCount
        self.byHarness = byHarness
    }
}

public struct UsageIndexStatus: Codable, Sendable, Hashable {
    public var databasePath: String
    public var totalInvocations: Int
    public var uniqueSkills: Int
    public var indexedFiles: Int
    public var byHarness: [String: Int]
    public var lastIndexedAt: String?

    public init(
        databasePath: String,
        totalInvocations: Int = 0,
        uniqueSkills: Int = 0,
        indexedFiles: Int = 0,
        byHarness: [String: Int] = [:],
        lastIndexedAt: String? = nil
    ) {
        self.databasePath = databasePath
        self.totalInvocations = totalInvocations
        self.uniqueSkills = uniqueSkills
        self.indexedFiles = indexedFiles
        self.byHarness = byHarness
        self.lastIndexedAt = lastIndexedAt
    }
}

public enum UsageStoreError: Error, LocalizedError, Sendable {
    case openFailed(String)
    case prepareFailed(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let msg): return "Failed to open usage database: \(msg)"
        case .prepareFailed(let msg): return "Failed to prepare SQL statement: \(msg)"
        case .executionFailed(let msg): return "SQLite execution failed: \(msg)"
        }
    }
}

public final class UsageStore: @unchecked Sendable {
    public static let schemaVersion = 1

    public let databasePath: String
    private let lock = NSLock()
    private var db: OpaquePointer?

    public init(databasePath: String) {
        self.databasePath = databasePath
    }

    public convenience init(store: ShelfStore) {
        self.init(databasePath: store.usageDatabasePath)
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close_v2(db)
            self.db = nil
        }
        lock.unlock()
    }

    public func ensureSchema() throws {
        try withDatabase { db in
            _ = db
        }
    }

    public func loadAllCursors() throws -> [String: UsageScanCursor] {
        try withDatabase { db in
            let sql = """
            SELECT file_path, harness, inode, byte_offset, file_size, mtime_ns, parser_version, last_scanned_at
            FROM scan_cursors
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            var out: [String: UsageScanCursor] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let path = Self.columnText(stmt, 0) ?? ""
                let harness = Self.columnText(stmt, 1) ?? ""
                let inode = UInt64(bitPattern: sqlite3_column_int64(stmt, 2))
                let byteOffset = sqlite3_column_int64(stmt, 3)
                let fileSize = sqlite3_column_int64(stmt, 4)
                let mtimeNs = sqlite3_column_int64(stmt, 5)
                let parserVersion = Int(sqlite3_column_int(stmt, 6))
                let lastScannedAt = Self.columnText(stmt, 7) ?? ""
                out[path] = UsageScanCursor(
                    filePath: path,
                    harness: harness,
                    inode: inode,
                    byteOffset: byteOffset,
                    fileSize: fileSize,
                    mtimeNs: mtimeNs,
                    parserVersion: parserVersion,
                    lastScannedAt: lastScannedAt
                )
            }
            return out
        }
    }

    public func loadCursor(for filePath: String) throws -> UsageScanCursor? {
        try withDatabase { db in
            let sql = """
            SELECT file_path, harness, inode, byte_offset, file_size, mtime_ns, parser_version, last_scanned_at
            FROM scan_cursors
            WHERE file_path = ?1
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            Self.bindText(stmt, 1, filePath)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            return UsageScanCursor(
                filePath: Self.columnText(stmt, 0) ?? filePath,
                harness: Self.columnText(stmt, 1) ?? "",
                inode: UInt64(bitPattern: sqlite3_column_int64(stmt, 2)),
                byteOffset: sqlite3_column_int64(stmt, 3),
                fileSize: sqlite3_column_int64(stmt, 4),
                mtimeNs: sqlite3_column_int64(stmt, 5),
                parserVersion: Int(sqlite3_column_int(stmt, 6)),
                lastScannedAt: Self.columnText(stmt, 7) ?? ""
            )
        }
    }

    public func commitFileBatch(
        _ batches: [(cursor: UsageScanCursor, invocations: [SkillInvocationRecord], replaceExistingForFile: Bool)]
    ) throws {
        guard !batches.isEmpty else { return }
        try withDatabase { db in
            try Self.exec(db, "BEGIN IMMEDIATE")
            do {
                var deleteStmt: OpaquePointer?
                var insertInvocationStmt: OpaquePointer?
                var upsertCursorStmt: OpaquePointer?
                defer {
                    sqlite3_finalize(deleteStmt)
                    sqlite3_finalize(insertInvocationStmt)
                    sqlite3_finalize(upsertCursorStmt)
                }

                let deleteSQL = "DELETE FROM skill_invocations WHERE source_path = ?1"
                guard sqlite3_prepare_v2(db, deleteSQL, -1, &deleteStmt, nil) == SQLITE_OK else {
                    throw UsageStoreError.prepareFailed(Self.errorMessage(db))
                }

                let insertSQL = """
                INSERT OR IGNORE INTO skill_invocations (
                    id, skill_slug, raw_skill_name, harness, invoked_at,
                    session_id, project_path, source_path, source_offset,
                    signal_kind, confidence, source_event_id
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
                """
                guard sqlite3_prepare_v2(db, insertSQL, -1, &insertInvocationStmt, nil) == SQLITE_OK else {
                    throw UsageStoreError.prepareFailed(Self.errorMessage(db))
                }

                let cursorSQL = """
                INSERT OR REPLACE INTO scan_cursors (
                    file_path, harness, inode, byte_offset, file_size,
                    mtime_ns, parser_version, last_scanned_at
                ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                """
                guard sqlite3_prepare_v2(db, cursorSQL, -1, &upsertCursorStmt, nil) == SQLITE_OK else {
                    throw UsageStoreError.prepareFailed(Self.errorMessage(db))
                }

                for item in batches {
                    if item.replaceExistingForFile {
                        sqlite3_reset(deleteStmt)
                        sqlite3_clear_bindings(deleteStmt)
                        Self.bindText(deleteStmt, 1, item.cursor.filePath)
                        guard sqlite3_step(deleteStmt) == SQLITE_DONE else {
                            throw UsageStoreError.executionFailed(Self.errorMessage(db))
                        }
                    }

                    for rec in item.invocations {
                        sqlite3_reset(insertInvocationStmt)
                        sqlite3_clear_bindings(insertInvocationStmt)
                        Self.bindText(insertInvocationStmt, 1, rec.id)
                        Self.bindText(insertInvocationStmt, 2, rec.skillSlug.lowercased())
                        Self.bindText(insertInvocationStmt, 3, rec.rawSkillName)
                        Self.bindText(insertInvocationStmt, 4, rec.harness)
                        Self.bindText(insertInvocationStmt, 5, rec.invokedAt)
                        Self.bindOptionalText(insertInvocationStmt, 6, rec.sessionId)
                        Self.bindOptionalText(insertInvocationStmt, 7, rec.projectPath)
                        Self.bindText(insertInvocationStmt, 8, rec.sourcePath)
                        sqlite3_bind_int64(insertInvocationStmt, 9, rec.sourceOffset)
                        Self.bindText(insertInvocationStmt, 10, rec.signalKind.rawValue)
                        Self.bindText(insertInvocationStmt, 11, rec.confidence.rawValue)
                        Self.bindOptionalText(insertInvocationStmt, 12, rec.sourceEventId)
                        guard sqlite3_step(insertInvocationStmt) == SQLITE_DONE else {
                            throw UsageStoreError.executionFailed(Self.errorMessage(db))
                        }
                    }

                    sqlite3_reset(upsertCursorStmt)
                    sqlite3_clear_bindings(upsertCursorStmt)
                    Self.bindText(upsertCursorStmt, 1, item.cursor.filePath)
                    Self.bindText(upsertCursorStmt, 2, item.cursor.harness)
                    sqlite3_bind_int64(upsertCursorStmt, 3, Int64(bitPattern: item.cursor.inode))
                    sqlite3_bind_int64(upsertCursorStmt, 4, item.cursor.byteOffset)
                    sqlite3_bind_int64(upsertCursorStmt, 5, item.cursor.fileSize)
                    sqlite3_bind_int64(upsertCursorStmt, 6, item.cursor.mtimeNs)
                    sqlite3_bind_int(upsertCursorStmt, 7, Int32(item.cursor.parserVersion))
                    Self.bindText(upsertCursorStmt, 8, item.cursor.lastScannedAt)
                    guard sqlite3_step(upsertCursorStmt) == SQLITE_DONE else {
                        throw UsageStoreError.executionFailed(Self.errorMessage(db))
                    }
                }

                try Self.exec(db, "COMMIT")
            } catch {
                try? Self.exec(db, "ROLLBACK")
                throw error
            }
        }
    }

    public func insertInvocation(_ rec: SkillInvocationRecord) throws {
        try withDatabase { db in
            let sql = """
            INSERT OR IGNORE INTO skill_invocations (
                id, skill_slug, raw_skill_name, harness, invoked_at,
                session_id, project_path, source_path, source_offset,
                signal_kind, confidence, source_event_id
            ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            Self.bindText(stmt, 1, rec.id)
            Self.bindText(stmt, 2, rec.skillSlug.lowercased())
            Self.bindText(stmt, 3, rec.rawSkillName)
            Self.bindText(stmt, 4, rec.harness)
            Self.bindText(stmt, 5, rec.invokedAt)
            Self.bindOptionalText(stmt, 6, rec.sessionId)
            Self.bindOptionalText(stmt, 7, rec.projectPath)
            Self.bindText(stmt, 8, rec.sourcePath)
            sqlite3_bind_int64(stmt, 9, rec.sourceOffset)
            Self.bindText(stmt, 10, rec.signalKind.rawValue)
            Self.bindText(stmt, 11, rec.confidence.rawValue)
            Self.bindOptionalText(stmt, 12, rec.sourceEventId)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw UsageStoreError.executionFailed(Self.errorMessage(db))
            }
        }
    }

    public func setLastIndexedAt(_ isoTimestamp: String) throws {
        try withDatabase { db in
            let sql = "INSERT OR REPLACE INTO schema_meta (key, value) VALUES ('last_indexed_at', ?1)"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }
            Self.bindText(stmt, 1, isoTimestamp)
            guard sqlite3_step(stmt) == SQLITE_DONE else {
                throw UsageStoreError.executionFailed(Self.errorMessage(db))
            }
        }
    }

    public func resetAll() throws {
        try withDatabase { db in
            try Self.exec(db, "BEGIN IMMEDIATE")
            do {
                try Self.exec(db, "DELETE FROM skill_invocations")
                try Self.exec(db, "DELETE FROM scan_cursors")
                try Self.exec(db, "DELETE FROM schema_meta WHERE key = 'last_indexed_at'")
                try Self.exec(db, "COMMIT")
            } catch {
                try? Self.exec(db, "ROLLBACK")
                throw error
            }
        }
    }

    public func summaries(
        sinceISO: String? = nil,
        harness: String? = nil
    ) throws -> [String: SkillUsageSummary] {
        try withDatabase { db in
            var clauses: [String] = []
            if sinceISO != nil { clauses.append("invoked_at >= ?1") }
            if harness != nil { clauses.append("harness = ?2") }
            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")

            let sql = """
            SELECT skill_slug, harness, COUNT(*), MAX(invoked_at), MIN(invoked_at)
            FROM skill_invocations
            \(whereSQL)
            GROUP BY skill_slug, harness
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            if let sinceISO { Self.bindText(stmt, 1, sinceISO) }
            if let harness { Self.bindText(stmt, 2, harness) }

            var out: [String: SkillUsageSummary] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let slug = (Self.columnText(stmt, 0) ?? "").lowercased()
                let harnessKey = Self.columnText(stmt, 1) ?? ""
                let count = Int(sqlite3_column_int64(stmt, 2))
                let maxAt = Self.columnText(stmt, 3)
                let minAt = Self.columnText(stmt, 4)

                var summary = out[slug] ?? SkillUsageSummary(skillSlug: slug, totalCount: 0)
                summary.totalCount += count
                summary.byHarness[harnessKey, default: 0] += count
                if let maxAt, summary.lastUsedAt == nil || maxAt > summary.lastUsedAt! {
                    summary.lastUsedAt = maxAt
                }
                if let minAt, summary.firstUsedAt == nil || minAt < summary.firstUsedAt! {
                    summary.firstUsedAt = minAt
                }
                out[slug] = summary
            }
            return out
        }
    }

    public func summary(
        for slug: String,
        sinceISO: String? = nil,
        harness: String? = nil
    ) throws -> SkillUsageSummary {
        let normalized = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try withDatabase { db in
            var clauses = ["skill_slug = ?1"]
            if sinceISO != nil { clauses.append("invoked_at >= ?2") }
            if harness != nil { clauses.append("harness = ?3") }
            let sql = """
            SELECT harness, COUNT(*), MAX(invoked_at), MIN(invoked_at)
            FROM skill_invocations
            WHERE \(clauses.joined(separator: " AND "))
            GROUP BY harness
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            Self.bindText(stmt, 1, normalized)
            if let sinceISO { Self.bindText(stmt, 2, sinceISO) }
            if let harness { Self.bindText(stmt, 3, harness) }

            var summary = SkillUsageSummary(skillSlug: normalized, totalCount: 0)
            while sqlite3_step(stmt) == SQLITE_ROW {
                let harnessKey = Self.columnText(stmt, 0) ?? ""
                let count = Int(sqlite3_column_int64(stmt, 1))
                let maxAt = Self.columnText(stmt, 2)
                let minAt = Self.columnText(stmt, 3)
                summary.totalCount += count
                summary.byHarness[harnessKey, default: 0] += count
                if let maxAt, summary.lastUsedAt == nil || maxAt > summary.lastUsedAt! {
                    summary.lastUsedAt = maxAt
                }
                if let minAt, summary.firstUsedAt == nil || minAt < summary.firstUsedAt! {
                    summary.firstUsedAt = minAt
                }
            }
            return summary
        }
    }

    public func recentInvocations(
        for slug: String? = nil,
        harness: String? = nil,
        sinceISO: String? = nil,
        limit: Int = 50
    ) throws -> [SkillInvocationRecord] {
        try withDatabase { db in
            var clauses: [String] = []
            if slug != nil { clauses.append("skill_slug = ?1") }
            if harness != nil { clauses.append("harness = ?2") }
            if sinceISO != nil { clauses.append("invoked_at >= ?3") }
            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")

            let sql = """
            SELECT id, skill_slug, raw_skill_name, harness, invoked_at,
                   session_id, project_path, source_path, source_offset,
                   signal_kind, confidence, source_event_id
            FROM skill_invocations
            \(whereSQL)
            ORDER BY invoked_at DESC
            LIMIT ?4
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            if let slug { Self.bindText(stmt, 1, slug.lowercased()) }
            if let harness { Self.bindText(stmt, 2, harness) }
            if let sinceISO { Self.bindText(stmt, 3, sinceISO) }
            sqlite3_bind_int(stmt, 4, Int32(max(1, limit)))

            var rows: [SkillInvocationRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                rows.append(
                    SkillInvocationRecord(
                        id: Self.columnText(stmt, 0) ?? "",
                        skillSlug: Self.columnText(stmt, 1) ?? "",
                        rawSkillName: Self.columnText(stmt, 2) ?? "",
                        harness: Self.columnText(stmt, 3) ?? "",
                        invokedAt: Self.columnText(stmt, 4) ?? "",
                        sessionId: Self.columnText(stmt, 5),
                        projectPath: Self.columnText(stmt, 6),
                        sourcePath: Self.columnText(stmt, 7) ?? "",
                        sourceOffset: sqlite3_column_int64(stmt, 8),
                        signalKind: UsageSignalKind(rawValue: Self.columnText(stmt, 9) ?? "") ?? .skillMdRead,
                        confidence: UsageConfidence(rawValue: Self.columnText(stmt, 10) ?? "") ?? .medium,
                        sourceEventId: Self.columnText(stmt, 11)
                    )
                )
            }
            return rows
        }
    }

    public func dailyCounts(
        for slug: String,
        days: Int = 14,
        harness: String? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [UsageDailyBucket] {
        let clampedDays = max(1, min(90, days))
        let normalizedSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let windowStart = UsageTimeRange.calendarWindowStart(days: clampedDays, now: now, calendar: calendar)
        let queryCutoffISO = UsageDateFormat.isoString(from: windowStart)

        let keyFormatter = DateFormatter()
        keyFormatter.calendar = calendar
        keyFormatter.timeZone = calendar.timeZone
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.dateFormat = "yyyy-MM-dd"

        let labelFormatter = DateFormatter()
        labelFormatter.calendar = calendar
        labelFormatter.timeZone = calendar.timeZone
        labelFormatter.dateFormat = "MMM d"

        var bucketsByKey: [String: UsageDailyBucket] = [:]
        var orderedKeys: [String] = []
        for offset in 0..<clampedDays {
            guard let dayDate = calendar.date(byAdding: .day, value: offset, to: windowStart) else { continue }
            let key = keyFormatter.string(from: dayDate)
            orderedKeys.append(key)
            bucketsByKey[key] = UsageDailyBucket(
                dayKey: key,
                label: labelFormatter.string(from: dayDate),
                totalCount: 0,
                byHarness: [:]
            )
        }

        try withDatabase { db in
            var clauses = ["skill_slug = ?1", "invoked_at >= ?2"]
            if harness != nil { clauses.append("harness = ?3") }
            let sql = """
            SELECT invoked_at, harness
            FROM skill_invocations
            WHERE \(clauses.joined(separator: " AND "))
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            Self.bindText(stmt, 1, normalizedSlug)
            Self.bindText(stmt, 2, queryCutoffISO)
            if let harness { Self.bindText(stmt, 3, harness) }

            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let rawISO = Self.columnText(stmt, 0),
                      let date = UsageDateFormat.parseISO(rawISO)
                else { continue }
                let dayKey = keyFormatter.string(from: date)
                guard var bucket = bucketsByKey[dayKey] else { continue }
                let hKey = Self.columnText(stmt, 1) ?? ""
                bucket.totalCount += 1
                if !hKey.isEmpty {
                    bucket.byHarness[hKey, default: 0] += 1
                }
                bucketsByKey[dayKey] = bucket
            }
        }

        return orderedKeys.compactMap { bucketsByKey[$0] }
    }

    /// Returns chart buckets aligned to the exact same period as `range.cutoffISO(now:calendar:)`.
    /// - For `.last7Days` and `.last30Days`, covers the exact local calendar-day window (downsampled
    ///   evenly only if `maxBuckets` is smaller than the day count, e.g. for compact sparklines).
    /// - For `.allTime`, covers every invocation from the skill's earliest recorded day through today,
    ///   grouping into multi-day buckets when history exceeds `maxBuckets` days so totals always match.
    public func usageBuckets(
        for slug: String,
        range: UsageTimeRange,
        harness: String? = nil,
        maxBuckets: Int = 35,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> [UsageDailyBucket] {
        let bucketCap = max(1, maxBuckets)
        if let days = range.days {
            let daily = try dailyCounts(for: slug, days: days, harness: harness, now: now, calendar: calendar)
            guard daily.count > bucketCap else { return daily }
            return Self.mergeBuckets(daily, maxBuckets: bucketCap)
        }

        let normalizedSlug = slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var rows: [(date: Date, harness: String)] = []
        var earliestSkillDate: Date? = nil

        try withDatabase { db in
            let sql = """
            SELECT invoked_at, harness
            FROM skill_invocations
            WHERE skill_slug = ?1
            ORDER BY invoked_at ASC
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                throw UsageStoreError.prepareFailed(Self.errorMessage(db))
            }
            defer { sqlite3_finalize(stmt) }

            Self.bindText(stmt, 1, normalizedSlug)

            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let rawISO = Self.columnText(stmt, 0),
                      let date = UsageDateFormat.parseISO(rawISO)
                else { continue }
                if earliestSkillDate == nil || date < earliestSkillDate! {
                    earliestSkillDate = date
                }
                let hKey = Self.columnText(stmt, 1) ?? ""
                if let harness, hKey != harness { continue }
                rows.append((date: date, harness: hKey))
            }
        }

        guard let earliestDate = earliestSkillDate else {
            return try dailyCounts(for: slug, days: min(bucketCap, 30), harness: harness, now: now, calendar: calendar)
        }

        let startOfToday = calendar.startOfDay(for: now)
        let earliestDay = min(calendar.startOfDay(for: earliestDate), startOfToday)
        let minStart = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
        let spanStart = min(earliestDay, minStart)
        let spanDays = max(1, (calendar.dateComponents([.day], from: spanStart, to: startOfToday).day ?? 0) + 1)

        let daysPerBucket = max(1, Int(ceil(Double(spanDays) / Double(bucketCap))))
        let bucketCount = max(1, Int(ceil(Double(spanDays) / Double(daysPerBucket))))
        let crossYear = calendar.component(.year, from: spanStart) != calendar.component(.year, from: startOfToday)

        let keyFormatter = DateFormatter()
        keyFormatter.calendar = calendar
        keyFormatter.timeZone = calendar.timeZone
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.dateFormat = "yyyy-MM-dd"

        let monthDayFormatter = DateFormatter()
        monthDayFormatter.calendar = calendar
        monthDayFormatter.timeZone = calendar.timeZone
        monthDayFormatter.dateFormat = "MMM d"

        let monthDayYearFormatter = DateFormatter()
        monthDayYearFormatter.calendar = calendar
        monthDayYearFormatter.timeZone = calendar.timeZone
        monthDayYearFormatter.dateFormat = "MMM d, yyyy"

        let dayOnlyFormatter = DateFormatter()
        dayOnlyFormatter.calendar = calendar
        dayOnlyFormatter.timeZone = calendar.timeZone
        dayOnlyFormatter.dateFormat = "d"

        var buckets: [UsageDailyBucket] = []
        buckets.reserveCapacity(bucketCount)
        for i in 0..<bucketCount {
            let startOffset = i * daysPerBucket
            let endOffset = min(spanDays - 1, startOffset + daysPerBucket - 1)
            let bStart = calendar.date(byAdding: .day, value: startOffset, to: spanStart) ?? spanStart
            let bEnd = calendar.date(byAdding: .day, value: endOffset, to: spanStart) ?? startOfToday

            let key: String
            let label: String
            if startOffset == endOffset {
                key = keyFormatter.string(from: bStart)
                label = crossYear ? monthDayYearFormatter.string(from: bStart) : monthDayFormatter.string(from: bStart)
            } else {
                key = "\(keyFormatter.string(from: bStart))..\(keyFormatter.string(from: bEnd))"
                let sameYear = calendar.component(.year, from: bStart) == calendar.component(.year, from: bEnd)
                let sameMonth = sameYear && calendar.component(.month, from: bStart) == calendar.component(.month, from: bEnd)
                if sameMonth {
                    let yearSuffix = crossYear ? ", \(calendar.component(.year, from: bEnd))" : ""
                    label = "\(monthDayFormatter.string(from: bStart))–\(dayOnlyFormatter.string(from: bEnd))\(yearSuffix)"
                } else if sameYear {
                    let yearSuffix = crossYear ? ", \(calendar.component(.year, from: bEnd))" : ""
                    label = "\(monthDayFormatter.string(from: bStart))–\(monthDayFormatter.string(from: bEnd))\(yearSuffix)"
                } else {
                    label = "\(monthDayYearFormatter.string(from: bStart))–\(monthDayYearFormatter.string(from: bEnd))"
                }
            }

            buckets.append(UsageDailyBucket(dayKey: key, label: label, totalCount: 0, byHarness: [:]))
        }

        for row in rows {
            let rowDay = calendar.startOfDay(for: row.date)
            let dayOffset = calendar.dateComponents([.day], from: spanStart, to: rowDay).day ?? 0
            let idx = min(buckets.count - 1, max(0, dayOffset / daysPerBucket))
            buckets[idx].totalCount += 1
            if !row.harness.isEmpty {
                buckets[idx].byHarness[row.harness, default: 0] += 1
            }
        }

        return buckets
    }

    private static func mergeBuckets(_ buckets: [UsageDailyBucket], maxBuckets: Int) -> [UsageDailyBucket] {
        guard buckets.count > maxBuckets, maxBuckets > 0 else { return buckets }
        let groupSize = max(1, Int(ceil(Double(buckets.count) / Double(maxBuckets))))
        var merged: [UsageDailyBucket] = []
        var idx = 0
        while idx < buckets.count {
            let endIdx = min(buckets.count - 1, idx + groupSize - 1)
            let first = buckets[idx]
            let last = buckets[endIdx]
            var total = 0
            var byHarness: [String: Int] = [:]
            for j in idx...endIdx {
                total += buckets[j].totalCount
                for (h, c) in buckets[j].byHarness {
                    byHarness[h, default: 0] += c
                }
            }
            let key = idx == endIdx ? first.dayKey : "\(first.dayKey)..\(last.dayKey)"
            let label = idx == endIdx ? first.label : "\(first.label)–\(last.label)"
            merged.append(UsageDailyBucket(dayKey: key, label: label, totalCount: total, byHarness: byHarness))
            idx = endIdx + 1
        }
        return merged
    }

    public func indexStatus() throws -> UsageIndexStatus {
        try withDatabase { db in
            var status = UsageIndexStatus(databasePath: databasePath)

            // Total invocations & unique skills
            do {
                var stmt: OpaquePointer?
                let sql = "SELECT COUNT(*), COUNT(DISTINCT skill_slug) FROM skill_invocations"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    throw UsageStoreError.prepareFailed(Self.errorMessage(db))
                }
                defer { sqlite3_finalize(stmt) }
                if sqlite3_step(stmt) == SQLITE_ROW {
                    status.totalInvocations = Int(sqlite3_column_int64(stmt, 0))
                    status.uniqueSkills = Int(sqlite3_column_int64(stmt, 1))
                }
            }

            // Per-harness totals
            do {
                var stmt: OpaquePointer?
                let sql = "SELECT harness, COUNT(*) FROM skill_invocations GROUP BY harness"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    throw UsageStoreError.prepareFailed(Self.errorMessage(db))
                }
                defer { sqlite3_finalize(stmt) }
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let harnessKey = Self.columnText(stmt, 0) ?? ""
                    status.byHarness[harnessKey] = Int(sqlite3_column_int64(stmt, 1))
                }
            }

            // Indexed files count
            do {
                var stmt: OpaquePointer?
                let sql = "SELECT COUNT(*) FROM scan_cursors"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    throw UsageStoreError.prepareFailed(Self.errorMessage(db))
                }
                defer { sqlite3_finalize(stmt) }
                if sqlite3_step(stmt) == SQLITE_ROW {
                    status.indexedFiles = Int(sqlite3_column_int64(stmt, 0))
                }
            }

            // Last indexed timestamp
            do {
                var stmt: OpaquePointer?
                let sql = "SELECT value FROM schema_meta WHERE key = 'last_indexed_at'"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                    throw UsageStoreError.prepareFailed(Self.errorMessage(db))
                }
                defer { sqlite3_finalize(stmt) }
                if sqlite3_step(stmt) == SQLITE_ROW {
                    status.lastIndexedAt = Self.columnText(stmt, 0)
                }
            }

            return status
        }
    }

    // MARK: - SQLite Internals

    private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let handle = try openLocked()
        return try body(handle)
    }

    private func openLocked() throws -> OpaquePointer {
        if let db { return db }
        let parentDir = (databasePath as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: parentDir, withIntermediateDirectories: true)

        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(databasePath, &handle, flags, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.map { Self.errorMessage($0) } ?? "sqlite3_open_v2 returned \(rc)"
            if let handle { sqlite3_close_v2(handle) }
            throw UsageStoreError.openFailed(msg)
        }

        do {
            try Self.exec(opened, "PRAGMA journal_mode = WAL;")
            try Self.exec(opened, "PRAGMA synchronous = NORMAL;")
            try Self.exec(opened, "PRAGMA busy_timeout = 3000;")
            try Self.exec(opened, """
            CREATE TABLE IF NOT EXISTS schema_meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS scan_cursors (
                file_path TEXT PRIMARY KEY,
                harness TEXT NOT NULL,
                inode INTEGER NOT NULL,
                byte_offset INTEGER NOT NULL,
                file_size INTEGER NOT NULL,
                mtime_ns INTEGER NOT NULL,
                parser_version INTEGER NOT NULL,
                last_scanned_at TEXT NOT NULL
            );

            CREATE TABLE IF NOT EXISTS skill_invocations (
                id TEXT PRIMARY KEY,
                skill_slug TEXT NOT NULL,
                raw_skill_name TEXT NOT NULL,
                harness TEXT NOT NULL,
                invoked_at TEXT NOT NULL,
                session_id TEXT,
                project_path TEXT,
                source_path TEXT NOT NULL,
                source_offset INTEGER NOT NULL,
                signal_kind TEXT NOT NULL,
                confidence TEXT NOT NULL,
                source_event_id TEXT
            );

            CREATE INDEX IF NOT EXISTS idx_invocations_skill_harness
                ON skill_invocations(skill_slug, harness, invoked_at DESC);
            CREATE INDEX IF NOT EXISTS idx_invocations_invoked_at
                ON skill_invocations(invoked_at DESC);
            CREATE INDEX IF NOT EXISTS idx_invocations_source_path
                ON skill_invocations(source_path);
            """)
            try Self.exec(opened, "INSERT OR REPLACE INTO schema_meta (key, value) VALUES ('schema_version', '\(Self.schemaVersion)');")
        } catch {
            sqlite3_close_v2(opened)
            throw error
        }

        self.db = opened
        return opened
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) throws {
        var errPtr: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errPtr)
        if rc != SQLITE_OK {
            let msg = errPtr.map { String(cString: $0) } ?? errorMessage(db)
            sqlite3_free(errPtr)
            throw UsageStoreError.executionFailed(msg)
        }
    }

    private static func errorMessage(_ db: OpaquePointer) -> String {
        sqlite3_errmsg(db).map { String(cString: $0) } ?? "unknown sqlite error"
    }

    private static func bindText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String) {
        _ = value.withCString { cstr in
            sqlite3_bind_text(stmt, index, cstr, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        }
    }

    private static func bindOptionalText(_ stmt: OpaquePointer?, _ index: Int32, _ value: String?) {
        if let value {
            bindText(stmt, index, value)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private static func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let cstr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cstr)
    }
}
