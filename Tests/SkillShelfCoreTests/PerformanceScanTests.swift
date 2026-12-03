import Foundation
import Synchronization
import Testing
@testable import SkillShelfCore

@Suite("Scan and sync reuse")
struct PerformanceScanTests {
    private func makeStore() throws -> ShelfStore {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("skillshelf-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return ShelfStore(userHome: root.resolvingSymlinksInPath().path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)
    }

    @Test("Physical contents are shared across links while copies and broken locations remain distinct")
    func scanFingerprints() async throws {
        let fm = FileManager.default
        let store = try makeStore()
        let home = store.userHome
        defer { try? fm.removeItem(atPath: home) }

        let canonical = "\(home)/.agents/skills/writer"
        let independent = "\(home)/.grok/skills/writer"
        for (path, notes) in [(canonical, "Original"), (independent, "Drifted")] {
            try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
            try "---\nname: Writer\n---\nWrite precisely.\n".write(
                toFile: "\(path)/SKILL.md", atomically: true, encoding: .utf8
            )
            try notes.write(toFile: "\(path)/notes.txt", atomically: true, encoding: .utf8)
        }

        try fm.createDirectory(atPath: "\(home)/.claude/skills", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: "\(home)/.codex/skills", withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: "\(home)/.claude/skills/write-alias", withDestinationPath: "../../.agents/skills/writer")
        try fm.createSymbolicLink(atPath: "\(home)/.codex/skills/writer", withDestinationPath: canonical)
        try fm.createSymbolicLink(atPath: "\(home)/.claude/skills/missing", withDestinationPath: "../../.agents/skills/missing")

        let (scan, fingerprints) = await SkillScanner(store: store)
            .scanMachineSkillsWithFingerprints(includeHomeRepositories: false)
        #expect(Set(fingerprints.keys) == [canonical, independent])
        #expect(fingerprints[canonical]?.contentHash == SkillScanner.computeDirectoryFingerprint(at: canonical).contentHash)
        #expect(fingerprints[canonical]?.fileCount == 2)
        #expect(fingerprints[canonical]?.contentHash != fingerprints[independent]?.contentHash)
        #expect(scan.skills.count == 3)

        let skill = try #require(scan.skills.first { $0.realPath == canonical })
        #expect(skill.prompt == "Write precisely.")
        let claude = try #require(skill.apps.first { $0.app == "claude" })
        #expect(claude.path == "~/.claude/skills/write-alias")
        #expect(claude.targetPath == "~/.agents/skills/writer")
        #expect(claude.kind == .link)
        #expect(claude.drifted == true)
        #expect(skill.apps.contains { $0.app == "codex" && $0.kind == .link && $0.drifted == true })
        let independentSkill = try #require(scan.skills.first { $0.realPath == independent })
        #expect(independentSkill.apps.contains { $0.app == "grok" && $0.kind == .copy && $0.drifted == true })

        let broken = try #require(scan.skills.first { $0.slug == "missing" })
        #expect(broken.invalid == true)
        #expect(broken.apps.contains { $0.app == "claude" && $0.kind == .broken })

        let collapsed = ShelfHierarchyAnalyzer.collapseStandaloneSkills(scan.skills, apps: scan.apps, home: home)
        #expect(collapsed.first { $0.skill.slug == "writer" }?.hasDrift == true)
        #expect(collapsed.first { $0.skill.slug == "missing" }?.hasDrift == false)
    }

    @Test("Sync reports work phases and writes the refreshed vault fingerprint")
    func syncPhasesAndManifest() async throws {
        let fm = FileManager.default
        let store = try makeStore()
        defer { try? fm.removeItem(atPath: store.userHome) }

        let source = "\(store.userHome)/.agents/skills/writer"
        try fm.createDirectory(atPath: source, withIntermediateDirectories: true)
        try "---\nname: Writer\n---\nWrite precisely.\n".write(
            toFile: "\(source)/SKILL.md", atomically: true, encoding: .utf8
        )
        let engine = ShelfSyncEngine(store: store)
        let (set, _) = try engine.upsertSkillSet(name: "Writing", skillSlugs: ["writer"], targetHarnesses: ["grok"])
        let phases = Mutex<[ShelfSyncPhase]>([])
        let outcome = try await engine.runSync(options: .init(setId: set.id, includeHomeRepositories: false)) { phase in
            phases.withLock { $0.append(phase) }
        }

        #expect(phases.withLock { $0 } == [
            .scanningSources, .consolidating, .linkingSkills, .buildingExports, .refreshingLibrary, .writingManifest
        ])
        let manifest = try JSONDecoder().decode(
            VaultManifest.self, from: Data(contentsOf: URL(fileURLWithPath: store.manifestFilePath))
        )
        let writer = try #require(manifest.skills.first { $0.slug == "writer" })
        let fingerprint = try #require(outcome.fingerprintsByRealPath[source])
        #expect(writer.contentHash == fingerprint.contentHash)
        #expect(writer.fileCount == fingerprint.fileCount)
        #expect(outcome.report.exports.count == 1)
    }

    @Test("Version statuses can reflect the exact scan while direct lookup reflects newer disk contents")
    func versionStatusesUseScannedFingerprint() async throws {
        let fm = FileManager.default
        let store = try makeStore()
        defer { try? fm.removeItem(atPath: store.userHome) }
        let path = "\(store.userHome)/.agents/skills/writer"
        try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        let markdown = "\(path)/SKILL.md"
        try "---\nname: Writer\nversion: 1.0.0\n---\nOriginal.\n".write(
            toFile: markdown, atomically: true, encoding: .utf8
        )
        let scan = await SkillScanner(store: store).scanMachineSkillsWithFingerprints(includeHomeRepositories: false)
        try "---\nname: Writer\nversion: 2.0.0\n---\nChanged.\n".write(
            toFile: markdown, atomically: true, encoding: .utf8
        )

        let versions = SkillVersionStore(store: store)
        let fromScan = try #require(versions.allStatuses(
            for: scan.result.skills, fingerprintsByRealPath: scan.fingerprintsByRealPath
        )["writer"])
        let live = try #require(versions.allStatuses(for: scan.result.skills)["writer"])
        #expect(fromScan.declaredVersion == "1.0.0")
        #expect(fromScan.workingHash == scan.fingerprintsByRealPath[path]?.contentHash)
        #expect(live.declaredVersion == "2.0.0")
        #expect(live.workingHash != fromScan.workingHash)
    }
}
