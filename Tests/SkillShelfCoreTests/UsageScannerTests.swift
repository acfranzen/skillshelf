import Foundation
import Testing
@testable import SkillShelfCore

struct UsageScannerTests {
    @Test("Parses Claude Code, Claude Desktop, Codex, Cursor, and Antigravity transcripts with deduplication")
    func indexesAllPrimaryHarnessesAccurately() async throws {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("skillshelf-usage-\(UUID().uuidString)")
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let home = tempDir.resolvingSymlinksInPath().path
        let store = ShelfStore(userHome: home, skillemetryHome: "\(home)/.skillemetry")
        let usageStore = UsageStore(store: store)
        let scanner = UsageLogScanner(shelfStore: store, usageStore: usageStore)

        // 1. Claude Code transcript: Skill tool, /bro slash command (+ dead-end sibling), and /clear built-in command
        let claudeDir = "\(home)/.claude/projects/-Users-test-repo"
        try fm.createDirectory(atPath: claudeDir, withIntermediateDirectories: true)
        let claudeFile = "\(claudeDir)/session-claude-1.jsonl"
        let claudeLines = [
            // Skill tool invocation
            #"{"type":"assistant","uuid":"u1","parentUuid":"p0","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:00:00.000Z","message":{"content":[{"type":"tool_use","id":"toolu_1","name":"Skill","input":{"skill":"bro","args":"simplify"}}]}}"#,
            // Slash command expansion
            #"{"type":"user","uuid":"u2","parentUuid":"p1","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:10:00.000Z","message":{"content":"<command-name>/bro</command-name>\n<command-args>short</command-args>"}}"#,
            // Dead-end sibling sharing parentUuid p1 -> must deduplicate to 1
            #"{"type":"user","uuid":"u2-sib","parentUuid":"p1","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:10:00.500Z","message":{"content":"<command-name>/bro</command-name>"}}"#,
            // Built-in /clear -> must be ignored
            #"{"type":"user","uuid":"u3","parentUuid":"p2","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:12:00.000Z","message":{"content":"<command-name>/clear</command-name>"}}"#,
            // Plugin-prefixed Skill tool -> resolves to onboarding
            #"{"type":"assistant","uuid":"u4","parentUuid":"p3","sessionId":"s-c1","cwd":"/Users/test/repo","timestamp":"2026-12-09T15:20:00.000Z","message":{"content":[{"type":"tool_use","id":"toolu_2","name":"Skill","input":{"skill":"skillemetry:onboarding"}}]}}"#
        ].joined(separator: "\n") + "\n"
        try claudeLines.write(toFile: claudeFile, atomically: true, encoding: .utf8)

        // 2. Claude Desktop transcript
        let cdDir = "\(home)/Library/Application Support/Claude/local-agent-mode-sessions/org1/user1/local_abc/.claude/projects/proj1"
        try fm.createDirectory(atPath: cdDir, withIntermediateDirectories: true)
        let cdFile = "\(cdDir)/session-cd-1.jsonl"
        let cdLines = #"{"type":"assistant","uuid":"cd1","sessionId":"s-cd1","timestamp":"2026-12-08T12:00:00.000Z","message":{"content":[{"type":"tool_use","id":"toolu_cd1","name":"Skill","input":{"skill":"bro"}}]}}"# + "\n"
        try cdLines.write(toFile: cdFile, atomically: true, encoding: .utf8)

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
        #expect(bro.count(forHarness: "claude") == 2)
        #expect(bro.count(forHarness: "claude-desktop") == 1)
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
}
