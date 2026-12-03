import Foundation
import SkillShelfCore
import Testing
@testable import SkillShelfApp

@MainActor
struct AppModelSidebarTests {
    @Test("Sidebar section order and collapsed sections survive reopening")
    func sectionPreferences() throws {
        let suite = "SkillShelfSidebarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShelfStore(userHome: FileManager.default.temporaryDirectory.appendingPathComponent(suite).path)
        let model = AppModel(store: store, sidebarDefaults: defaults)

        #expect(model.sidebarSectionOrder == [.library, .sources, .skillSets, .harnesses, .locations])
        #expect(model.sidebarSectionOrder.allSatisfy { model.isSidebarSectionExpanded($0) })
        model.moveSidebarSection(.harnesses, to: 1)
        model.moveSidebarSection(.library, to: 4)
        model.setSidebarSection(.library, expanded: false)
        model.setSidebarSection(.harnesses, expanded: false)
        model.setSidebarSection(.library, expanded: true)

        let reopened = AppModel(store: store, sidebarDefaults: defaults)
        #expect(reopened.sidebarSectionOrder == [.harnesses, .sources, .skillSets, .locations, .library])
        #expect(!reopened.isSidebarSectionExpanded(.harnesses))
        #expect(reopened.isSidebarSectionExpanded(.library))
    }

    @Test("Saved order keeps known sections and inserts missing Sources right after Library")
    func incompleteSectionOrder() throws {
        let suite = "SkillShelfSidebarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ShelfStore(userHome: FileManager.default.temporaryDirectory.appendingPathComponent(suite).path)
        defaults.set(["harnesses", "repositories", "harnesses", "library"], forKey: "skillshelf.sidebar.sectionOrder")

        let model = AppModel(store: store, sidebarDefaults: defaults)
        #expect(model.sidebarSectionOrder == [.harnesses, .library, .sources, .skillSets, .locations])
    }

    @Test("Hiding a selected harness preserves the catalog and persists while detection changes")
    func harnessVisibility() async throws {
        let suite = "SkillShelfSidebarTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let store = ShelfStore(userHome: home.path)
        let harness = CustomHarness(key: "fixture-agent", label: "Fixture Agent", globalPath: "~/fixture-agent/skills")
        let shelf = ShelfStateFile(customHarnesses: [harness])
        try store.saveState(shelf)
        let model = AppModel(store: store, sidebarDefaults: defaults)
        await model.refreshScan()
        try #require(model.sidebarHarnesses.contains { $0.key == harness.key })

        let catalog = model.primaryHarnesses
        model.sidebarSelection = .app(harness.key, subStoreKey: "shared")
        model.hideSidebarHarness(harness.key)
        #expect(model.sidebarSelection == .all)
        #expect(model.primaryHarnesses == catalog)
        #expect(model.hiddenSidebarHarnesses.map(\.key) == [harness.key])
        #expect(!model.sidebarHarnesses.contains { $0.key == harness.key })
        #expect(store.loadState().customHarnesses == [harness])

        try store.saveState(ShelfStateFile())
        let reopened = AppModel(store: store, sidebarDefaults: defaults)
        await reopened.refreshScan()
        #expect(reopened.hiddenSidebarHarnesses.isEmpty)
        try store.saveState(shelf)
        await reopened.refreshScan()
        #expect(reopened.hiddenSidebarHarnesses.map(\.key) == [harness.key])

        reopened.setSidebarSection(.harnesses, expanded: false)
        reopened.showSidebarHarness(harness.key)
        #expect(reopened.isSidebarSectionExpanded(.harnesses))
        #expect(reopened.hiddenSidebarHarnesses.isEmpty)
        #expect(reopened.sidebarHarnesses.contains { $0.key == harness.key })

        let restored = AppModel(store: store, sidebarDefaults: defaults)
        await restored.refreshScan()
        #expect(restored.sidebarHarnesses.contains { $0.key == harness.key })
    }
}
