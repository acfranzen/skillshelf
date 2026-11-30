import SkillShelfCore
import Testing
@testable import SkillShelfApp

@MainActor
struct AppModelSearchTests {
    private let home = "/private/tmp/skillshelf-app-search-fixture"

    private func makeModel() -> AppModel {
        AppModel(store: ShelfStore(userHome: home, skillemetryHome: "\(home)/.skillemetry"))
    }

    private func publish(_ skills: [Skill], to model: AppModel) {
        var result = ScanResult.empty
        result.skills = skills
        model.scanResult = result
        model.applyScanCaches(AppModel.buildScanCaches(for: result, home: home))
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
        #expect(model.menuFilteredSkills.map(\.id) == ["Alpha", "Zebra"])

        model.sidebarSelection = .attention
        model.searchText = ""
        model.sidebarSelection = .all
        #expect(model.flatCollapsedSkills.map(\.skill.id) == ["Zebra", "Alpha"])
        #expect(model.groupedBrowserContent.packs.map(\.id) == ["superpowers"])
    }

    private func skill(
        _ id: String,
        slug: String? = nil,
        storeKey: String = "fixture",
        storeLabel: String? = nil,
        category: StoreCategory? = nil,
        harness: String? = nil
    ) -> Skill {
        let path = "\(home)/skills/\(id)"
        let apps = harness.map { [SkillAppEntry(app: $0, path: path, kind: .copy, enabled: true)] } ?? []
        return Skill(
            id: id,
            name: id,
            slug: slug ?? id,
            description: category == .plugin ? "Plugin copy" : "",
            prompt: id,
            realPath: path,
            store: SkillStore(key: storeKey, label: storeLabel ?? "Fixture", path: path, category: category),
            updatedAt: "2026-11-30T00:00:00Z",
            fileCount: 1,
            sizeBytes: 1,
            apps: apps
        )
    }
}
