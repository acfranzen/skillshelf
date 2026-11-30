import Foundation
import Testing
@testable import SkillShelfCore

@Suite("SkillShelfCore Full Parity Suite")
struct SkillShelfCoreTests {

    private func makeIsolatedSandbox() throws -> (root: String, store: ShelfStore) {
        let rawRoot = (NSTemporaryDirectory() as NSString).appendingPathComponent("skillshelf-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: rawRoot, withIntermediateDirectories: true)
        let root = ShelfStore.resolveRealPath(rawRoot)
        let store = ShelfStore(userHome: root, skillemetryHome: "\(root)/.skillemetry")
        return (root, store)
    }

    private func writeSkill(
        at dir: String,
        name: String,
        description: String,
        body: String
    ) throws {
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let md = """
        ---
        name: \(name)
        description: >
          \(description)
        ---

        \(body)
        """
        try md.write(toFile: "\(dir)/SKILL.md", atomically: true, encoding: .utf8)
    }

    @Test("Parses YAML frontmatter folded scalars, literal blocks, lists, and booleans")
    func frontmatterParsing() {
        let sample = """
        ---
        name: shelf-scanner
        description: >-
          Discover and toggle AI skills
          across local harnesses.
        enabled: true
        allowed-tools:
          - run_command
          - read_file
        ---

        # Body Heading
        Do the scan.
        """
        let parsed = FrontmatterParser.parse(sample)
        #expect(parsed.data["name"]?.stringValue == "shelf-scanner")
        #expect(parsed.data["description"]?.stringValue == "Discover and toggle AI skills across local harnesses.")
        #expect(parsed.data["enabled"] == .bool(true))
        #expect(parsed.data["allowed-tools"] == .array([.string("run_command"), .string("read_file")]))
        #expect(parsed.body.contains("# Body Heading"))
    }

    @Test("Scans shared vault and toggles skills across harnesses with quarantine & restore")
    func scanAndToggleLifecycle() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        try writeSkill(
            at: "\(root)/.agents/skills/code-simplifier",
            name: "code-simplifier",
            description: "Simplify code cleanly.",
            body: "Keep behavior identical."
        )
        try writeSkill(
            at: "\(root)/.claude/skills/custom-claude",
            name: "custom-claude",
            description: "Claude local skill.",
            body: "Run inside Claude."
        )
        try FileManager.default.createDirectory(atPath: "\(root)/.codex/skills", withIntermediateDirectories: true)

        let scanner = SkillScanner(store: store)
        let scan1 = await scanner.scanMachineSkills(includeHomeRepositories: false)
        #expect(scan1.summary.totalSkills == 2)

        let shared = try #require(scan1.skills.first { $0.slug == "code-simplifier" })
        #expect(shared.apps.contains { $0.app == "codex" && $0.enabled })

        // Enable shared skill explicitly in Claude Code
        let enableRes = store.toggleSkillApp(skillId: shared.id, app: "claude", enabled: true, scanResult: scan1)
        #expect(enableRes.success)
        #expect(ShelfStore.isSymbolicLink(atPath: "\(root)/.claude/skills/code-simplifier"))

        // Quarantine physical Claude skill on disable, then restore on enable
        let localClaude = try #require(scan1.skills.first { $0.slug == "custom-claude" })
        let disableLocal = store.toggleSkillApp(skillId: localClaude.id, app: "claude", enabled: false, scanResult: scan1)
        #expect(disableLocal.success)
        #expect(!FileManager.default.fileExists(atPath: "\(root)/.claude/skills/custom-claude"))

        let scanDisabled = await scanner.scanMachineSkills(includeHomeRepositories: false)
        let reconstructed = try #require(scanDisabled.skills.first { $0.slug == "custom-claude" })
        #expect(reconstructed.apps.contains { $0.app == "claude" && !$0.enabled })

        let restoreLocal = store.toggleSkillApp(skillId: reconstructed.id, app: "claude", enabled: true, scanResult: scanDisabled)
        #expect(restoreLocal.success)
        #expect(FileManager.default.fileExists(atPath: "\(root)/.claude/skills/custom-claude/SKILL.md"))
    }

    @Test("Detects code drift, computes side-by-side & unified diffs, and consolidates copies")
    func driftTriageAndConsolidation() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        try writeSkill(
            at: "\(root)/.claude/skills/audit-ui",
            name: "audit-ui",
            description: "Audit frontend UI.",
            body: "Version A line 1\nShared line"
        )
        try writeSkill(
            at: "\(root)/.cursor/skills/audit-ui",
            name: "audit-ui",
            description: "Audit frontend UI.",
            body: "Version B line 1\nShared line"
        )

        let scanner = SkillScanner(store: store)
        let triage = SkillTriage(store: store)
        let scan = await scanner.scanMachineSkills(includeHomeRepositories: false)
        let issues = triage.detectIssues(in: scan)

        let driftIssue = try #require(issues.first { $0.type == .drift })
        #expect(driftIssue.slug == "audit-ui")

        let diff = triage.computeDiff(
            fileA: "\(root)/.claude/skills/audit-ui",
            fileB: "\(root)/.cursor/skills/audit-ui"
        )
        #expect(diff.additions >= 1)
        #expect(diff.deletions >= 1)
        let sideBySide = ShelfHierarchyAnalyzer.buildSideBySideRows(from: diff.lines)
        #expect(sideBySide.contains { $0.leftKind == .delete && $0.rightKind == .add })

        let cons = triage.consolidateToShared(
            slug: "audit-ui",
            sourcePath: "\(root)/.cursor/skills/audit-ui",
            duplicatePaths: ["\(root)/.claude/skills/audit-ui"]
        )
        #expect(cons.success)
        #expect(FileManager.default.fileExists(atPath: "\(root)/.agents/skills/audit-ui/SKILL.md"))
        #expect(ShelfStore.isSymbolicLink(atPath: "\(root)/.claude/skills/audit-ui"))
        #expect(ShelfStore.isSymbolicLink(atPath: "\(root)/.cursor/skills/audit-ui"))
    }

    @Test("Probes nested skill paths, links duplicates, and deletes skills cleanly")
    func probeLinkAndDelete() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        try writeSkill(
            at: "\(root)/probe-root/sub/tool-alpha",
            name: "Tool Alpha",
            description: "First tool.",
            body: "Prompt A"
        )
        try writeSkill(
            at: "\(root)/probe-root/rules/tool-beta",
            name: "Tool Beta",
            description: "Second tool.",
            body: "Prompt B"
        )

        let scanner = SkillScanner(store: store)
        let probe = scanner.probeSkillPath("\(root)/probe-root")
        #expect(probe.exists)
        #expect(probe.skillCount == 2)
        #expect(probe.sampleSkills.contains { $0.name == "Tool Alpha" })

        let triage = SkillTriage(store: store)
        let linked = triage.linkToShared(
            slug: "tool-alpha",
            localPath: "\(root)/probe-root/sub/tool-alpha"
        )
        #expect(linked.success)
        #expect(ShelfStore.isSymbolicLink(atPath: "\(root)/probe-root/sub/tool-alpha"))
        #expect(FileManager.default.fileExists(atPath: "\(root)/.agents/skills/tool-alpha/SKILL.md"))

        let deleted = triage.deleteSkillFromDisk(
            realPath: "\(root)/.agents/skills/tool-alpha",
            appPaths: ["\(root)/probe-root/sub/tool-alpha"]
        )
        #expect(deleted.success)
        #expect(!FileManager.default.fileExists(atPath: "\(root)/.agents/skills/tool-alpha"))
        #expect(!ShelfStore.isSymbolicLink(atPath: "\(root)/probe-root/sub/tool-alpha"))
    }

    @Test("Skips linked git worktrees, detects workspace repos, and runs additive + mirror sync with .zip exports")
    func repoWorktreeAndMirrorSync() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        // Main repo + linked git worktree inside home
        let mainRepo = "\(root)/my-repo"
        let worktree = "\(root)/my-repo-wt-feature"
        try FileManager.default.createDirectory(atPath: "\(mainRepo)/.git/worktrees/my-repo-wt-feature", withIntermediateDirectories: true)
        try writeSkill(
            at: "\(mainRepo)/.claude/skills/repo-only-skill",
            name: "Repo Only Skill",
            description: "Workspace scoped.",
            body: "Repo instructions"
        )
        try FileManager.default.createDirectory(atPath: worktree, withIntermediateDirectories: true)
        try "gitdir: \(mainRepo)/.git/worktrees/my-repo-wt-feature\n".write(
            toFile: "\(worktree)/.git",
            atomically: true,
            encoding: .utf8
        )
        try writeSkill(
            at: "\(worktree)/.claude/skills/worktree-ghost",
            name: "Worktree Ghost",
            description: "Should be skipped.",
            body: "Ghost"
        )

        // Vault skill + extra skill in Grok CLI
        try writeSkill(
            at: "\(root)/.agents/skills/writer",
            name: "writer",
            description: "Sharp human prose.",
            body: "Cut filler."
        )
        try writeSkill(
            at: "\(root)/.grok/skills/extra-grok",
            name: "extra-grok",
            description: "Extra Grok skill.",
            body: "Keep in additive, quarantine in mirror."
        )

        let scanner = SkillScanner(store: store)
        let scan = await scanner.scanMachineSkills(includeHomeRepositories: true)
        #expect(!scan.skills.contains { $0.slug == "worktree-ghost" })
        #expect(scan.skills.contains { $0.slug == "repo-only-skill" })

        let repos = ShelfHierarchyAnalyzer.detectRepos(in: scan, home: root)
        #expect(repos.contains { $0.name == "my-repo" && $0.skillCount == 1 })

        let syncEngine = ShelfSyncEngine(store: store)
        let saved = try syncEngine.upsertSkillSet(
            name: "Core Writing",
            description: "Writing set",
            skillSlugs: ["writer"],
            targetHarnesses: ["grok", "claude-duet", "dot"],
            mode: .additive
        )

        let additive = try await syncEngine.runSync(
            options: SyncRunOptions(setId: saved.set.id, includeHomeRepositories: false)
        )
        #expect(!additive.report.exports.isEmpty)
        #expect(ShelfStore.isSymbolicLink(atPath: "\(root)/.grok/skills/writer"))
        #expect(FileManager.default.fileExists(atPath: "\(root)/.grok/skills/extra-grok/SKILL.md"))

        let setZipPath = "\(store.exportsRoot)/sets/\(saved.set.id).zip"
        let setScriptPath = "\(store.exportsRoot)/sets/\(saved.set.id)-installer.py"
        let perSkillDuetZip = "\(store.exportsRoot)/targets/claude-duet-skills/writer.zip"
        #expect(FileManager.default.fileExists(atPath: perSkillDuetZip))
        #expect(FileManager.default.fileExists(atPath: setScriptPath))
        let zipData = try Data(contentsOf: URL(fileURLWithPath: setZipPath))
        #expect(zipData.count > 30)
        #expect(zipData[0] == 0x50 && zipData[1] == 0x4B && zipData[2] == 0x03 && zipData[3] == 0x04)

        // Execute generated *-installer.py with python3 to verify real cloud-VM unpacking
        let vmDest = "\(root)/cloud-vm-unpack"
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["python3", setScriptPath, "--dest", vmDest]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)
        let unpackedMd = try String(contentsOfFile: "\(vmDest)/writer/SKILL.md", encoding: .utf8)
        #expect(unpackedMd.contains("Cut filler."))

        // Now run Mirror sync -> extra-grok must move to quarantine (never deleted!)
        let mirrored = try await syncEngine.runSync(
            options: SyncRunOptions(setId: saved.set.id, mode: .mirror, includeHomeRepositories: false)
        )
        #expect(mirrored.report.disabledEntries.contains { $0.slug == "extra-grok" && $0.harness == "grok" })
        #expect(!FileManager.default.fileExists(atPath: "\(root)/.grok/skills/extra-grok"))
        #expect(FileManager.default.fileExists(atPath: "\(store.quarantineDir(for: "grok"))/extra-grok/SKILL.md"))
    }

    @Test("Persists notification and auto-sync settings without breaking legacy state.json files")
    func notificationSettingsPersistence() throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        try store.ensureDirs()
        let legacyJson = """
        {
          "customWatchFolders": [],
          "disabledSkills": [],
          "syncSettings": {
            "autoSyncWatcher": false,
            "canonicalVaultPath": "~/.agents/skills",
            "defaultMode": "additive"
          }
        }
        """
        try legacyJson.write(toFile: store.stateFilePath, atomically: true, encoding: .utf8)

        let decodedLegacy = store.loadState()
        #expect(decodedLegacy.syncSettings?.notificationsEnabled == nil)

        let syncEngine = ShelfSyncEngine(store: store)
        let updated = try syncEngine.updateSyncSettings(autoSyncWatcher: true, notificationsEnabled: false)
        #expect(updated.autoSyncWatcher == true)
        #expect(updated.notificationsEnabled == false)

        let reloaded = store.loadState()
        #expect(reloaded.syncSettings?.autoSyncWatcher == true)
        #expect(reloaded.syncSettings?.notificationsEnabled == false)
    }

    @Test("Detects and removes broken vault symlinks and blocks enabling missing targets")
    func brokenVaultSymlinkTriageAndRemoval() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        try FileManager.default.createDirectory(atPath: "\(root)/.agents/skills", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: "\(root)/.codex/skills", withIntermediateDirectories: true)
        let brokenVaultLink = "\(root)/.agents/skills/cap"
        try FileManager.default.createSymbolicLink(
            atPath: brokenVaultLink,
            withDestinationPath: "\(root)/.claude/skills/cap"
        )

        let scanner = SkillScanner(store: store)
        let triage = SkillTriage(store: store)
        let scan1 = await scanner.scanMachineSkills(includeHomeRepositories: false)

        let brokenSkill = try #require(scan1.skills.first { $0.slug == "cap" })
        #expect(brokenSkill.apps.contains { $0.kind == .broken && $0.path == "~/.agents/skills/cap" })
        #expect(!brokenSkill.apps.contains { $0.app == "codex" && $0.kind == .link })

        let enableRes = store.toggleSkillApp(skillId: brokenSkill.id, app: "claude", enabled: true, scanResult: scan1)
        #expect(!enableRes.success)

        let issues = triage.detectIssues(in: scan1)
        let brokenIssue = try #require(issues.first { $0.type == .broken && $0.slug == "cap" })
        let brokenLoc = try #require(brokenIssue.locations.first { $0.kind == "broken" })
        #expect(brokenLoc.path == "~/.agents/skills/cap")

        let removeRes = triage.removeBrokenSkill(targetPath: brokenLoc.path)
        #expect(removeRes.success)
        #expect(!ShelfStore.isSymbolicLink(atPath: brokenVaultLink))

        let scan2 = await scanner.scanMachineSkills(includeHomeRepositories: false)
        #expect(triage.detectIssues(in: scan2).filter { $0.type == .broken }.isEmpty)
    }

    @Test("Splits plugin pack gallery segments so expanded packs push following packs below them")
    func pluginPackGallerySegmentsSeparateExpandedPacks() {
        let p1 = ShelfPack(id: "pack-1", name: "pack-1", label: "Chrome DevTools Suite", description: "", skills: [], harnesses: [])
        let p2 = ShelfPack(id: "pack-2", name: "pack-2", label: "Modern Web Guidance", description: "", skills: [], harnesses: [])
        let p3 = ShelfPack(id: "pack-3", name: "pack-3", label: "Superpowers Suite", description: "", skills: [], harnesses: [])
        let packs = [p1, p2, p3]

        #expect(ShelfPack.gallerySegments(for: [], expandedPackKeys: []) == [])

        #expect(
            ShelfPack.gallerySegments(for: packs, expandedPackKeys: [])
                == [.collapsedGrid([p1, p2, p3])]
        )

        #expect(
            ShelfPack.gallerySegments(for: packs, expandedPackKeys: [p1.id])
                == [.expandedPack(p1), .collapsedGrid([p2, p3])]
        )

        #expect(
            ShelfPack.gallerySegments(for: packs, expandedPackKeys: [p1.id, p2.id])
                == [.expandedPack(p1), .expandedPack(p2), .collapsedGrid([p3])]
        )

        #expect(
            ShelfPack.gallerySegments(for: packs, expandedPackKeys: [p2.id])
                == [.collapsedGrid([p1]), .expandedPack(p2), .collapsedGrid([p3])]
        )
    }
}
