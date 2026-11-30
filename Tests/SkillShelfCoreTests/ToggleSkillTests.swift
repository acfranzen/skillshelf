import Foundation
import Testing
@testable import SkillShelfCore

struct ToggleSkillTests {
    @Test("Repeated disable preserves the original relative symlink for restore")
    func restoresRelativeSymlinkAfterRepeatedDisable() async throws {
        let fm = FileManager.default
        let temporaryDirectory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temporaryDirectory) }

        let root = temporaryDirectory.resolvingSymlinksInPath().path
        let store = ShelfStore(userHome: root, skillemetryHome: "\(root)/.skillemetry")
        let vaultSkill = "\(root)/.agents/skills/relative-link"
        let harnessDirectory = "\(root)/.claude/skills"
        let link = "\(harnessDirectory)/relative-link"
        let target = "../../.agents/skills/relative-link"
        try fm.createDirectory(atPath: vaultSkill, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: harnessDirectory, withIntermediateDirectories: true)
        try """
        ---
        name: relative-link
        description: Tests relative skill shortcuts.
        ---
        """.write(toFile: "\(vaultSkill)/SKILL.md", atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: target)

        let scanner = SkillScanner(store: store)
        let scan = await scanner.scanMachineSkills(includeHomeRepositories: false)
        let skill = try #require(scan.skills.first(where: { $0.slug == "relative-link" }))

        for _ in 0..<2 {
            let result = store.toggleSkillApp(skill: skill, app: "claude", enabled: false, scanResult: scan)
            #expect(result.success)
            #expect(result.appChanges[skill.id]?.first?.enabled == false)
        }
        #expect(store.loadState().disabledSkills.first?.symlinkTarget == target)

        let restore = store.toggleSkillApp(skill: skill, app: "claude", enabled: true, scanResult: scan)
        #expect(restore.success)
        #expect(restore.appChanges[skill.id]?.first?.enabled == true)
        #expect(try fm.destinationOfSymbolicLink(atPath: link) == target)
        #expect(fm.fileExists(atPath: "\(link)/SKILL.md"))
    }
}
