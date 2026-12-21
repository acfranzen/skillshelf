import Foundation
import SkillShelfCore
import Testing
@testable import SkillShelfApp

@MainActor
struct AppModelSearchTests {
    private let home = "/private/tmp/skillshelf-app-search-fixture"

    private func makeModel(
        homePath: String? = nil,
        defaults: UserDefaults? = nil
    ) -> AppModel {
        let resolvedHome = homePath ?? home
        let resolvedDefaults = defaults ?? UserDefaults(suiteName: "SkillShelfSearchTests.\(UUID().uuidString)")!
        return AppModel(
            store: ShelfStore(userHome: resolvedHome, skillemetryHome: "\(resolvedHome)/.skillemetry"),
            sidebarDefaults: resolvedDefaults
        )
    }

    private func publish(_ skills: [Skill], to model: AppModel, homePath: String? = nil) {
        var result = ScanResult.empty
        result.skills = skills
        model.scanResult = result
        model.applyScanCaches(AppModel.buildScanCaches(for: result, home: homePath ?? home))
    }

    @Test("Search surfaces retain their field rules and refresh an existing query when the catalog changes")
    func searchFieldsAndRefresh() {
        let model = makeModel()
        let featured = skill("alpha", storeLabel: "Workbench", harness: "Codex")
        let otherSkills = (0..<40).map { skill("ordinary-\($0)") }
        model.launcherQuery = "  CODEX\n"
        model.commandKQuery = "codex"
        model.menuSearchText = "codex"
        model.skillSetFilter = "codex"
        publish([featured] + otherSkills, to: model)

        #expect(model.launcherFilteredSkills.map(\.skill.id) == ["alpha"])
        #expect(model.commandKMatches.map(\.skill.id) == ["alpha"])
        #expect(model.menuFilteredSkills.isEmpty)
        #expect(model.skillSetMatches.isEmpty)

        model.menuSearchText = " WORKBENCH "
        model.skillSetFilter = "Workbench"
        #expect(model.menuFilteredSkills.map(\.id) == ["alpha"])
        #expect(model.skillSetMatches.isEmpty)

        model.menuSearchText = ""
        model.launcherQuery = ""
        model.commandKQuery = ""
        model.skillSetFilter = ""
        #expect(model.menuFilteredSkills.count == 40)
        #expect(model.launcherFilteredSkills.count == 40)
        #expect(model.commandKMatches.count == 41)
        #expect(model.skillSetMatches.count == 41)

        model.menuSearchText = "workbench"
        model.menuQuickLookSkillId = featured.id
        publish([skill("replacement", storeLabel: "Workbench")], to: model)
        #expect(model.menuFilteredSkills.map(\.id) == ["replacement"])
        #expect(model.menuQuickLookSkill == nil)
    }

    @Test("Library keeps pack membership and ranks the matching copies when a search narrows a slug")
    func librarySearchAndSort() {
        let model = makeModel()
        let shared = skill("Zebra", slug: "writer", category: .shared)
        let plugin = skill("Writer", slug: "Writer", storeKey: "superpowers-pack", category: .plugin)
        let standalone = skill("Alpha")
        publish([shared, plugin, standalone], to: model)

        #expect(model.flatCollapsedSkills.map(\.skill.id) == ["Alpha", "Zebra"])
        #expect(model.flatCollapsedSkills.last?.variants.map(\.id) == ["Zebra", "Writer"])
        #expect(model.groupedBrowserContent.packs.map(\.id) == ["superpowers"])
        #expect(model.groupedBrowserContent.standalone.last?.variants.map(\.id) == ["Zebra"])

        model.sortOrder = .nameDesc
        #expect(model.flatCollapsedSkills.map(\.skill.id) == ["Zebra", "Alpha"])
        #expect(model.groupedBrowserContent.standalone.map(\.skill.id) == ["Zebra", "Alpha"])

        model.searchText = " Superpowers-Pack "
        #expect(model.flatCollapsedSkills.isEmpty)
        model.searchText = " plugin "
        #expect(model.flatCollapsedSkills.map(\.skill.id) == ["Writer"])
        #expect(model.groupedBrowserContent.packs.isEmpty)
        #expect(model.menuFilteredSkills.map(\.id) == ["Zebra", "Alpha"])

        model.sidebarSelection = .attention
        model.searchText = ""
        model.sidebarSelection = .all
        #expect(model.flatCollapsedSkills.map(\.skill.id) == ["Zebra", "Alpha"])
        #expect(model.groupedBrowserContent.packs.map(\.id) == ["superpowers"])
    }

    @Test("Menu bar popover follows the main app sort order including usage sorts and persists across launches")
    func menuBarMirrorsMainAppSortOrder() throws {
        let suite = "SkillShelfSortTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempHome = FileManager.default.temporaryDirectory
            .appendingPathComponent(suite, isDirectory: true).path
        defer { try? FileManager.default.removeItem(atPath: tempHome) }

        let model = makeModel(homePath: tempHome, defaults: defaults)
        #expect(model.sortOrder == .mostUsed)

        let alpha = skill("Alpha", slug: "alpha", harnesses: ["claude"], updatedAt: "2026-10-01T00:00:00Z")
        let middle = skill("Middle", slug: "middle", harnesses: ["claude", "codex", "cursor"], updatedAt: "2026-12-01T00:00:00Z")
        let zebra = skill("Zebra", slug: "zebra", harnesses: [], updatedAt: "2026-11-01T00:00:00Z")
        publish([alpha, middle, zebra], to: model, homePath: tempHome)

        let now = Date()
        let twoDaysAgo = UsageDateFormat.isoString(from: now.addingTimeInterval(-2 * 86_400))
        let oneHourAgo = UsageDateFormat.isoString(from: now.addingTimeInterval(-3_600))
        let sixtyDaysAgo = UsageDateFormat.isoString(from: now.addingTimeInterval(-60 * 86_400))

        // Zebra: 3 recent uses (top for 30d); Alpha: 5 old uses (top for All Time); Middle: 1 use 1h ago (top for Recently Used)
        let records: [SkillInvocationRecord] = [
            invocation("z1", slug: "zebra", at: twoDaysAgo),
            invocation("z2", slug: "zebra", at: twoDaysAgo),
            invocation("z3", slug: "zebra", at: twoDaysAgo),
            invocation("m1", slug: "middle", at: oneHourAgo),
            invocation("a1", slug: "alpha", at: sixtyDaysAgo),
            invocation("a2", slug: "alpha", at: sixtyDaysAgo),
            invocation("a3", slug: "alpha", at: sixtyDaysAgo),
            invocation("a4", slug: "alpha", at: sixtyDaysAgo),
            invocation("a5", slug: "alpha", at: sixtyDaysAgo),
        ]
        for record in records {
            try model.usageStore.insertInvocation(record)
        }
        model.reloadUsageSummaries()

        // Default: Most Used (30d)
        #expect(model.menuFilteredSkills.map(\.id) == ["Zebra", "Middle", "Alpha"])
        #expect(model.commandKMatches.map(\.skill.id) == ["Zebra", "Middle", "Alpha"])
        #expect(model.launcherFilteredSkills.map(\.skill.id) == ["Zebra", "Middle", "Alpha"])

        // Search preserves active sort order
        model.menuSearchText = "a" // matches Alpha and Zebra
        #expect(model.menuFilteredSkills.map(\.id) == ["Zebra", "Alpha"])
        model.menuSearchText = ""

        // Most Used (All Time)
        model.sortOrder = .mostUsedAllTime
        #expect(model.menuFilteredSkills.map(\.id) == ["Alpha", "Zebra", "Middle"])

        // Recently Used
        model.sortOrder = .recentlyUsed
        #expect(model.menuFilteredSkills.map(\.id) == ["Middle", "Zebra", "Alpha"])

        // Recently Updated
        model.sortOrder = .updated
        #expect(model.menuFilteredSkills.map(\.id) == ["Middle", "Zebra", "Alpha"])

        // Most Harnesses
        model.sortOrder = .mostHarnesses
        #expect(model.menuFilteredSkills.map(\.id) == ["Middle", "Alpha", "Zebra"])

        // Name (A-Z)
        model.sortOrder = .nameAsc
        #expect(model.menuFilteredSkills.map(\.id) == ["Alpha", "Middle", "Zebra"])

        // Persists across relaunch
        model.sortOrder = .recentlyUsed
        let reopened = makeModel(homePath: tempHome, defaults: defaults)
        #expect(reopened.sortOrder == .recentlyUsed)
    }

    private func invocation(_ id: String, slug: String, at iso: String) -> SkillInvocationRecord {
        SkillInvocationRecord(
            id: id,
            skillSlug: slug,
            rawSkillName: slug,
            harness: "claude",
            surface: "cli",
            invokedAt: iso,
            sessionId: nil,
            projectPath: nil,
            sourcePath: "/tmp/test.jsonl",
            sourceOffset: 0,
            signalKind: .skillTool,
            confidence: .high
        )
    }

    private func skill(
        _ id: String,
        slug: String? = nil,
        storeKey: String = "fixture",
        storeLabel: String? = nil,
        category: StoreCategory? = nil,
        harness: String? = nil,
        harnesses: [String]? = nil,
        updatedAt: String = "2026-11-30T00:00:00Z"
    ) -> Skill {
        let path = "\(home)/skills/\(id)"
        let appKeys = harnesses ?? (harness.map { [$0] } ?? [])
        let apps = appKeys.map { SkillAppEntry(app: $0, path: path, kind: .copy, enabled: true) }
        return Skill(
            id: id,
            name: id,
            slug: slug ?? id,
            description: category == .plugin ? "Plugin copy" : "",
            prompt: id,
            realPath: path,
            store: SkillStore(key: storeKey, label: storeLabel ?? "Fixture", path: path, category: category),
            updatedAt: updatedAt,
            fileCount: 1,
            sizeBytes: 1,
            apps: apps
        )
    }
}
