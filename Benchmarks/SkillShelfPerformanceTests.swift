import AppKit
import Foundation
import SkillShelfCore
import SwiftUI
import Testing
@testable import SkillShelfApp

@MainActor
struct SkillShelfPerformanceTests {
    @Test("Manual release performance benchmark")
    func benchmark() async throws {
        let environment = ProcessInfo.processInfo.environment
        let count = try #require(Int(environment["SKILLSHELF_BENCHMARK_SKILLS"] ?? "500"))
        let repetitions = try #require(Int(environment["SKILLSHELF_BENCHMARK_SAMPLES"] ?? "5"))
        let output = try #require(environment["SKILLSHELF_BENCHMARK_OUTPUT"])
        try #require(count >= 2 && repetitions > 0)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-perf-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try makeFixture(at: root, count: count)

        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)
        let scanner = SkillScanner(store: store)
        let engine = ShelfSyncEngine(store: store)
        let triage = SkillTriage(store: store)
        let versions = SkillVersionStore(store: store)
        let samples = Samples()
        var scan = await scanner.scanMachineSkillsWithFingerprints(includeHomeRepositories: false)

        for _ in 0..<repetitions {
            let start = ContinuousClock.now
            scan = await scanner.scanMachineSkillsWithFingerprints(includeHomeRepositories: false)
            samples.add("scan.full", since: start)
            try samples.measure("cache.decode") { try #require(store.loadCachedScan()) }
            samples.measure("catalog.prepare") { AppModel.buildScanCaches(for: scan.result, home: store.userHome) }
            samples.measure("triage.detect") { triage.detectIssues(in: scan.result, state: ShelfStateFile()) }
            samples.measure("folder.probe") { scanner.probeSkillPath(root.appendingPathComponent(".agents/skills").path) }
        }

        samples.measure("versions.initialBaselines") { versions.ensureBaselines(for: scan.result.skills) }
        for _ in 0..<repetitions {
            samples.measure("versions.readFromDisk") { versions.allStatuses(for: scan.result.skills) }
            samples.measure("versions.reuseScan") {
                versions.allStatuses(for: scan.result.skills, fingerprintsByRealPath: scan.fingerprintsByRealPath)
            }
            let start = ContinuousClock.now
            let outcome = try await engine.runSync(options: .init(includeHomeRepositories: false))
            samples.add("sync.noExports", since: start)
            try #require(outcome.report.exports.isEmpty)
        }

        let model = AppModel(store: store)
        let startup = ContinuousClock.now
        var displayedCachedCatalog = false
        model.onStatusBadgeChanged = { _, _ in
            guard !displayedCachedCatalog else { return }
            displayedCachedCatalog = true
            samples.add("startup.cachedCatalog", since: startup)
        }
        await model.refreshScan(reason: .startup)
        model.onStatusBadgeChanged = nil
        samples.add("startup.freshCatalog", since: startup)
        try #require(displayedCachedCatalog)
        try #require(model.uniqueSkillCount == count)

        let sharedSkills = model.scanResult.skills.filter { $0.store.key == "shared" }
        let chosen = try #require(sharedSkills.last)
        let regular = try #require(sharedSkills.first)
        let pack = ShelfPack(
            id: "performance-pack", name: "Performance Pack", label: "Performance Pack", description: "",
            skills: Array(sharedSkills.dropLast().prefix(100)), harnesses: ["grok"]
        )
        try measureRendering(samples: samples, repetitions: repetitions)

        for index in 0..<repetitions {
            let query = index.isMultiple(of: 2) ? "synthetic" : "catalog"
            samples.measure("library.searchBroad") { model.searchText = query }
            samples.measure("library.clearSearch") { model.searchText = "" }
            samples.measure("library.sort") { model.sortOrder = index.isMultiple(of: 2) ? .nameDesc : .nameAsc }
            samples.measure("library.switchModeModel") {
                model.browserLayoutMode = index.isMultiple(of: 2) ? .list : .cards
            }
            samples.measure("menu.search") { model.menuSearchText = query }
            samples.measure("launcher.search") { model.launcherQuery = query }
            samples.measure("quickJump.search") { model.commandKQuery = query }
            samples.measure("menu.results12Reads") {
                (0..<12).reduce(0) { sum, _ in sum + model.menuFilteredSkills.count }
            }
            samples.measure("launcher.results12Reads") {
                (0..<12).reduce(0) { sum, _ in sum + model.launcherFilteredSkills.count }
            }
            try samples.measure("archive.single") { try engine.exportSingleSkillZip(skill: regular) }
            try samples.measure("archive.packInstaller") {
                try engine.exportSkillsPackInstaller(id: pack.id, label: pack.label, skills: pack.skills)
            }
            try await measureWrite("toggle.single", model: model, samples: samples) {
                model.executeToggleSkillApp(chosen, appKey: "grok", enabled: !model.isSkillEnabled(chosen, in: "grok"))
            }
            try await measureWrite("toggle.packOneHarness", model: model, samples: samples) {
                model.requestTogglePackApp(pack, appKey: "grok")
            }
        }

        let rescan = Task { await model.refreshScan(reason: .manual) }
        try await waitUntil { model.isScanning }
        try await measureWrite("toggle.duringRescan", model: model, samples: samples) {
            model.executeToggleSkillApp(chosen, appKey: "grok", enabled: !model.isSkillEnabled(chosen, in: "grok"))
        }
        await rescan.value

        if let nativeFixture = environment["SKILLSHELF_BENCHMARK_NATIVE_FIXTURE"] {
            let destination = URL(fileURLWithPath: nativeFixture)
            try #require(!FileManager.default.fileExists(atPath: destination.path))
            try makeFixture(at: destination, count: count)
            let plugin = destination.appendingPathComponent(".codex/plugins/performance-fixture/skills")
            for index in 1...min(count, 12) {
                let slug = "audit-pack-skill-\(index)"
                let skill = plugin.appendingPathComponent(slug)
                try FileManager.default.createDirectory(at: skill, withIntermediateDirectories: true)
                try "---\nname: \(slug)\ndescription: Synthetic pack skill.\n---\n\nFixture.".write(
                    to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8
                )
            }
        }
        let report = Report(
            label: environment["SKILLSHELF_BENCHMARK_LABEL"] ?? "local",
            revision: environment["SKILLSHELF_BENCHMARK_REVISION"] ?? "unknown",
            os: ProcessInfo.processInfo.operatingSystemVersionString,
            skillCount: count,
            harnessLinksPerSkill: 3,
            driftCopies: min(20, count),
            requestedSamples: repetitions,
            metrics: samples.values.mapValues(Metric.init)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let destination = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(report).write(to: destination, options: .atomic)
        print("Performance report: \(destination.path)")
    }

    private func measureWrite(_ label: String, model: AppModel, samples: Samples, action: () -> Void) async throws {
        try #require(model.canMutateLibrary)
        let start = ContinuousClock.now
        action()
        samples.add(label + ".handler", since: start)
        try #require(model.pendingMutation != nil)
        try await waitUntil { model.canMutateLibrary }
        samples.add(label + ".ready", since: start)
        try #require(model.statusBanner == nil)
        try await waitUntil { !model.isScanning }
        samples.add(label + ".reconciled", since: start)
    }

    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !ready() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(1))
        }
        try #require(ready())
    }

    private func measureRendering(samples: Samples, repetitions: Int) throws {
        for index in 0..<repetitions {
            try samples.measure("render.markdownShort") {
                try render("# Benchmark \(index)\n\n**Example** `value` for a short note.")
            }
            try samples.measure("render.markdownTable160x8") { try render(Self.markdownTable) }
        }
    }

    private func render(_ text: String) throws {
        let view = ScrollView { MarkdownDocumentView(source: text) }.frame(width: 640, height: 650)
        let renderer = ImageRenderer(content: view)
        try #require(renderer.cgImage?.width == 640)
    }

    private static let markdownTable: String = {
        let header = "| " + (1...8).map { "Column \($0)" }.joined(separator: " | ") + " |"
        let divider = "| " + Array(repeating: "---", count: 8).joined(separator: " | ") + " |"
        let rows = (1...160).map { row in
            "| " + (1...8).map { "**Row \(row)** [Cell \($0)](https://example.com) sample" }.joined(separator: " | ") + " |"
        }
        return ([header, divider] + rows).joined(separator: "\n")
    }()

    private func makeFixture(at home: URL, count: Int) throws {
        let fm = FileManager.default
        let vault = home.appendingPathComponent(".agents/skills")
        let harnesses = [".codex/skills", ".cursor/skills", ".grok/skills"].map { home.appendingPathComponent($0) }
        for harness in harnesses { try fm.createDirectory(at: harness, withIntermediateDirectories: true) }
        let payload = Data(String(repeating: "Fixture data for archive and scan timing.\n", count: 100).utf8)
        for index in 1...count {
            let slug = String(format: "audit-skill-%04d", index)
            let skill = vault.appendingPathComponent(slug)
            try fm.createDirectory(at: skill, withIntermediateDirectories: true)
            let short = (1...10).map { "## Section \($0)\n\n**Example** instructions.\n\n- Plan\n- Verify" }.joined(separator: "\n\n")
            let body = index == count ? Self.markdownTable : short
            let text = "---\nname: \(slug)\ndescription: Synthetic catalog fixture \(index).\n---\n\n" + body
            try text.write(to: skill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            for file in 1...5 { try payload.write(to: skill.appendingPathComponent("notes-\(file).txt")) }
            for harness in harnesses {
                try fm.createSymbolicLink(at: harness.appendingPathComponent(slug), withDestinationURL: skill)
            }
            if index <= 20 {
                let copy = home.appendingPathComponent(".claude/skills").appendingPathComponent(slug)
                try fm.createDirectory(at: copy, withIntermediateDirectories: true)
                try (text + "\n\nIndependent copy.").write(to: copy.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            }
        }
    }
}

@MainActor private final class Samples {
    var values: [String: [Double]] = [:]

    @discardableResult
    func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let start = ContinuousClock.now
        let value = try work()
        add(name, since: start)
        return value
    }

    func add(_ name: String, since start: ContinuousClock.Instant) {
        let elapsed = (ContinuousClock.now - start).components
        values[name, default: []].append(Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15)
    }
}

private struct Metric: Encodable {
    let samplesMs: [Double]
    let medianMs: Double
    let p95Ms: Double

    init(_ samples: [Double]) {
        samplesMs = samples
        let sorted = samples.sorted()
        medianMs = (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
        p95Ms = sorted[Int(ceil(0.95 * Double(sorted.count))) - 1]
    }
}

private struct Report: Encodable {
    let schemaVersion = 1
    let label: String
    let revision: String
    let os: String
    let skillCount: Int
    let harnessLinksPerSkill: Int
    let driftCopies: Int
    let requestedSamples: Int
    let metrics: [String: Metric]
}

@MainActor
extension SkillShelfPerformanceTests {
    @Test(
        "Hosted Library view switching",
        .enabled(if: ProcessInfo.processInfo.environment["SKILLSHELF_BENCHMARK_HOSTED_LIBRARY"] == "1")
    )
    func hostedLibrarySwitching() async throws {
        let count = 500
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-ui-perf-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        try makeFixture(at: root, count: count)

        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)
        let model = AppModel(store: store)
        await model.refreshScan(reason: .startup)
        try #require(model.uniqueSkillCount == count)
        model.sidebarSelection = .all

        _ = NSApplication.shared
        let shared = model.scanResult.skills.filter { $0.store.key == "shared" }
        let short = try #require(shared.first(where: { $0.slug == "audit-skill-0001" }))
        let tableSlug = String(format: "audit-skill-%04d", count)
        let table = try #require(shared.first(where: { $0.slug == tableSlug }))
        for (scenario, skill) in [("short", short), ("table", table)] {
            model.selectedSkillId = skill.id
            let replacement = skill.id == short.id ? table : short
            try await measureHostedSwitches(model: model, scenario: scenario, replacement: replacement)
        }
    }

    private func measureHostedSwitches(model: AppModel, scenario: String, replacement: Skill) async throws {
        let controller = NSHostingController(rootView: LibraryWindowView(model: model))
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }

        // Measure application-side layout/display in a native window, before compositor presentation.
        func updateWindow() async {
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    controller.view.layoutSubtreeIfNeeded()
                    window.displayIfNeeded()
                    continuation.resume()
                }
            }
        }

        func splitViews(in view: NSView) -> [NSSplitView] {
            let root = (view as? NSSplitView).map { [$0] } ?? []
            return root + view.subviews.flatMap(splitViews)
        }

        try await Task.sleep(for: .milliseconds(500))
        await updateWindow()
        let cardsSplitCount = splitViews(in: controller.view).count
        try #require(cardsSplitCount > 0)

        let samples = Samples()
        for _ in 0..<12 {
            let listStart = ContinuousClock.now
            model.browserLayoutMode = .list
            await updateWindow()
            samples.add("Cards → List", since: listStart)
            try #require(splitViews(in: controller.view).count == cardsSplitCount + 1)
            try await Task.sleep(for: .milliseconds(200))

            let cardsStart = ContinuousClock.now
            model.browserLayoutMode = .cards
            await updateWindow()
            samples.add("List → Cards", since: cardsStart)
            try #require(splitViews(in: controller.view).count == cardsSplitCount)
            try await Task.sleep(for: .milliseconds(200))
        }

        for (direction, times) in samples.values.sorted(by: { $0.key < $1.key }) {
            let warm = Metric(Array(times.dropFirst()))
            print("Hosted \(scenario), \(direction), ms: first \(times[0]), warm median \(warm.medianMs), samples \(times)")
        }

        func hasSkillToggle(in view: NSView) -> Bool {
            (view.accessibilityRole() == .button && view.accessibilityValue() is NSNumber) ||
                view.subviews.contains { hasSkillToggle(in: $0) }
        }

        func listHasSkillToggle() throws -> Bool {
            let listSplit = try #require(splitViews(in: controller.view).last)
            let rows = try #require(listSplit.arrangedSubviews.first)
            return hasSkillToggle(in: rows)
        }

        // Switch the detached List to an empty search, then change the selection and restore results.
        model.searchText = "no-matching-fixture-skill"
        await updateWindow()
        model.browserLayoutMode = .list
        await updateWindow()
        try #require(splitViews(in: controller.view).count == cardsSplitCount + 1)
        let emptyListHasResults = try listHasSkillToggle()
        try #require(!emptyListHasResults)

        model.browserLayoutMode = .cards
        await updateWindow()
        model.searchText = replacement.slug
        model.selectedSkillId = replacement.id
        await updateWindow()
        model.browserLayoutMode = .list
        await updateWindow()
        try #require(splitViews(in: controller.view).count == cardsSplitCount + 1)
        let filteredListHasResults = try listHasSkillToggle()
        try #require(filteredListHasResults)
        try #require(model.selectedSkill?.id == replacement.id)

        model.searchText = ""
        model.browserLayoutMode = .cards
    }
}
