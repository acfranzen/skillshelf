import Foundation
import Testing
@testable import SkillShelfCore

struct UsageScannerTests {
    @Test("Parses unified Claude (Desktop Code, CLI, Cowork), Codex, Cursor, and Antigravity transcripts with deduplication")
    func indexesAllPrimaryHarnessesAccurately() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("skillshelf-usage-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let home = tempDir.resolvingSymlinksInPath().path
        let store = ShelfStore(userHome: home, skillemetryHome: "\(home)/.skillemetry")
        let usageStore = UsageStore(store: store)
        let scanner = UsageLogScanner(shelfStore: store, usageStore: usageStore)

        // 1. Claude transcript: Desktop Code Skill tool, CLI /bro slash command (+ dead-end sibling), and /clear built-in command
        let claudeDir = "\(home)/.claude/projects/-Users-test-repo"
        try fm.createDirectory(atPath: claudeDir, withIntermediateDirectories: true)
        let claudeFile = "\(claudeDir)/session-claude-1.jsonl"
        let claudeLines = [
            // Skill tool invocation from Claude Desktop Code tab
            #"{"type":"assistant","entrypoint":"claude-desktop","uuid":"u1","parentUuid":"p0","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:00:00.000Z","message":{"content":[{"type":"tool_use","id":"toolu_1","name":"Skill","input":{"skill":"bro","args":"simplify"}}]}}"#,
            // Slash command expansion from Claude Code CLI
            #"{"type":"user","entrypoint":"cli","uuid":"u2","parentUuid":"p1","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:10:00.000Z","message":{"content":"<command-name>/bro</command-name>\n<command-args>short</command-args>"}}"#,
            // Dead-end sibling sharing parentUuid p1 -> must deduplicate to 1
            #"{"type":"user","entrypoint":"cli","uuid":"u2-sib","parentUuid":"p1","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:10:00.500Z","message":{"content":"<command-name>/bro</command-name>"}}"#,
            // Built-in /clear -> must be ignored
            #"{"type":"user","entrypoint":"cli","uuid":"u3","parentUuid":"p2","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:12:00.000Z","message":{"content":"<command-name>/clear</command-name>"}}"#,
            // Plugin-prefixed Skill tool -> resolves to onboarding
            #"{"type":"assistant","entrypoint":"claude-desktop","uuid":"u4","parentUuid":"p3","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:20:00.000Z","message":{"content":[{"type":"tool_use","id":"toolu_2","name":"Skill","input":{"skill":"skillemetry:onboarding"}}]}}"#
        ].joined(separator: "\n") + "\n"
        try claudeLines.write(toFile: claudeFile, atomically: true, encoding: .utf8)

        // 2. Claude Desktop Cowork transcript + sibling audit.jsonl (audit.jsonl must NOT double-count)
        let coworkSessionRoot = "\(home)/Library/Application Support/Claude/local-agent-mode-sessions/org1/user1/local_abc"
        let cdDir = "\(coworkSessionRoot)/.claude/projects/proj1"
        try fm.createDirectory(atPath: cdDir, withIntermediateDirectories: true)
        let cdFile = "\(cdDir)/session-cd-1.jsonl"
        let cdLines = #"{"type":"assistant","entrypoint":"local-agent","uuid":"cd1","sessionId":"s-cd1","timestamp":"2026-12-08T12:00:00.000Z","message":{"content":[{"type":"tool_use","id":"toolu_cd1","name":"Skill","input":{"skill":"bro"}}]}}"# + "\n"
        try cdLines.write(toFile: cdFile, atomically: true, encoding: .utf8)
        try cdLines.write(toFile: "\(coworkSessionRoot)/audit.jsonl", atomically: true, encoding: .utf8)

        // 3. Codex transcript with <skill> block
        let codexDir = "\(home)/.codex/sessions/2026/12/10"
        try fm.createDirectory(atPath: codexDir, withIntermediateDirectories: true)
        let codexFile = "\(codexDir)/rollout-2026-12-10-abc.jsonl"
        let codexLines = [
            #"{"timestamp":"2026-12-10T17:15:21.617Z","ordinal":1,"type":"response_item","payload":{"type":"message","id":"msg_1","role":"user","content":[{"type":"input_text","text":"<skill>\n<name>bro</name>\n<path>/Users/test/.agents/skills/bro/SKILL.md</path>\nbody\n</skill>"}]}}"#,
            #"{"timestamp":"2026-12-10T17:31:34.802Z","ordinal":2,"type":"response_item","payload":{"type":"message","id":"msg_2","role":"user","content":[{"type":"input_text","text":"<skill>\n<name>bro</name>\n<path>/Users/test/.agents/skills/bro/SKILL.md</path>\nbody\n</skill>"}]}}"#
        ].joined(separator: "\n") + "\n"
        try codexLines.write(toFile: codexFile, atomically: true, encoding: .utf8)

        // 4. Cursor transcript: manually attached + paginated Read of same SKILL.md
        let cursorDir = "\(home)/.cursor/projects/Users-test-repo/agent-transcripts/cur-1"
        try fm.createDirectory(atPath: cursorDir, withIntermediateDirectories: true)
        let cursorFile = "\(cursorDir)/cur-1.jsonl"
        let cursorLines = [
            #"{"role":"user","message":{"content":[{"type":"text","text":"<manually_attached_skills>\nSkill Name: bro\nPath: /Users/test/.agents/skills/bro/SKILL.md\n</manually_attached_skills>"}]}}"#,
            #"{"role":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"path":"/Users/test/.claude/skills/animate/SKILL.md","limit":80}}]}}"#,
            #"{"role":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"path":"/Users/test/.claude/skills/animate/SKILL.md","offset":81,"limit":80}}]}}"#
        ].joined(separator: "\n") + "\n"
        try cursorLines.write(toFile: cursorFile, atomically: true, encoding: .utf8)

        // 5. Antigravity transcript: escaped quotes in Path + paginated read within 5-min window + later invocation
        let agDir = "\(home)/.gemini/antigravity/brain/conv-1/.system_generated/logs"
        try fm.createDirectory(atPath: agDir, withIntermediateDirectories: true)
        let agFile = "\(agDir)/transcript.jsonl"
        let agLines = [
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-12-10T10:01:00Z","tool_calls":[{"name":"read_file","args":{"Path":"\"/Users/test/.agents/skills/bro/SKILL.md\""}}]}"#,
            // Paginated second chunk 15 seconds later -> collapses to same 5-min bucket
            #"{"step_index":2,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-12-10T10:01:15Z","tool_calls":[{"name":"read_file","args":{"Path":"\"/Users/test/.agents/skills/bro/SKILL.md\""}}]}"#,
            // Separate invocation 20 minutes later -> counts as 2nd invocation
            #"{"step_index":9,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-12-10T10:21:00Z","tool_calls":[{"name":"read_file","args":{"Path":"\"/Users/test/.agents/skills/bro/SKILL.md\""}}]}"#,
            // Non-read tool mentioning SKILL.md -> must be ignored
            #"{"step_index":10,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-12-10T10:22:00Z","tool_calls":[{"name":"run_command","args":{"CommandLine":"cat /Users/test/.agents/skills/bro/SKILL.md"}}]}"#
        ].joined(separator: "\n") + "\n"
        try agLines.write(toFile: agFile, atomically: true, encoding: .utf8)

        let report = try await scanner.indexAll()
        #expect(report.totalFilesDiscovered == 5)
        #expect(report.filesScanned == 5)
        #expect(report.filesSkippedUnchanged == 0)

        let bro = try usageStore.summary(for: "bro")
        #expect(bro.count(forHarness: "claude") == 3)
        #expect(bro.count(forHarness: "claude-desktop") == 0)
        #expect(bro.surfaceCounts(forHarness: "claude") == ["desktop": 1, "cli": 1, "cowork": 1])
        #expect(bro.count(forHarness: "codex") == 2)
        #expect(bro.count(forHarness: "cursor") == 1)
        #expect(bro.count(forHarness: "gemini") == 2)
        #expect(bro.totalCount == 8)

        // Built-in /clear must not be counted
        let clearSummary = try usageStore.summary(for: "clear")
        #expect(clearSummary.totalCount == 0)

        // Cursor paginated Read collapses to 1
        let animateSummary = try usageStore.summary(for: "animate")
        #expect(animateSummary.count(forHarness: "cursor") == 1)

        // Plugin-scoped skill name resolves cleanly
        let onboardingSummary = try usageStore.summary(for: "onboarding")
        #expect(onboardingSummary.count(forHarness: "claude") == 1)

        // Second run skips all unchanged files
        let secondReport = try await scanner.indexAll()
        #expect(secondReport.filesScanned == 0)
        #expect(secondReport.filesSkippedUnchanged == 5)
    }

    @Test("Incremental scan resumes from byte offset and resets cleanly on file truncation")
    func supportsIncrementalAppendAndTruncationReset() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("skillshelf-incr-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let home = tempDir.resolvingSymlinksInPath().path
        let store = ShelfStore(userHome: home, skillemetryHome: "\(home)/.skillemetry")
        let usageStore = UsageStore(store: store)
        let scanner = UsageLogScanner(shelfStore: store, usageStore: usageStore)

        let codexDir = "\(home)/.codex/sessions/2026/12/10"
        try fm.createDirectory(atPath: codexDir, withIntermediateDirectories: true)
        let file = "\(codexDir)/rollout-incr.jsonl"

        let line1 = #"{"timestamp":"2026-12-10T10:00:00.000Z","type":"response_item","payload":{"type":"message","id":"m1","role":"user","content":[{"type":"input_text","text":"<skill>\n<name>bro</name>\n</skill>"}]}}"# + "\n"
        try line1.write(toFile: file, atomically: true, encoding: .utf8)

        let r1 = try await scanner.indexAll()
        #expect(r1.filesScanned == 1)
        #expect((try usageStore.summary(for: "bro")).totalCount == 1)
        let loadedCursor = try usageStore.loadCursor(for: file)
        let cursor1 = try #require(loadedCursor)
        #expect(cursor1.byteOffset == Int64(line1.utf8.count))

        // Append a second line in place (preserves inode, advances size)
        let line2 = #"{"timestamp":"2026-12-10T11:00:00.000Z","type":"response_item","payload":{"type":"message","id":"m2","role":"user","content":[{"type":"input_text","text":"<skill>\n<name>bro</name>\n</skill>"}]}}"# + "\n"
        let fh = try FileHandle(forWritingTo: URL(fileURLWithPath: file))
        try fh.seekToEnd()
        try fh.write(contentsOf: Data(line2.utf8))
        try fh.close()

        let r2 = try await scanner.indexAll()
        #expect(r2.filesScanned == 1)
        #expect(r2.newInvocationsRecorded == 1)
        #expect((try usageStore.summary(for: "bro")).totalCount == 2)

        // Truncate and rewrite with only 1 different invocation -> must replace stale rows for this file
        let line3 = #"{"timestamp":"2026-12-10T12:00:00.000Z","type":"response_item","payload":{"type":"message","id":"m3","role":"user","content":[{"type":"input_text","text":"<skill>\n<name>fitz</name>\n</skill>"}]}}"# + "\n"
        try Data(line3.utf8).write(to: URL(fileURLWithPath: file), options: [])

        let r3 = try await scanner.indexAll()
        #expect(r3.filesScanned == 1)
        #expect((try usageStore.summary(for: "bro")).totalCount == 0)
        #expect((try usageStore.summary(for: "fitz")).totalCount == 1)
    }

    @Test("Time-range filtering separates recent and older invocations")
    func filtersSummariesByDateRange() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("skillshelf-range-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let usageStore = UsageStore(databasePath: tempDir.appendingPathComponent("usage.sqlite").path)
        try usageStore.ensureSchema()

        let recent = SkillInvocationRecord(
            id: "rec-1",
            skillSlug: "bro",
            rawSkillName: "bro",
            harness: "codex",
            invokedAt: "2026-12-09T12:00:00.000Z",
            sourcePath: "/tmp/a.jsonl",
            sourceOffset: 0,
            signalKind: .codexSkillTag,
            confidence: .high
        )
        let old = SkillInvocationRecord(
            id: "rec-2",
            skillSlug: "bro",
            rawSkillName: "bro",
            harness: "claude",
            invokedAt: "2026-10-01T12:00:00.000Z",
            sourcePath: "/tmp/b.jsonl",
            sourceOffset: 0,
            signalKind: .skillTool,
            confidence: .high
        )
        try usageStore.insertInvocation(recent)
        try usageStore.insertInvocation(old)

        let now = try #require(UsageDateFormat.parseISO("2026-12-10T12:00:00.000Z"))
        let last7 = try usageStore.summary(for: "bro", sinceISO: UsageTimeRange.last7Days.cutoffISO(now: now))
        let all = try usageStore.summary(for: "bro")

        #expect(last7.totalCount == 1)
        #expect(last7.count(forHarness: "codex") == 1)
        #expect(last7.count(forHarness: "claude") == 0)
        #expect(all.totalCount == 2)

        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let daily = try usageStore.dailyCounts(for: "bro", days: 7, now: now, calendar: utcCal)
        #expect(daily.count == 7)
        #expect(daily.first(where: { $0.dayKey == "2026-12-09" })?.totalCount == 1)
        #expect(daily.first(where: { $0.dayKey == "2026-12-09" })?.byHarness["codex"] == 1)
        #expect(daily.first(where: { $0.dayKey == "2026-12-10" })?.totalCount == 0)
    }

    @Test("Usage totals and chart buckets agree across timezones and All Time")
    func testTotalsAndBucketsAgreeAcrossRangesAndTimezones() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("skillshelf-usage-align-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let usageStore = UsageStore(databasePath: tempDir.appendingPathComponent("usage.sqlite").path)
        try usageStore.ensureSchema()

        // Fixed EST (UTC-5) calendar; now = 2026-12-10 17:00 EST (22:00Z).
        // 7-day local window covers Dec 4 00:00 EST (05:00Z) through Dec 10 EST.
        var estCal = Calendar(identifier: .gregorian)
        estCal.timeZone = try #require(TimeZone(secondsFromGMT: -5 * 3600))
        let now = try #require(UsageDateFormat.parseISO("2026-12-10T22:00:00.000Z"))

        let fixtures: [(id: String, harness: String, at: String)] = [
            // Just before 7-day local midnight (Dec 3 23:30 EST = Dec 4 04:30Z): outside 7d, inside 30d
            ("pre-7d", "claude", "2026-12-04T04:30:00.000Z"),
            // Exactly at 7-day local midnight (Dec 4 00:00 EST = Dec 4 05:00Z): inside 7d
            ("on-7d-start", "claude", "2026-12-04T05:00:00.000Z"),
            // Mid-week inside 7d
            ("mid-7d", "codex", "2026-12-08T15:00:00.000Z"),
            // Today
            ("today", "codex", "2026-12-10T18:00:00.000Z"),
            // 20 days ago: inside 30d
            ("in-30d", "claude", "2026-11-20T16:00:00.000Z"),
            // 120 days ago: only inside All Time (forces multi-day bucketing)
            ("old-all-time", "claude", "2026-08-12T16:00:00.000Z"),
        ]
        for item in fixtures {
            try usageStore.insertInvocation(
                SkillInvocationRecord(
                    id: item.id,
                    skillSlug: "bro",
                    rawSkillName: "bro",
                    harness: item.harness,
                    invokedAt: item.at,
                    sourcePath: "/tmp/\(item.id).jsonl",
                    sourceOffset: 0,
                    signalKind: .skillTool,
                    confidence: .high
                )
            )
        }

        for range in UsageTimeRange.allCases {
            let cutoff = range.cutoffISO(now: now, calendar: estCal)
            let summaryAll = try usageStore.summary(for: "bro", sinceISO: cutoff)
            let modalBuckets = try usageStore.usageBuckets(for: "bro", range: range, maxBuckets: 35, now: now, calendar: estCal)
            let miniBuckets = try usageStore.usageBuckets(for: "bro", range: range, maxBuckets: 15, now: now, calendar: estCal)

            #expect(modalBuckets.reduce(0) { $0 + $1.totalCount } == summaryAll.totalCount)
            #expect(miniBuckets.reduce(0) { $0 + $1.totalCount } == summaryAll.totalCount)
            #expect(modalBuckets.count <= 35)
            #expect(miniBuckets.count <= 15)

            let summaryClaude = try usageStore.summary(for: "bro", sinceISO: cutoff, harness: "claude")
            let claudeBuckets = try usageStore.usageBuckets(for: "bro", range: range, harness: "claude", maxBuckets: 35, now: now, calendar: estCal)
            #expect(claudeBuckets.reduce(0) { $0 + $1.totalCount } == summaryClaude.totalCount)
        }

        // Verify exact expected counts for each range
        let s7 = try usageStore.summary(for: "bro", sinceISO: UsageTimeRange.last7Days.cutoffISO(now: now, calendar: estCal))
        let s30 = try usageStore.summary(for: "bro", sinceISO: UsageTimeRange.last30Days.cutoffISO(now: now, calendar: estCal))
        let sAll = try usageStore.summary(for: "bro")
        #expect(s7.totalCount == 3)   // on-7d-start, mid-7d, today (excludes pre-7d!)
        #expect(s30.totalCount == 5)  // all except old-all-time
        #expect(sAll.totalCount == 6) // all fixtures
    }

    @Test("Migrates legacy claude/claude-desktop rows once, preserves other harness cursors, and dedups audit.jsonl")
    func migratesLegacyClaudeUsageRows() throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("skillshelf-mig-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let home = tempDir.resolvingSymlinksInPath().path
        let claudeFile = "\(home)/.claude/projects/repo/s1.jsonl"
        try fm.createDirectory(atPath: (claudeFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let desktopLine = #"{"type":"user","entrypoint":"claude-desktop","uuid":"u1","sessionId":"s1","timestamp":"2026-12-10T10:00:00.000Z","message":{"content":"<command-name>/bro</command-name>"}}"# + "\n"
        let noEntrypointLine = #"{"type":"user","uuid":"u2","sessionId":"s1","timestamp":"2026-12-10T10:05:00.000Z","message":{"content":"<command-name>/bro</command-name>"}}"# + "\n"
        try (desktopLine + noEntrypointLine).write(toFile: claudeFile, atomically: true, encoding: .utf8)

        let coworkRoot = "\(home)/Library/Application Support/Claude/local-agent-mode-sessions/a/b/local_1"
        let coworkProjFile = "\(coworkRoot)/.claude/projects/p/c1.jsonl"
        let coworkAuditFile = "\(coworkRoot)/audit.jsonl"
        try fm.createDirectory(atPath: (coworkProjFile as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        let coworkLine = #"{"type":"assistant","entrypoint":"local-agent","uuid":"c1","sessionId":"c1","timestamp":"2026-12-10T11:00:00.000Z","message":{"content":[{"type":"tool_use","id":"t1","name":"Skill","input":{"skill":"bro"}}]}}"# + "\n"
        try coworkLine.write(toFile: coworkProjFile, atomically: true, encoding: .utf8)
        try coworkLine.write(toFile: coworkAuditFile, atomically: true, encoding: .utf8)

        let dbPath = "\(home)/usage.sqlite"
        let store1 = UsageStore(databasePath: dbPath)
        try store1.ensureSchema()

        // Seed a non-Claude cursor with parser_version = 2 and a legacy claude-desktop cursor
        try store1.commitFileBatch([
            (
                cursor: UsageScanCursor(
                    filePath: "\(home)/.codex/sessions/rollout.jsonl",
                    harness: "codex",
                    inode: 1,
                    byteOffset: 10,
                    fileSize: 10,
                    mtimeNs: 1,
                    parserVersion: 2,
                    lastScannedAt: "2026-12-10T10:00:00.000Z"
                ),
                invocations: [],
                replaceExistingForFile: false
            ),
            (
                cursor: UsageScanCursor(
                    filePath: coworkProjFile,
                    harness: "claude-desktop",
                    inode: 2,
                    byteOffset: 10,
                    fileSize: 10,
                    mtimeNs: 1,
                    parserVersion: 1,
                    lastScannedAt: "2026-12-10T11:00:00.000Z"
                ),
                invocations: [],
                replaceExistingForFile: false
            )
        ])

        // Insert legacy-shape rows: claude with nil surface (one with entrypoint, one without), plus claude-desktop + duplicate audit.jsonl
        try store1.insertInvocation(SkillInvocationRecord(
            id: "legacy-desktop", skillSlug: "bro", rawSkillName: "/bro", harness: "claude", surface: nil,
            invokedAt: "2026-12-10T10:00:00.000Z", sourcePath: claudeFile, sourceOffset: 0, signalKind: .slashCommand, confidence: .high
        ))
        try store1.insertInvocation(SkillInvocationRecord(
            id: "legacy-no-ep", skillSlug: "bro", rawSkillName: "/bro", harness: "claude", surface: nil,
            invokedAt: "2026-12-10T10:05:00.000Z", sourcePath: claudeFile, sourceOffset: Int64(desktopLine.utf8.count), signalKind: .slashCommand, confidence: .high
        ))
        try store1.insertInvocation(SkillInvocationRecord(
            id: "legacy-cowork", skillSlug: "bro", rawSkillName: "bro", harness: "claude-desktop", surface: nil,
            invokedAt: "2026-12-10T11:00:00.000Z", sourcePath: coworkProjFile, sourceOffset: 0, signalKind: .skillTool, confidence: .high
        ))
        try store1.insertInvocation(SkillInvocationRecord(
            id: "legacy-cowork-dup", skillSlug: "bro", rawSkillName: "bro", harness: "claude-desktop", surface: nil,
            invokedAt: "2026-12-10T11:00:00.000Z", sourcePath: coworkAuditFile, sourceOffset: 0, signalKind: .skillTool, confidence: .high
        ))

        // Simulate a pre-v2 DB by clearing the one-time migration sentinel via sqlite3
        let clearProc = Process()
        clearProc.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        clearProc.arguments = [dbPath, "DELETE FROM schema_meta WHERE key = 'claude_unified_migration_v2';"]
        try clearProc.run()
        clearProc.waitUntilExit()
        #expect(clearProc.terminationStatus == 0)

        // Re-opening runs migrateUnifiedClaudeUsage once
        let store2 = UsageStore(databasePath: dbPath)
        let bro = try store2.summary(for: "bro")
        #expect(bro.totalCount == 3)
        #expect(bro.count(forHarness: "claude") == 3)
        #expect(bro.count(forHarness: "claude-desktop") == 0)
        #expect(bro.surfaceCounts(forHarness: "claude") == ["desktop": 1, "cowork": 1])

        // Codex cursor with parserVersion == 2 must remain untouched; claude-desktop cursor becomes claude
        let cursors = try store2.loadAllCursors()
        let codexCursor = try #require(cursors["\(home)/.codex/sessions/rollout.jsonl"])
        #expect(codexCursor.harness == "codex")
        #expect(codexCursor.parserVersion == 2)
        let coworkCursor = try #require(cursors[coworkProjFile])
        #expect(coworkCursor.harness == "claude")

        // Second open after migration completes must NOT re-scan rows with NULL surface (even if log file is updated)
        let rewrittenLine = #"{"type":"user","entrypoint":"cli","uuid":"u2","sessionId":"s1","timestamp":"2026-12-10T10:05:00.000Z","message":{"content":"<command-name>/bro</command-name>"}}"# + "\n"
        try (desktopLine + rewrittenLine).write(toFile: claudeFile, atomically: true, encoding: .utf8)
        let store3 = UsageStore(databasePath: dbPath)
        let broAfterReopen = try store3.summary(for: "bro")
        #expect(broAfterReopen.surfaceCounts(forHarness: "claude") == ["desktop": 1, "cowork": 1])
    }
}
