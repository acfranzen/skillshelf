import Foundation
import SkillShelfCore
import Testing
@testable import SkillShelfApp

@MainActor
struct AppModelSettingsTests {
    @Test("A setting gives immediate feedback then persists without rescanning")
    func updateSetting() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ShelfStore(userHome: url.path)
        try store.saveState(ShelfStateFile())
        let model = AppModel(store: store)

        model.setNotificationsEnabled(false)
        #expect(!model.notificationsEnabled)
        #expect(!model.canMutateLibrary)
        try await waitForSetting(model)

        #expect(store.loadState().syncSettings?.notificationsEnabled == false)
        #expect(!model.notificationsEnabled)
        #expect(!model.isScanning)
    }

    @Test("A setting rolls back its feedback after a failed write")
    func failedSetting() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let blockedStore = url.appendingPathComponent("blocked")
        try Data([0]).write(to: blockedStore)
        let model = AppModel(store: ShelfStore(userHome: url.path, skillemetryHome: blockedStore.path))

        model.setAutoSyncWatcher(true)
        #expect(model.autoSyncWatcherEnabled)
        try await waitForSetting(model)

        #expect(!model.autoSyncWatcherEnabled)
        #expect(model.statusBanner != nil)
        #expect(!model.isScanning)
    }

    @Test("A setting written after a cloud switch keeps the confirmed cloud state")
    func preserveConfirmedCloudState() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let directory = url.appendingPathComponent(".agents/skills/writer")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "---\nname: writer\n---\nFixture.".write(
            to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8
        )
        let store = ShelfStore(userHome: url.path)
        let model = AppModel(store: store)
        await model.refreshScan(reason: .startup)
        let skill = try #require(model.scanResult.skills.first)
        model.onToast = { toast in
            if toast.title == skill.name {
                #expect(model.isScanning)
                model.setNotificationsEnabled(false)
            }
        }
        defer { model.onToast = nil }

        model.executeToggleSkillApp(skill, appKey: "dot", enabled: true)
        try await waitForSetting(model)
        await model.refreshScan(reason: .manual)

        #expect(model.state.cloudTargetSkills?["dot"] == [skill.slug])
        #expect(store.loadState().cloudTargetSkills?["dot"] == [skill.slug])
        #expect(!model.notificationsEnabled)
    }

    private func waitForSetting(_ model: AppModel) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !model.canMutateLibrary && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(model.canMutateLibrary)
    }
}
