import Foundation
import SkillShelfCore
import Testing
@testable import SkillShelfApp

@MainActor
struct AppModelRefreshTests {
    @Test("A write refresh queued during startup publishes after the in-flight catalog")
    func refreshQueuedDuringStartup() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let store = ShelfStore(userHome: home.path, skillemetryHome: home.appendingPathComponent(".skillemetry").path)
        try makeSkill("first", home: home)
        _ = await SkillScanner(store: store).scanMachineSkillsWithFingerprints(includeHomeRepositories: false)
        try #require(store.loadCachedScan()?.skills.map(\.slug) == ["first"])
        try makeSkill("second", home: home)

        let model = AppModel(store: store)
        var publications: [Int] = []
        model.onStatusBadgeChanged = { count, _ in
            #expect(model.isScanning)
            #expect(model.flatCollapsedSkills.count == count)
            publications.append(count)
        }
        defer { model.onStatusBadgeChanged = nil }

        let startup = Task { await model.refreshScan(reason: .startup) }
        try await waitUntilScanning(model)
        await model.refreshScan(reason: .mutation)
        await startup.value

        #expect(publications == [1, 2, 2])
        #expect(!model.isScanning)
        #expect(!model.isFindingSkills)
        #expect(model.lastScanDurationMs > 0)
        #expect(Set(model.scanResult.skills.map(\.slug)) == ["first", "second"])

        publications.removeAll()
        let manualScan = Task { await model.refreshScan(reason: .manual) }
        try await waitUntilScanning(model)
        await model.refreshScan(reason: .manual)
        await manualScan.value
        #expect(publications == [2])

        let versionDeadline = ContinuousClock.now + .seconds(3)
        while model.versionRevision == 0 && ContinuousClock.now < versionDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.versionRevision > 0)
    }

    @Test("A skill toggle becomes pending immediately and publishes the persisted harness link")
    func togglePublishesPersistedChange() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try makeSkill("writer", home: home)
        let store = ShelfStore(userHome: home.path, skillemetryHome: home.appendingPathComponent(".skillemetry").path)
        let model = AppModel(store: store)
        await model.refreshScan(reason: .startup)
        let skill = try #require(model.scanResult.skills.first)
        #expect(!model.isSkillEnabled(skill, in: "claude"))

        model.executeToggleSkillApp(skill, appKey: "claude", enabled: true)
        #expect(model.isSkillMutationPending(skill))
        #expect(!model.isSkillEnabled(skill, in: "claude"))

        let deadline = ContinuousClock.now + .seconds(3)
        while model.isSkillMutationPending(skill) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let refreshed = try #require(model.scanResult.skills.first)
        #expect(!model.isSkillMutationPending(refreshed))
        #expect(model.isSkillEnabled(refreshed, in: "claude"))
        #expect(ShelfStore.isSymbolicLink(atPath: "\(store.userHome)/.claude/skills/writer"))
    }

    @Test("Confirmed pack changes unlock writes and allow reversing the same pack before publishing")
    func reversePackBeforePublishing() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try makeSkill("first", home: home)
        try makeSkill("second", home: home)
        let store = ShelfStore(userHome: home.path, skillemetryHome: home.appendingPathComponent(".skillemetry").path)
        let model = AppModel(store: store)
        await model.refreshScan(reason: .startup)
        let pack = ShelfPack(id: "fixture", name: "fixture", label: "Fixture Pack", description: "", skills: model.scanResult.skills, harnesses: [])
        try #require(pack.skills.count == 2)
        try #require(!model.isPackMasterEnabled(pack))

        var completions: [String] = []
        var publishedActiveCounts: [Int] = []
        model.onStatusBadgeChanged = { _, _ in
            publishedActiveCounts.append(model.scanResult.skills.reduce(0) { $0 + $1.activeHarnessCount })
        }
        model.onToast = { toast in
            guard toast.title == pack.label else { return }
            completions.append(toast.subtitle)
            #expect(model.canMutateLibrary)
            #expect(model.isScanning)
            #expect(publishedActiveCounts.isEmpty)
            if completions.count == 1 {
                #expect(model.isPackMasterEnabled(pack))
                #expect(pack.skills.allSatisfy { model.isSkillEnabled($0, in: "claude") })
                model.requestTogglePack(pack)
            } else {
                #expect(!model.isPackMasterEnabled(pack))
                #expect(pack.skills.allSatisfy { !model.isSkillEnabled($0, in: "claude") })
            }
        }
        defer {
            model.onToast = nil
            model.onStatusBadgeChanged = nil
        }

        model.requestTogglePack(pack)
        try await waitUntilSettled(model)
        #expect(completions == ["Enabled", "Disabled"])
        #expect(publishedActiveCounts == [0])
        for skill in pack.skills {
            #expect(!ShelfStore.isSymbolicLink(atPath: "\(store.userHome)/.claude/skills/\(skill.slug)"))
        }
    }

    @Test("Repeating a disable before the scan retains the physical copy for restoration")
    func restorePhysicalCopyAfterRepeatedDisable() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try makeSkill("physical", home: home, parent: ".claude/skills")
        let store = ShelfStore(userHome: home.path, skillemetryHome: home.appendingPathComponent(".skillemetry").path)
        let model = AppModel(store: store)
        await model.refreshScan(reason: .startup)
        let skill = try #require(model.scanResult.skills.first)
        try #require(model.isSkillEnabled(skill, in: "claude"))

        var steps = 0
        model.onToast = { toast in
            guard toast.title == skill.name else { return }
            steps += 1
            switch steps {
            case 1:
                model.executeToggleSkillApp(skill, appKey: "claude", enabled: false)
            case 2:
                model.executeToggleSkillApp(skill, appKey: "claude", enabled: true)
            default:
                break
            }
        }
        defer { model.onToast = nil }

        model.executeToggleSkillApp(skill, appKey: "claude", enabled: false)
        try await waitUntilSettled(model)
        #expect(steps == 3)
        #expect(store.loadState().disabledSkills.isEmpty)
        #expect(FileManager.default.fileExists(atPath: "\(store.userHome)/.claude/skills/physical/SKILL.md"))
        #expect(!ShelfStore.isSymbolicLink(atPath: "\(store.userHome)/.claude/skills/physical"))
        #expect(model.isSkillEnabled(skill, in: "claude"))
    }

    @Test("A failed pack reconciles its partial changes and confirms successful entries immediately")
    func confirmPartialPackChanges() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        try makeSkill("missing", home: home)
        try makeSkill("installed", home: home)
        let store = ShelfStore(userHome: home.path, skillemetryHome: home.appendingPathComponent(".skillemetry").path)
        let model = AppModel(store: store)
        await model.refreshScan(reason: .startup)
        let pack = ShelfPack(id: "fixture", name: "fixture", label: "Fixture Pack", description: "", skills: model.scanResult.skills, harnesses: [])
        let missing = try #require(pack.skills.first(where: { $0.slug == "missing" }))
        let installed = try #require(pack.skills.first(where: { $0.slug == "installed" }))
        try FileManager.default.removeItem(atPath: PathUtils.expandTilde(missing.realPath, home: store.userHome))

        var sawFailure = false
        model.onToast = { toast in
            guard toast.title == "Library Change" else { return }
            sawFailure = true
            #expect(model.canMutateLibrary)
            #expect(model.isScanning)
            #expect(model.isSkillEnabled(installed, in: "claude"))
            #expect(!model.isSkillEnabled(missing, in: "claude"))
        }
        defer { model.onToast = nil }

        model.requestTogglePack(pack)
        try await waitUntilSettled(model)
        #expect(sawFailure)
        #expect(model.scanResult.skills.map(\.slug) == ["installed"])
        #expect(model.isPackMasterEnabled(pack))
    }

    @Test("Comparing and choosing from three copies keeps the viewing selection independent")
    func copyReviewKeepsViewingIndependent() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let parents = [".agents/skills", ".claude/skills", ".cursor/skills"]
        for parent in parents {
            try makeSkill("writer", home: home, parent: parent)
            try "---\nname: writer\n---\nInstructions from \(parent).\n".write(
                to: home.appendingPathComponent("\(parent)/writer/SKILL.md"), atomically: true, encoding: .utf8
            )
        }
        let store = ShelfStore(userHome: home.path, skillemetryHome: home.appendingPathComponent(".skillemetry").path)
        let model = AppModel(store: store)
        await model.refreshScan(reason: .startup)
        let viewed = try #require(model.scanResult.skills.first { $0.store.key == "shared" })
        model.selectedSkillId = viewed.id
        let review = try #require(model.copyReviews(for: viewed, allowsLinking: true).first)
        #expect(review.type == .drift)
        #expect(review.copies.count == 3)

        let claude = try #require(review.copies.first { $0.realPath.contains("/.claude/") })
        let cursor = try #require(review.copies.first { $0.realPath.contains("/.cursor/") })
        let comparison = await model.compareSkillCopies(claude, cursor)
        let unified = try #require(comparison.diff?.unified)
        #expect(unified.contains("Instructions from .claude/skills."))
        #expect(unified.contains("Instructions from .cursor/skills."))
        #expect(model.selectedSkillId == viewed.id)
        #expect(model.activeDiffContext == nil)

        let impliedPath = home.appendingPathComponent(".gemini/skills/writer").path
        let reviewWithImpliedLocation = SkillCopyReview(
            slug: review.slug, type: review.type, copies: review.copies, locations: review.locations + [impliedPath],
            viewedID: review.viewedID, allowsLinking: review.allowsLinking
        )
        let plan = model.planCopyReview(reviewWithImpliedLocation, keeping: cursor)
        #expect(!plan.linkPaths.contains(impliedPath))
        let vaultFile = home.appendingPathComponent(".agents/skills/writer/SKILL.md")
        #expect(try String(contentsOf: vaultFile, encoding: .utf8).contains(".agents/skills"))
        let claudeFile = URL(fileURLWithPath: claude.realPath).appendingPathComponent("SKILL.md")
        try "Edited after review.".write(to: claudeFile, atomically: true, encoding: .utf8)
        #expect(model.applyCopyReview(plan, slug: review.slug))
        try await waitUntilSettled(model)
        #expect(model.statusBanner?.contains("Review the affected locations again") == true)
        #expect(!ShelfStore.isSymbolicLink(atPath: claude.realPath))
        #expect(try String(contentsOf: claudeFile, encoding: .utf8) == "Edited after review.")
        #expect(try String(contentsOf: vaultFile, encoding: .utf8).contains(".agents/skills"))

        let refreshedView = try #require(model.selectedSkill)
        let refreshedReview = try #require(model.copyReviews(for: refreshedView, allowsLinking: true).first)
        let refreshedKeeper = try #require(refreshedReview.copies.first { $0.realPath == cursor.realPath })
        let reviewedAgain = model.planCopyReview(refreshedReview, keeping: refreshedKeeper)
        #expect(model.applyCopyReview(reviewedAgain, slug: review.slug))
        try await waitUntilSettled(model)
        #expect(try String(contentsOf: vaultFile, encoding: .utf8).contains(".cursor/skills"))
        #expect(ShelfStore.isSymbolicLink(atPath: claude.realPath))
        #expect(ShelfStore.isSymbolicLink(atPath: cursor.realPath))
        let refreshed = try #require(model.selectedSkill)
        #expect(model.copyReviews(for: refreshed, allowsLinking: true).isEmpty)
    }

    private func waitUntilSettled(_ model: AppModel) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while (!model.canMutateLibrary || model.isScanning) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.canMutateLibrary)
        #expect(!model.isScanning)
    }

    private func waitUntilScanning(_ model: AppModel) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !model.isScanning && ContinuousClock.now < deadline {
            await Task.yield()
        }
        try #require(model.isScanning)
    }

    private func makeSkill(_ slug: String, home: URL, parent: String = ".agents/skills") throws {
        let directory = home.appendingPathComponent("\(parent)/\(slug)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try "---\nname: \(slug)\n---\nFixture instructions.\n".write(
            to: directory.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
    }
}
