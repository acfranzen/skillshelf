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

    @Test("A consolidation plan replaces the configured vault and leaves existing aliases and protected copies in place")
    func consolidationPlanWithConfiguredVault() throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        var state = ShelfStateFile()
        state.syncSettings = SyncSettings(canonicalVaultPath: "~/vault")
        try store.saveState(state)

        let vault = "\(root)/vault/audit-ui"
        let local = "\(root)/.claude/skills/audit-ui"
        let alias = "\(root)/.codex/skills/audit-ui"
        let protected = "\(root)/.claude/plugins/skills/audit-ui"
        try writeSkill(at: vault, name: "audit-ui", description: "Audit frontend UI.", body: "Vault copy")
        try writeSkill(at: local, name: "audit-ui", description: "Audit frontend UI.", body: "Chosen copy")
        try writeSkill(at: protected, name: "audit-ui", description: "Audit frontend UI.", body: "Plugin copy")
        try fm.createDirectory(atPath: "\(root)/.codex/skills", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: alias, withDestinationPath: "../../vault/audit-ui")

        let triage = SkillTriage(store: store)
        let aliasPlan = triage.consolidationPlan(slug: "audit-ui", sourcePath: alias, duplicatePaths: [local, protected])
        #expect(aliasPlan.sourcePath == vault)
        #expect(aliasPlan.linkPaths == [local])

        let plan = triage.consolidationPlan(
            slug: "audit-ui", sourcePath: local, duplicatePaths: [vault, alias, protected, "~/.claude/skills/audit-ui"]
        )
        #expect(plan.vaultPath == vault)
        #expect(plan.vaultExists)
        #expect(plan.linkPaths == [local])
        #expect(try String(contentsOfFile: "\(vault)/SKILL.md", encoding: .utf8).contains("Vault copy"))
        #expect(!ShelfStore.isSymbolicLink(atPath: local))

        let result = triage.consolidateToShared(plan)
        #expect(result.success)
        #expect(try String(contentsOfFile: "\(alias)/SKILL.md", encoding: .utf8).contains("Chosen copy"))
        #expect(try fm.destinationOfSymbolicLink(atPath: alias) == "../../vault/audit-ui")
        #expect(try fm.destinationOfSymbolicLink(atPath: local) == vault)
        #expect(!ShelfStore.isSymbolicLink(atPath: protected))
    }

    @Test("A vault symlink keeps its backing copy and rejects a stale destination")
    func consolidationPlanWithVaultSymlink() throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }

        let vault = "\(root)/.agents/skills/audit-ui"
        let backing = "\(root)/.claude/skills/audit-ui"
        let local = "\(root)/.cursor/skills/audit-ui"
        try writeSkill(at: backing, name: "audit-ui", description: "Audit frontend UI.", body: "Same copy")
        try writeSkill(at: local, name: "audit-ui", description: "Audit frontend UI.", body: "Same copy")
        try fm.createDirectory(atPath: "\(root)/.agents/skills", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: vault, withDestinationPath: backing)

        let triage = SkillTriage(store: store)
        let plan = triage.consolidationPlan(slug: "audit-ui", sourcePath: local, duplicatePaths: [backing], matchingCopies: true)
        #expect(plan.sourcePath == vault)
        #expect(plan.linkPaths == [local])
        let result = triage.consolidateToShared(plan)
        #expect(result.success)
        #expect(!ShelfStore.isSymbolicLink(atPath: backing))
        #expect(try fm.destinationOfSymbolicLink(atPath: local) == vault)
        #expect(fm.fileExists(atPath: "\(local)/SKILL.md"))

        var state = ShelfStateFile()
        state.syncSettings = SyncSettings(canonicalVaultPath: "~/new-vault")
        try store.saveState(state)
        #expect(!triage.consolidateToShared(plan).success)
        #expect(!fm.fileExists(atPath: "\(root)/new-vault"))
    }

    @Test("Review rejects edits to the keeper, nested files in a discarded copy, or the vault", arguments: ["keeper", "other", "vault"])
    func consolidationRejectsChangedCopies(changed: String) throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        let vault = "\(root)/.agents/skills/audit-ui"
        let keeper = "\(root)/.claude/skills/audit-ui"
        let other = "\(root)/.codex/skills/audit-ui"
        for path in [vault, keeper, other] {
            try writeSkill(at: path, name: "audit-ui", description: "Audit UI.", body: "Original")
            try fm.createDirectory(atPath: "\(path)/scripts", withIntermediateDirectories: false)
            try Data("before".utf8).write(to: URL(fileURLWithPath: "\(path)/scripts/check"))
        }
        let triage = SkillTriage(store: store)
        let plan = triage.consolidationPlan(slug: "audit-ui", sourcePath: keeper, duplicatePaths: [other])
        let changedPath = changed == "keeper" ? keeper : changed == "other" ? other : vault
        try Data("edited".utf8).write(to: URL(fileURLWithPath: "\(changedPath)/scripts/check"))

        let result = triage.consolidateToShared(plan)
        #expect(!result.success)
        #expect(result.error?.contains("Review the affected locations again") == true)
        for path in [vault, keeper, other] {
            #expect(!ShelfStore.isSymbolicLink(atPath: path))
            #expect(try Data(contentsOf: URL(fileURLWithPath: "\(path)/scripts/check")) == Data((path == changedPath ? "edited" : "before").utf8))
        }
    }

    @Test("A stale identical-copies review does not silently choose the vault")
    func consolidationRejectsAlreadyDivergentCopies() throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let vault = "\(root)/.agents/skills/audit-ui"
        let local = "\(root)/.claude/skills/audit-ui"
        try writeSkill(at: vault, name: "audit-ui", description: "Audit UI.", body: "Vault")
        try writeSkill(at: local, name: "audit-ui", description: "Audit UI.", body: "Local edits")

        let triage = SkillTriage(store: store)
        let plan = triage.consolidationPlan(slug: "audit-ui", sourcePath: local, duplicatePaths: [], matchingCopies: true)
        #expect(!triage.consolidateToShared(plan).success)
        #expect(!ShelfStore.isSymbolicLink(atPath: local))
        #expect(try String(contentsOfFile: "\(local)/SKILL.md", encoding: .utf8).contains("Local edits"))
    }

    @Test("Identical skills can be linked despite Finder and archive metadata changes")
    func consolidationIgnoresDisposableMetadata() throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        let vault = "\(root)/.agents/skills/audit-ui"
        let local = "\(root)/.claude/skills/audit-ui"
        for path in [vault, local] {
            try writeSkill(at: path, name: "audit-ui", description: "Audit UI.", body: "Same copy")
        }
        try fm.createDirectory(atPath: "\(local)/__MACOSX", withIntermediateDirectories: false)
        try Data("archive metadata".utf8).write(to: URL(fileURLWithPath: "\(local)/__MACOSX/._SKILL.md"))
        try Data("old Finder metadata".utf8).write(to: URL(fileURLWithPath: "\(local)/.DS_Store"))

        let triage = SkillTriage(store: store)
        let plan = triage.consolidationPlan(slug: "audit-ui", sourcePath: local, duplicatePaths: [], matchingCopies: true)
        try Data("new Finder metadata".utf8).write(to: URL(fileURLWithPath: "\(local)/.DS_Store"))

        #expect(triage.consolidateToShared(plan).success)
        #expect(try fm.destinationOfSymbolicLink(atPath: local) == vault)
    }

    @Test("The identical-copy shortcut does not discard excluded user backups")
    func consolidationStillProtectsExcludedUserFiles() throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        let vault = "\(root)/.agents/skills/audit-ui"
        let local = "\(root)/.claude/skills/audit-ui"
        for path in [vault, local] {
            try writeSkill(at: path, name: "audit-ui", description: "Audit UI.", body: "Same copy")
        }
        try fm.createDirectory(atPath: "\(local)/backups", withIntermediateDirectories: false)
        let backup = URL(fileURLWithPath: "\(local)/backups/previous.txt")
        try Data("keep this backup".utf8).write(to: backup)

        let triage = SkillTriage(store: store)
        let plan = triage.consolidationPlan(slug: "audit-ui", sourcePath: local, duplicatePaths: [], matchingCopies: true)
        #expect(!triage.consolidateToShared(plan).success)
        #expect(!ShelfStore.isSymbolicLink(atPath: local))
        #expect(try Data(contentsOf: backup) == Data("keep this backup".utf8))
    }

    @Test("Consolidation refuses to discard unreviewed folders", arguments: [false, true])
    func consolidationProtectsUnreviewedFolders(identicalCopies: Bool) throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        let vault = "\(root)/.agents/skills/audit-ui"
        let local = "\(root)/.claude/skills/audit-ui"
        let other = "\(root)/.codex/skills/audit-ui"
        let paths = identicalCopies ? [local, other] : [local]
        for path in paths {
            try writeSkill(at: path, name: "audit-ui", description: "Audit UI.", body: "Same copy")
            try fm.createDirectory(atPath: "\(path)/extras/backups", withIntermediateDirectories: true)
            try Data("keep this backup".utf8).write(to: URL(fileURLWithPath: "\(path)/extras/backups/previous.txt"))
        }

        let triage = SkillTriage(store: store)
        let plan = triage.consolidationPlan(
            slug: "audit-ui", sourcePath: local, duplicatePaths: identicalCopies ? [other] : [], matchingCopies: identicalCopies
        )
        let result = triage.consolidateToShared(plan)
        #expect(!result.success)
        #expect(result.error?.contains("\(local)/extras/backups") == true)
        #expect(!ShelfStore.isSymbolicLink(atPath: local))
        for path in paths {
            let backup = URL(fileURLWithPath: "\(path)/extras/backups/previous.txt")
            #expect(try Data(contentsOf: backup) == Data("keep this backup".utf8))
        }
        #expect(!fm.fileExists(atPath: vault))
    }

    @Test("A failed shortcut install restores all previous entries", arguments: [false, true])
    func failedConsolidationRestoresOriginals(vaultIsShortcut: Bool) throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        let vault = "\(root)/.agents/skills/audit-ui"
        let backing = "\(root)/original/audit-ui"
        let first = "\(root)/.claude/skills/audit-ui"
        let second = "\(root)/.codex/skills/audit-ui"
        try writeSkill(at: vaultIsShortcut ? backing : vault, name: "audit-ui", description: "Audit UI.", body: "Original vault")
        if vaultIsShortcut {
            try fm.createDirectory(atPath: "\(root)/.agents/skills", withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: vault, withDestinationPath: "../../original/audit-ui")
        }
        try writeSkill(at: first, name: "audit-ui", description: "Audit UI.", body: "First copy")
        try writeSkill(at: second, name: "audit-ui", description: "Audit UI.", body: "Second copy")

        let triage = SkillTriage(store: store)
        let plan = triage.consolidationPlan(slug: "audit-ui", sourcePath: first, duplicatePaths: [second])
        var injected = false
        let result = triage.consolidateToShared(plan) { from, to in
            if !injected, to == second, from.hasSuffix("/replacement") {
                injected = true
                #expect(ShelfStore.isSymbolicLink(atPath: first))
                throw CocoaError(.fileWriteNoPermission)
            }
            try fm.moveItem(atPath: from, toPath: to)
        }

        #expect(injected)
        #expect(!result.success)
        #expect(try String(contentsOfFile: "\(vault)/SKILL.md", encoding: .utf8).contains("Original vault"))
        #expect(ShelfStore.isSymbolicLink(atPath: vault) == vaultIsShortcut)
        if vaultIsShortcut {
            #expect(try fm.destinationOfSymbolicLink(atPath: vault) == "../../original/audit-ui")
        }
        for (path, body) in [(first, "First copy"), (second, "Second copy")] {
            #expect(!ShelfStore.isSymbolicLink(atPath: path))
            #expect(try String(contentsOfFile: "\(path)/SKILL.md", encoding: .utf8).contains(body))
        }
        for path in [vault, first, second] {
            let siblings = try fm.contentsOfDirectory(atPath: (path as NSString).deletingLastPathComponent)
            #expect(!siblings.contains { $0.hasPrefix(".skillshelf-consolidation-") })
        }
    }

    @Test("Shortcut repair previews and uses the configured vault")
    func proposedShortcutRepairTarget() throws {
        let (root, store) = try makeIsolatedSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }
        var state = ShelfStateFile()
        state.syncSettings = SyncSettings(canonicalVaultPath: "~/vault")
        try store.saveState(state)

        let vault = "\(root)/vault/audit-ui"
        let shortcut = "\(root)/.claude/skills/audit-ui"
        try writeSkill(at: vault, name: "audit-ui", description: "Audit frontend UI.", body: "Configured vault copy")
        try writeSkill(at: "\(root)/.agents/skills/audit-ui", name: "audit-ui", description: "Audit frontend UI.", body: "Default vault copy")
        try fm.createDirectory(atPath: "\(root)/.claude/skills", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: shortcut, withDestinationPath: "\(root)/missing")

        let triage = SkillTriage(store: store)
        #expect(triage.proposedRepairTarget(brokenPath: shortcut) == vault)
        #expect(triage.repairBrokenSymlink(brokenPath: shortcut).success)
        #expect(try fm.destinationOfSymbolicLink(atPath: shortcut) == vault)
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
            targetHarnesses: ["grok", "dot"],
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
        let perSkillDotZip = "\(store.exportsRoot)/targets/dot-skills/writer.zip"
        #expect(FileManager.default.fileExists(atPath: perSkillDotZip))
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

    @Test("Parses nested metadata.version, falls back to top-level version, and upserts non-destructively")
    func frontmatterMetadataVersionReadWrite() {
        let specContent = """
        ---
        name: blog-writer
        description: Writes technical blog posts.
        metadata:
          author: realie
          version: "1.4.0"
        ---

        # Blog Writer
        Body text stays intact.
        """
        let parsedSpec = FrontmatterParser.parse(specContent)
        #expect(FrontmatterParser.extractVersion(from: parsedSpec.data) == "1.4.0")

        let legacyContent = """
        ---
        name: legacy-skill
        description: Legacy top-level version.
        version: "0.9.2"
        ---

        # Legacy
        """
        let parsedLegacy = FrontmatterParser.parse(legacyContent)
        #expect(FrontmatterParser.extractVersion(from: parsedLegacy.data) == "0.9.2")

        // Update existing metadata.version in place
        let updatedSpec = FrontmatterParser.upsertMetadataVersion(in: specContent, version: "2.0.0")
        let reparsedSpec = FrontmatterParser.parse(updatedSpec)
        #expect(FrontmatterParser.extractVersion(from: reparsedSpec.data) == "2.0.0")
        #expect(updatedSpec.contains("author: realie"))
        #expect(updatedSpec.contains("Body text stays intact."))

        // Insert metadata block when missing
        let inserted = FrontmatterParser.upsertMetadataVersion(in: legacyContent, version: "1.0.0")
        let reparsedInserted = FrontmatterParser.parse(inserted)
        #expect(FrontmatterParser.extractVersion(from: reparsedInserted.data) == "1.0.0")
        #expect(inserted.contains("# Legacy"))

        // Multiline description containing colons stays a string (not misparsed as a nested map)
        let colonDesc = """
        ---
        name: colon-skill
        description:
          Use when: user asks about colon parsing.
          Note: keep this as a scalar string.
        metadata:
          version: "2.0.0"
        ---
        # Body
        """
        let parsedColon = FrontmatterParser.parse(colonDesc)
        #expect(parsedColon.data["description"]?.stringValue == "Use when: user asks about colon parsing. Note: keep this as a scalar string.")
        #expect(FrontmatterParser.extractVersion(from: parsedColon.data) == "2.0.0")
    }

    @Test("Publishes immutable snapshots, detects drafts, diffs versions, and restores safely")
    func versionStoreLifecycle() throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        let skillDir = "\(root)/.agents/skills/demo-skill"
        try FileManager.default.createDirectory(atPath: skillDir, withIntermediateDirectories: true)
        let skillMd = "\(skillDir)/SKILL.md"
        try """
        ---
        name: demo-skill
        description: Demo skill for versioning tests.
        ---

        # Demo Skill
        Step 1: Say hello.
        """.write(toFile: skillMd, atomically: true, encoding: .utf8)

        let versionStore = SkillVersionStore(store: store)

        // 1. Starts unpublished
        let initial = versionStore.status(for: "demo-skill", skillDir: skillDir)
        #expect(initial.state == .unpublished)
        #expect(initial.statusBadgeText == "Draft")

        // 2. Publish v1
        let v1 = try versionStore.publish(slug: "demo-skill", skillDir: skillDir, note: "Initial release")
        #expect(v1.versionNumber == 1)
        #expect(v1.label == "v1")
        #expect(v1.semver == "1.0.0")
        #expect(v1.parentHash == nil)
        #expect(FileManager.default.fileExists(atPath: PathUtils.expandTilde(v1.archivePath, home: store.userHome)))

        let afterV1 = versionStore.status(for: "demo-skill", skillDir: skillDir)
        #expect(afterV1.state == .clean)
        #expect(afterV1.statusBadgeText == "v1 · Up to date")

        // Duplicate publish without edits is rejected
        #expect(throws: SkillVersionError.self) {
            try versionStore.publish(slug: "demo-skill", skillDir: skillDir)
        }

        // 3. Edit working copy -> Draft ahead of v1
        try """
        ---
        name: demo-skill
        description: Demo skill for versioning tests.
        metadata:
          version: "1.0.0"
        ---

        # Demo Skill
        Step 1: Say hello.
        Step 2: Run checks.
        """.write(toFile: skillMd, atomically: true, encoding: .utf8)

        let draftStatus = versionStore.status(for: "demo-skill", skillDir: skillDir)
        #expect(draftStatus.state == .draft)
        #expect(draftStatus.statusBadgeText == "Draft ahead of v1")

        let draftDiff = try versionStore.diff(slug: "demo-skill", skillDir: skillDir)
        #expect(draftDiff.additions == 1)
        #expect(draftDiff.unified.contains("+ Step 2: Run checks."))

        // 4. Publish v2
        let v2 = try versionStore.publish(slug: "demo-skill", skillDir: skillDir, note: "Add check step")
        #expect(v2.versionNumber == 2)
        #expect(v2.parentHash == v1.contentHash)

        // 5. Make an unsaved draft edit, then restore v1 -> draft should be silently backed up
        try """
        ---
        name: demo-skill
        description: Demo skill for versioning tests.
        ---

        # Unsaved Experiment
        """.write(toFile: skillMd, atomically: true, encoding: .utf8)

        let restored = try versionStore.restore(slug: "demo-skill", versionQuery: "v1", skillDir: skillDir)
        #expect(restored.versionNumber == 1)

        let restoredText = try String(contentsOfFile: skillMd, encoding: .utf8)
        #expect(restoredText.contains("Step 1: Say hello."))
        #expect(!restoredText.contains("Step 2: Run checks."))

        let backups = (try? FileManager.default.contentsOfDirectory(atPath: store.backupsDir(for: "demo-skill"))) ?? []
        #expect(backups.contains { $0.hasPrefix("pre-restore-") })

        let postRestore = versionStore.status(for: "demo-skill", skillDir: skillDir)
        #expect(postRestore.state == .clean)
        #expect(postRestore.currentVersion?.versionNumber == 1)
    }

    @Test("Auto-baselines untracked skills as v1 without modifying SKILL.md")
    func autoBaselineSilentV1() throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        let skillDir = "\(root)/.agents/skills/calm-skill"
        try FileManager.default.createDirectory(atPath: skillDir, withIntermediateDirectories: true)
        let skillMd = "\(skillDir)/SKILL.md"
        let original = """
        ---
        name: calm-skill
        description: Already working skill.
        ---

        # Calm Skill
        Works out of the box.
        """
        try original.write(toFile: skillMd, atomically: true, encoding: .utf8)

        let skill = Skill(
            id: "calm-skill",
            name: "Calm Skill",
            slug: "calm-skill",
            description: "Already working skill.",
            prompt: "# Calm Skill\nWorks out of the box.",
            realPath: skillDir,
            store: SkillStore(key: "shared", label: "Shared Vault", path: "\(root)/.agents/skills", category: .shared),
            updatedAt: PathUtils.isoTimestamp(),
            fileCount: 1,
            sizeBytes: original.utf8.count,
            apps: []
        )

        let versionStore = SkillVersionStore(store: store)
        let added = versionStore.ensureBaselines(for: [skill])
        #expect(added == 1)
        #expect(versionStore.ensureBaselines(for: [skill]) == 0)

        let afterDisk = try String(contentsOfFile: skillMd, encoding: .utf8)
        #expect(afterDisk == original)

        let status = versionStore.status(for: "calm-skill", skillDir: skillDir)
        #expect(status.state == .clean)
        #expect(status.statusBadgeText == "v1 · Up to date")

        try (original + "\nExtra line.").write(toFile: skillMd, atomically: true, encoding: .utf8)
        let editedStatus = versionStore.status(for: "calm-skill", skillDir: skillDir)
        #expect(editedStatus.state == .draft)
        #expect(editedStatus.statusBadgeText == "Draft ahead of v1")
    }

    @Test("Recognizes skills.sh lockfile provenance and flags updateAvailable when upstream hash differs")
    func skillsShLockfileProvenanceAndUpdateDetection() throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        let skillDir = "\(root)/.agents/skills/apple-design"
        try FileManager.default.createDirectory(atPath: skillDir, withIntermediateDirectories: true)
        try """
        ---
        name: apple-design
        description: Apple design principles.
        ---

        # Apple Design
        """.write(toFile: "\(skillDir)/SKILL.md", atomically: true, encoding: .utf8)

        let lockJson = """
        {
          "version": 3,
          "skills": {
            "apple-design": {
              "source": "emilkowalski/skill",
              "sourceType": "github",
              "sourceUrl": "https://github.com/emilkowalski/skill.git",
              "skillPath": "skills/apple-design/SKILL.md",
              "skillFolderHash": "e9f5b472dfb28d8cf29f64001b6c01ef94b8168b",
              "installedAt": "2026-07-27T17:09:49.712Z",
              "updatedAt": "2026-08-11T20:20:19.871Z"
            }
          }
        }
        """
        try lockJson.write(toFile: "\(root)/.agents/.skill-lock.json", atomically: true, encoding: .utf8)

        let client = SkillsShClient(store: store)
        let entry = client.lockEntry(for: "apple-design")
        #expect(entry?.source == "emilkowalski/skill")
        #expect(entry?.skillFolderPath == "skills/apple-design")
        #expect(entry?.githubRepoSlug == "emilkowalski/skill")

        let versionStore = SkillVersionStore(store: store)
        let skill = Skill(
            id: "apple-design",
            name: "Apple Design",
            slug: "apple-design",
            description: "Apple design principles.",
            prompt: "# Apple Design",
            realPath: skillDir,
            store: SkillStore(key: "shared", label: "Shared Vault", path: "\(root)/.agents/skills", category: .shared),
            updatedAt: "2026-08-11T20:20:19.871Z",
            fileCount: 1,
            sizeBytes: 80,
            apps: []
        )

        // ensureBaselines must NOT create a local v1 for skills.sh skills
        _ = versionStore.ensureBaselines(for: [skill])
        let initial = versionStore.status(for: "apple-design", skillDir: skillDir)
        #expect(initial.isManagedBySkillsSh == true)
        #expect(initial.history.isEmpty)
        #expect(initial.state == .clean)
        #expect(initial.statusBadgeText.hasPrefix("skills.sh · "))

        // Simulate upstream GitHub tree returning a newer SHA -> Update available
        var index = versionStore.loadIndex()
        var history = index.skills["apple-design"] ?? SkillVersionHistory(slug: "apple-design")
        history.provenance.upstreamHash = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
        index.skills["apple-design"] = history
        try versionStore.saveIndex(index)

        let updatedStatus = versionStore.status(for: "apple-design", skillDir: skillDir)
        #expect(updatedStatus.state == .updateAvailable)
        #expect(updatedStatus.statusBadgeText == "Update available")

        // Local edit on unforked skills.sh skill -> .localEdits
        try """
        ---
        name: apple-design
        description: Apple design principles.
        ---

        # Apple Design (Customized)
        """.write(toFile: "\(skillDir)/SKILL.md", atomically: true, encoding: .utf8)

        let editedStatus = versionStore.status(for: "apple-design", skillDir: skillDir)
        #expect(editedStatus.state == .localEdits)
        #expect(editedStatus.statusBadgeText == "Local edits")

        // Forking establishes v1 and stops nagging about upstream updates in header
        let forkedV1 = try versionStore.forkFromSkillsSh(slug: "apple-design", skillDir: skillDir)
        #expect(forkedV1.versionNumber == 1)
        let forkedStatus = versionStore.status(for: "apple-design", skillDir: skillDir)
        #expect(forkedStatus.isForkedFromSkillsSh == true)
        #expect(forkedStatus.state == .clean)
        #expect(forkedStatus.statusBadgeText == "v1 · Up to date")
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

    @Test("Watches skill folders only and ignores agent logs, brain transcripts, and database files")
    func watcherExcludesNoisyParentFoldersAndRuntimeArtifacts() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        try writeSkill(
            at: "\(root)/.agents/skills/emil-design-eng",
            name: "Emil Design Eng",
            description: "Design engineering.",
            body: "Keep UI fast."
        )

        let scanner = SkillScanner(store: store)
        let scan = await scanner.scanMachineSkills(includeHomeRepositories: false)

        #expect(scan.watchedFolders.contains("~/.agents/skills"))
        #expect(scan.watchedFolders.contains("~/.claude/skills"))
        #expect(!scan.watchedFolders.contains("~/.claude"))
        #expect(!scan.watchedFolders.contains("~/.codex"))
        #expect(!scan.watchedFolders.contains("~/.cursor"))
        #expect(!scan.watchedFolders.contains("~/.gemini"))
        #expect(!scan.watchedFolders.contains("~/.grok"))

        #expect(FSEventsWatcher.isMeaningfulEventPath("/Users/test/.agents/skills/animate/SKILL.md"))
        #expect(FSEventsWatcher.isMeaningfulEventPath("/Users/test/Library/Application Support/Claude/local-agent-mode-sessions/abc/skills/writer/SKILL.md"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/test/.gemini/antigravity/brain/conv-1/transcript.jsonl"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/test/.claude/projects/app/session.jsonl"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/test/.skillemetry/shelf/cached-scan.json"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/test/.cursor/skills/foo/state.sqlite-wal"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/test/.agents/skills/.DS_Store"))
    }

    @Test("Antigravity targets ~/.gemini/config/skills for toggles and sync even when legacy ~/.gemini/skills exists")
    func antigravityTargetsGeminiConfigSkills() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        let fm = FileManager.default
        let legacyGeminiDir = "\(root)/.gemini/skills"
        let configGeminiDir = "\(root)/.gemini/config/skills"
        try fm.createDirectory(atPath: legacyGeminiDir, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: configGeminiDir, withIntermediateDirectories: true)

        let claudeSkillPath = "\(root)/.claude/skills/saas-product-demo-video"
        try writeSkill(
            at: claudeSkillPath,
            name: "Saas Product Demo Video",
            description: "Build a short product film in Remotion.",
            body: "Cut to the beat."
        )
        let legacySkillPath = "\(legacyGeminiDir)/legacy-only-skill"
        try writeSkill(
            at: legacySkillPath,
            name: "Legacy Only Skill",
            description: "Existing legacy skill.",
            body: "Still discoverable."
        )

        let scanner = SkillScanner(store: store)
        let scan = await scanner.scanMachineSkills(includeHomeRepositories: false)

        let antigravityApp = try #require(scan.apps.first { $0.key == "gemini" })
        #expect(antigravityApp.path == "~/.gemini/config/skills")
        #expect(scan.skills.contains { $0.slug == "legacy-only-skill" })

        let syncEngine = ShelfSyncEngine(store: store)
        #expect(syncEngine.resolveLocalHarnessSkillsDir("gemini", state: store.loadState()) == configGeminiDir)

        let targetSkill = try #require(scan.skills.first { $0.slug == "saas-product-demo-video" })
        let toggleResult = store.toggleSkillApp(skill: targetSkill, app: "gemini", enabled: true, scanResult: scan)
        #expect(toggleResult.success)

        let expectedLink = "\(configGeminiDir)/saas-product-demo-video"
        let legacyLink = "\(legacyGeminiDir)/saas-product-demo-video"
        #expect(ShelfStore.isSymbolicLink(atPath: expectedLink))
        #expect(!fm.fileExists(atPath: legacyLink) && !ShelfStore.isSymbolicLink(atPath: legacyLink))
        let dest = try fm.destinationOfSymbolicLink(atPath: expectedLink)
        #expect(ShelfStore.resolveRealPath(dest) == ShelfStore.resolveRealPath(claudeSkillPath))
    }

    @Test("Unifies Claude harness, suppresses retired Desktop/Duet rows, and detects Cowork uploads via plugins.json")
    func unifiedClaudeHarnessAndCoworkDetection() async throws {
        let (root, store) = try makeIsolatedSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        let fm = FileManager.default
        try writeSkill(at: "\(root)/.agents/skills/bro", name: "Bro", description: "Plain language.", body: "Be clear.")
        try writeSkill(at: "\(root)/.agents/skills/cowork-only", name: "Cowork Only", description: "Uploaded only.", body: "Run in cowork.")
        try writeSkill(at: "\(root)/.agents/skills/legacy-disabled", name: "Legacy Disabled", description: "Was disabled in Desktop.", body: "Stay off.")

        try fm.createDirectory(atPath: "\(root)/.claude/skills", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: "\(root)/.claude/skills/bro", withDestinationPath: "\(root)/.agents/skills/bro")

        // Create Claude Desktop plugin-list + rpm entries for `bro`, `cowork-only`, and `legacy-disabled`
        let rpmBro = "\(root)/Library/Application Support/Claude/local-agent-mode-sessions/acc1/org1/rpm/plugin_bro"
        let rpmCowork = "\(root)/Library/Application Support/Claude/local-agent-mode-sessions/acc1/org1/rpm/plugin_cowork"
        let rpmLegacy = "\(root)/Library/Application Support/Claude/local-agent-mode-sessions/acc1/org1/rpm/plugin_legacy"
        try writeSkill(at: "\(rpmBro)/skills/bro", name: "Bro", description: "Plain language.", body: "Be clear.")
        try writeSkill(at: "\(rpmCowork)/skills/cowork-only", name: "Cowork Only", description: "Uploaded only.", body: "Run in cowork.")
        try writeSkill(at: "\(rpmLegacy)/skills/legacy-disabled", name: "Legacy Disabled", description: "Was disabled in Desktop.", body: "Stay off.")

        let pluginListDir = "\(root)/Library/Application Support/Claude/plugin-list/acc1/org1"
        try fm.createDirectory(atPath: pluginListDir, withIntermediateDirectories: true)
        let pluginsJSON = """
        {
          "plugins": [
            {"id": "bro@My Uploads", "name": "bro", "enabled": true, "installPath": "\(rpmBro)"},
            {"id": "cowork-only@My Uploads", "name": "cowork-only", "enabled": true, "installPath": "\(rpmCowork)"},
            {"id": "legacy-disabled@My Uploads", "name": "legacy-disabled", "enabled": true, "installPath": "\(rpmLegacy)"}
          ]
        }
        """
        try pluginsJSON.write(toFile: "\(pluginListDir)/plugins.json", atomically: true, encoding: .utf8)

        // Seed legacy state.json with retired claude-duet & legacy claude-desktop disable record
        let legacyRealPath = ShelfStore.resolveRealPath("\(root)/.agents/skills/legacy-disabled")
        let legacySkillId = PathUtils.sha1Prefix(legacyRealPath, length: 16)
        var legacyState = store.loadState()
        legacyState.customHarnesses = [
            CustomHarness(key: "claude-duet", label: "Claude Duet", globalPath: "~/.skillemetry/exports/targets/claude-duet", enabled: true, deliveryKind: .cloudExport)
        ]
        legacyState.cloudTargetSkills = ["claude-duet": ["bro"]]
        legacyState.disabledSkills = [
            DisabledSkillRecord(
                skillId: legacySkillId,
                app: "claude-desktop",
                slug: "legacy-disabled",
                originalPath: PathUtils.toTilde("\(rpmLegacy)/skills/legacy-disabled", home: root),
                quarantinePath: "",
                isSymlink: false,
                disabledAt: PathUtils.isoTimestamp()
            )
        ]
        try store.saveState(legacyState)

        let scanner = SkillScanner(store: store)
        let scan = await scanner.scanMachineSkills(includeHomeRepositories: false)

        // Single unified Claude harness; no retired claude-desktop or claude-duet apps
        let claudeApp = try #require(scan.apps.first { $0.key == "claude" })
        #expect(claudeApp.label == "Claude")
        #expect(!scan.apps.contains { $0.key == "claude-desktop" || $0.key == "claude-duet" })

        let bro = try #require(scan.skills.first { $0.slug == "bro" })
        let broClaude = try #require(bro.apps.first { $0.app == "claude" })
        #expect(broClaude.enabled)
        #expect(broClaude.surfaces == ["Code", "Cowork"])
        #expect(!bro.apps.contains { $0.app == "claude-duet" || $0.app == "claude-desktop" })

        // Legacy claude-desktop disable record must remain disabled under unified claude (not revived by plugins.json)
        let legacySkill = try #require(scan.skills.first { $0.slug == "legacy-disabled" })
        let legacyClaude = try #require(legacySkill.apps.first { $0.app == "claude" })
        #expect(legacyClaude.enabled == false)
        #expect(!legacySkill.apps.contains { $0.app == "claude-desktop" })

        let coworkOnly = try #require(scan.skills.first { $0.slug == "cowork-only" })
        let coworkEntry = try #require(coworkOnly.apps.first { $0.app == "claude" })
        #expect(coworkEntry.enabled)
        #expect(coworkEntry.surfaces == ["Cowork"])

        // Disabling cowork-only in Claude marks it disabled without deleting Claude Desktop's rpm cache
        let disableRes = store.toggleSkillApp(skill: coworkOnly, app: "claude", enabled: false, scanResult: scan)
        #expect(disableRes.success)
        #expect(fm.fileExists(atPath: "\(rpmCowork)/skills/cowork-only/SKILL.md"))

        let scanAfterDisable = await scanner.scanMachineSkills(includeHomeRepositories: false)
        let coworkAfter = try #require(scanAfterDisable.skills.first { $0.slug == "cowork-only" })
        #expect(coworkAfter.apps.first { $0.app == "claude" }?.enabled == false)

        // Re-enabling cowork-only restores Cowork-only state WITHOUT creating a ~/.claude/skills Code symlink
        let reenableRes = store.toggleSkillApp(skill: coworkAfter, app: "claude", enabled: true, scanResult: scanAfterDisable)
        #expect(reenableRes.success)
        #expect(!fm.fileExists(atPath: "\(root)/.claude/skills/cowork-only") && !ShelfStore.isSymbolicLink(atPath: "\(root)/.claude/skills/cowork-only"))

        let scanAfterReenable = await scanner.scanMachineSkills(includeHomeRepositories: false)
        let coworkReenabled = try #require(scanAfterReenable.skills.first { $0.slug == "cowork-only" })
        #expect(coworkReenabled.apps.first { $0.app == "claude" }?.enabled == true)
        #expect(coworkReenabled.apps.first { $0.app == "claude" }?.surfaces == ["Cowork"])

        // Re-enabling a legacy claude-desktop disabled skill clears the legacy record and restores Cowork-only cleanly
        let reenableLegacy = store.toggleSkillApp(skill: legacySkill, app: "claude", enabled: true, scanResult: scan)
        #expect(reenableLegacy.success)
        #expect(!fm.fileExists(atPath: "\(root)/.claude/skills/legacy-disabled"))
        let scanAfterLegacyReenable = await scanner.scanMachineSkills(includeHomeRepositories: false)
        let legacyReenabled = try #require(scanAfterLegacyReenable.skills.first { $0.slug == "legacy-disabled" })
        #expect(legacyReenabled.apps.first { $0.app == "claude" }?.enabled == true)
        #expect(legacyReenabled.apps.first { $0.app == "claude" }?.surfaces == ["Cowork"])
    }
}
