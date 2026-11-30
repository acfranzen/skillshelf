import AppKit
import Foundation
import SkillShelfCore

@main
struct SkillShelfCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        let jsonMode = args.contains("--json")
        let positionals = filterPositionals(args)
        let subcommand = positionals.first ?? "summary"

        let store = ShelfStore()
        let scanner = SkillScanner(store: store)
        let triage = SkillTriage(store: store)
        let syncEngine = ShelfSyncEngine(store: store)
        let versionStore = SkillVersionStore(store: store)

        switch subcommand {
        case "scan", "summary":
            let start = ContinuousClock.now
            let result = await scanner.scanMachineSkills()
            let elapsed = ContinuousClock.now - start
            if jsonMode {
                printJSON(result)
            } else {
                let ms = Int(Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0) + Int(elapsed.components.seconds * 1000)
                let unique = ShelfHierarchyAnalyzer.uniqueSkillCount(in: result.skills)
                print("Scanned \(unique) unique skills (\(result.summary.totalSkills) locations) across \(result.summary.totalApps) harnesses and \(result.summary.totalStores) stores in \(ms)ms.")
                if result.summary.worthALookCount > 0 {
                    print("Flagged: \(result.summary.worthALookCount) location(s) have broken links, unlinked copies, or drift.")
                }
                for app in result.apps {
                    print("  • \(app.label): \(app.activeCount) active (\(app.path))")
                }
            }

        case "list":
            let result: ScanResult
            if let cached = store.loadCachedScan() {
                result = cached
            } else {
                result = await scanner.scanMachineSkills()
            }
            if jsonMode {
                printJSON(result.skills)
            } else {
                for sk in result.skills {
                    let appsSummary = sk.apps
                        .map { "\($0.app):\($0.enabled ? "on" : "off")\($0.drifted == true ? "(drift)" : "")" }
                        .joined(separator: ", ")
                    print("\(sk.slug)\t[\(sk.store.label)]\t\(appsSummary.isEmpty ? "unassigned" : appsSummary)")
                }
            }

        case "probe":
            guard positionals.count >= 2 else {
                fputs("Usage: skillshelf probe <path> [--json]\n", stderr)
                exit(1)
            }
            let probe = scanner.probeSkillPath(positionals[1])
            if jsonMode {
                printJSON(probe)
            } else {
                print("Path: \(probe.resolvedPath) (exists: \(probe.exists), skills: \(probe.skillCount))")
                for sample in probe.sampleSkills {
                    print("  • \(sample.name) (\(sample.slug)) — \(sample.path)")
                }
            }

        case "issues":
            let result = await scanner.scanMachineSkills()
            let issues = triage.detectIssues(in: result)
            if jsonMode {
                printJSON(issues)
            } else if issues.isEmpty {
                print("No issues detected.")
            } else {
                for issue in issues {
                    print("[\(issue.typeLabel)] \(issue.name) (\(issue.slug)): \(issue.summary)")
                    print("  Fix: \(issue.recommendation)")
                }
            }

        case "toggle":
            guard positionals.count >= 4 else {
                fputs("Usage: skillshelf toggle <skill-slug-or-id> <harness-key|all> <on|off>\n", stderr)
                exit(1)
            }
            let targetQuery = positionals[1].lowercased()
            let appKey = positionals[2].lowercased()
            let turnOn = ["on", "true", "1", "enable", "enabled"].contains(positionals[3].lowercased())
            let scan = await scanner.scanMachineSkills()
            guard let matched = scan.skills.first(where: {
                $0.id.lowercased() == targetQuery ||
                $0.slug.lowercased() == targetQuery ||
                $0.name.lowercased() == targetQuery
            }) else {
                fputs("Skill not found: \(positionals[1])\n", stderr)
                exit(1)
            }
            let outcome: ToggleSkillResult
            if appKey == "all" || args.contains("--all") {
                outcome = store.toggleSkillMaster(skill: matched, enabled: turnOn, scanResult: scan)
            } else {
                outcome = store.toggleSkillApp(skillId: matched.id, app: appKey, enabled: turnOn, scanResult: scan)
            }
            if !outcome.success {
                fputs("Toggle failed: \(outcome.error ?? "Unknown error")\n", stderr)
                exit(1)
            }
            _ = await scanner.scanMachineSkills()
            print("\(matched.name) is now \(turnOn ? "Enabled" : "Disabled") in \(appKey == "all" ? "all harnesses" : HarnessCatalog.appLabel(for: appKey)).")

        case "sync":
            let setId = flagValue("--set", in: args) ?? (positionals.count > 1 ? positionals[1] : nil)
            let harnesses = flagValue("--harness", in: args)?.split(separator: ",").map(String.init)
            let skills = flagValue("--skills", in: args)?.split(separator: ",").map(String.init)
            let mirror = args.contains("--mirror")
            do {
                let outcome = try await syncEngine.runSync(
                    options: SyncRunOptions(
                        setId: setId,
                        skillSlugs: skills,
                        harnesses: harnesses,
                        mode: mirror ? .mirror : nil
                    )
                )
                if jsonMode {
                    printJSON(outcome.report)
                } else {
                    print(ShelfSyncEngine.formatSyncSummary(outcome.report))
                }
            } catch {
                fputs("Sync failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }

        case "set", "sets":
            let action = positionals.count > 1 ? positionals[1] : "list"
            switch action {
            case "list":
                let state = store.loadState()
                let sets = state.skillSets ?? []
                if jsonMode {
                    printJSON(sets)
                } else if sets.isEmpty {
                    print("No Skill Sets saved yet.")
                } else {
                    for set in sets {
                        print("• \(set.name) (\(set.id)): \(set.skillSlugs.count) skills -> \(set.targetHarnesses.joined(separator: ", ")) [\(set.mode.rawValue)]")
                    }
                }
            case "save":
                let name = flagValue("--name", in: args) ?? (positionals.count > 2 ? positionals[2] : "")
                let slugs = flagValue("--skills", in: args)?.split(separator: ",").map(String.init) ?? []
                let harnesses = flagValue("--harness", in: args)?.split(separator: ",").map(String.init) ?? ["claude", "codex", "cursor", "gemini"]
                let mirror = args.contains("--mirror")
                let desc = flagValue("--description", in: args)
                guard !name.isEmpty, !slugs.isEmpty else {
                    fputs("Usage: skillshelf set save <name> --skills <s1,s2> [--harness <h1,h2>] [--mirror]\n", stderr)
                    exit(1)
                }
                do {
                    let saved = try syncEngine.upsertSkillSet(
                        name: name,
                        description: desc,
                        skillSlugs: slugs,
                        targetHarnesses: harnesses,
                        mode: mirror ? .mirror : .additive
                    )
                    let synced = try await syncEngine.runSync(options: SyncRunOptions(setId: saved.set.id))
                    if jsonMode {
                        printJSON(synced.report)
                    } else {
                        print("Saved '\(saved.set.name)' (\(saved.set.id)). \(ShelfSyncEngine.formatSyncSummary(synced.report))")
                    }
                } catch {
                    fputs("Save failed: \(error.localizedDescription)\n", stderr)
                    exit(1)
                }
            case "delete", "remove":
                guard positionals.count > 2 else {
                    fputs("Usage: skillshelf set delete <id-or-name>\n", stderr)
                    exit(1)
                }
                let removed = (try? syncEngine.deleteSkillSet(idOrName: positionals[2])) ?? false
                print(removed ? "Deleted Skill Set '\(positionals[2])'." : "Skill Set '\(positionals[2])' not found.")
            default:
                fputs("Unknown set action: \(action). Use list, save, or delete.\n", stderr)
                exit(1)
            }

        case "export":
            let query = flagValue("--set", in: args)
                ?? flagValue("--pack", in: args)
                ?? flagValue("--harness", in: args)
                ?? (positionals.count > 1 ? positionals[1] : nil)
            let state = store.loadState()
            let scan: ScanResult
            if let cached = store.loadCachedScan() {
                scan = cached
            } else {
                scan = await scanner.scanMachineSkills()
            }
            let grouped = HarnessCatalog.groupSkillsIntoPacks(scan.skills)

            do {
                let scriptPath: String
                let packLabel: String
                if let q = query, let matchedSet = (state.skillSets ?? []).first(where: { $0.id == q || $0.name.lowercased() == q.lowercased() }) {
                    packLabel = matchedSet.name
                    scriptPath = try syncEngine.exportSlugsPackInstaller(id: matchedSet.id, label: matchedSet.name, slugs: matchedSet.skillSlugs, state: state, scanResult: scan, bucket: "sets")
                } else if let q = query, let matchedPack = grouped.packs.first(where: { $0.id == q || $0.label.lowercased() == q.lowercased() }) {
                    packLabel = matchedPack.label
                    scriptPath = try syncEngine.exportSkillsPackInstaller(id: matchedPack.id, label: matchedPack.label, skills: matchedPack.skills, bucket: "packs")
                } else if let q = query, HarnessCatalog.cloudExportHarnessKeys.contains(q) || (state.customHarnesses ?? []).contains(where: { $0.key == q && $0.deliveryKind == .cloudExport }) {
                    let slugs = state.cloudTargetSkills?[q] ?? []
                    packLabel = HarnessCatalog.appLabel(for: q)
                    scriptPath = try syncEngine.exportSlugsPackInstaller(id: q, label: packLabel, slugs: slugs, state: state, scanResult: scan, bucket: "targets")
                } else if let firstSet = (state.skillSets ?? []).first {
                    packLabel = firstSet.name
                    scriptPath = try syncEngine.exportSlugsPackInstaller(id: firstSet.id, label: firstSet.name, slugs: firstSet.skillSlugs, state: state, scanResult: scan, bucket: "sets")
                } else {
                    fputs("Specify a Skill Set, Plugin Pack, or cloud harness.\n", stderr)
                    exit(1)
                }

                let copyToClipboard = args.contains("--copy")
                if copyToClipboard {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.writeObjects([URL(fileURLWithPath: scriptPath) as NSURL])
                }

                let tilde = PathUtils.toTilde(scriptPath, home: store.userHome)
                if jsonMode {
                    struct ExportCLIOut: Encodable {
                        var pack: String
                        var scriptPath: String
                        var copiedFileToClipboard: Bool
                    }
                    printJSON(ExportCLIOut(pack: packLabel, scriptPath: tilde, copiedFileToClipboard: copyToClipboard))
                } else {
                    print("Built pack installer '\(packLabel)' -> \(tilde)\(copyToClipboard ? " (copied to clipboard)" : "")")
                }
            } catch {
                fputs("Export failed: \(error.localizedDescription)\n", stderr)
                exit(1)
            }

        case "version", "versions":
            let action = positionals.count > 1 ? positionals[1] : "list"
            let resolveSkillDir: (String) async -> (slug: String, dir: String)? = { query in
                if let explicitPath = flagValue("--path", in: args) {
                    return (query, PathUtils.expandTilde(explicitPath, home: store.userHome))
                }
                let scan: ScanResult
                if let cached = store.loadCachedScan() {
                    scan = cached
                } else {
                    scan = await scanner.scanMachineSkills()
                }
                let q = query.lowercased()
                let matches = scan.skills.filter {
                    $0.slug.lowercased() == q || $0.name.lowercased() == q || $0.id.lowercased() == q
                }.sorted {
                    ShelfHierarchyAnalyzer.rankSkillCopy($0) < ShelfHierarchyAnalyzer.rankSkillCopy($1)
                }
                if let best = matches.first {
                    return (best.slug, best.realPath)
                }
                let state = store.loadState()
                let vaultRoot = PathUtils.expandTilde(state.syncSettings?.canonicalVaultPath ?? "~/.agents/skills", home: store.userHome)
                let fallbackDir = (vaultRoot as NSString).appendingPathComponent(query)
                if FileManager.default.fileExists(atPath: fallbackDir) {
                    return (query, fallbackDir)
                }
                return nil
            }

            switch action {
            case "list", "status":
                if positionals.count > 2 {
                    guard let resolved = await resolveSkillDir(positionals[2]) else {
                        fputs("Skill not found: \(positionals[2])\n", stderr)
                        exit(1)
                    }
                    let summary = versionStore.status(for: resolved.slug, skillDir: resolved.dir)
                    if jsonMode {
                        printJSON(summary)
                    } else {
                        print("\(summary.slug) — \(summary.statusBadgeText)")
                        if summary.history.isEmpty {
                            print("  No published versions yet. Run: skillshelf version publish \(summary.slug)")
                        } else {
                            for v in summary.history {
                                let marker = (summary.currentVersion?.versionNumber == v.versionNumber) ? "*" : " "
                                let noteText = v.note.map { " — \($0)" } ?? ""
                                print("  \(marker) \(v.label) (\(v.semver))  \(v.publishedAt)\(noteText)")
                            }
                        }
                    }
                } else {
                    let index = versionStore.loadIndex()
                    let entries = index.skills.values.sorted { $0.slug.localizedCaseInsensitiveCompare($1.slug) == .orderedAscending }
                    if jsonMode {
                        printJSON(entries)
                    } else if entries.isEmpty {
                        print("No published skill versions yet. Run: skillshelf version publish <slug>")
                    } else {
                        for entry in entries {
                            let cur = entry.currentVersion.map { "v\($0)" } ?? "unpublished"
                            print("• \(entry.slug)\t\(cur)\t(\(entry.versions.count) published)")
                        }
                    }
                }

            case "publish", "save":
                guard positionals.count > 2 else {
                    fputs("Usage: skillshelf version publish <slug> [--note \"...\"] [--semver \"1.2.0\"] [--force] [--json]\n", stderr)
                    exit(1)
                }
                guard let resolved = await resolveSkillDir(positionals[2]) else {
                    fputs("Skill not found: \(positionals[2])\n", stderr)
                    exit(1)
                }
                let note = flagValue("--note", in: args) ?? flagValue("-m", in: args)
                let semver = flagValue("--semver", in: args)
                let author = flagValue("--author", in: args)
                let force = args.contains("--force")
                do {
                    let record = try versionStore.publish(
                        slug: resolved.slug,
                        skillDir: resolved.dir,
                        note: note,
                        semver: semver,
                        author: author,
                        force: force
                    )
                    _ = await scanner.scanMachineSkills()
                    if jsonMode {
                        printJSON(record)
                    } else {
                        let notePart = record.note.map { " — \($0)" } ?? ""
                        print("Published \(resolved.slug) \(record.label) (\(record.semver))\(notePart)")
                    }
                } catch {
                    fputs("Publish failed: \(error.localizedDescription)\n", stderr)
                    exit(1)
                }

            case "restore", "rollback":
                guard positionals.count > 3 else {
                    fputs("Usage: skillshelf version restore <slug> <v1|1|1.0.0> [--json]\n", stderr)
                    exit(1)
                }
                guard let resolved = await resolveSkillDir(positionals[2]) else {
                    fputs("Skill not found: \(positionals[2])\n", stderr)
                    exit(1)
                }
                do {
                    let restored = try versionStore.restore(
                        slug: resolved.slug,
                        versionQuery: positionals[3],
                        skillDir: resolved.dir
                    )
                    _ = await scanner.scanMachineSkills()
                    if jsonMode {
                        printJSON(restored)
                    } else {
                        print("Restored \(resolved.slug) to \(restored.label) (\(restored.semver)).")
                    }
                } catch {
                    fputs("Restore failed: \(error.localizedDescription)\n", stderr)
                    exit(1)
                }

            case "diff":
                guard positionals.count > 2 else {
                    fputs("Usage: skillshelf version diff <slug> [<from>] [<to>] [--json]\n", stderr)
                    exit(1)
                }
                guard let resolved = await resolveSkillDir(positionals[2]) else {
                    fputs("Skill not found: \(positionals[2])\n", stderr)
                    exit(1)
                }
                let fromVer = positionals.count > 3 ? positionals[3] : nil
                let toVer = positionals.count > 4 ? positionals[4] : nil
                do {
                    let result = try versionStore.diff(
                        slug: resolved.slug,
                        skillDir: resolved.dir,
                        from: fromVer,
                        to: toVer
                    )
                    if jsonMode {
                        printJSON(result)
                    } else if result.additions == 0 && result.deletions == 0 {
                        print("No differences between \(result.fileA) and \(result.fileB).")
                    } else {
                        print("--- \(result.fileA)")
                        print("+++ \(result.fileB) (+\(result.additions) / -\(result.deletions))")
                        print(result.unified)
                    }
                } catch {
                    fputs("Diff failed: \(error.localizedDescription)\n", stderr)
                    exit(1)
                }

            case "check-updates", "check":
                let client = SkillsShClient(store: store)
                let targetSlugs = positionals.count > 2 ? Array(positionals.dropFirst(2)) : nil
                let results = await client.checkForUpdates(slugs: targetSlugs)
                if jsonMode {
                    printJSON(results)
                } else if results.isEmpty {
                    print("No skills.sh-managed skills found in ~/.agents/.skill-lock.json.")
                } else {
                    let updates = results.filter(\.updateAvailable)
                    print("Checked \(results.count) skills.sh skill(s): \(updates.count) update(s) available.")
                    for item in results {
                        let statusText = item.updateAvailable ? "UPDATE AVAILABLE" : "up to date"
                        print("  • \(item.slug)\t[\(item.source)]\t\(statusText)")
                    }
                }

            case "update":
                guard positionals.count > 2 else {
                    fputs("Usage: skillshelf version update <slug> [--json]\n", stderr)
                    exit(1)
                }
                guard let resolved = await resolveSkillDir(positionals[2]) else {
                    fputs("Skill not found: \(positionals[2])\n", stderr)
                    exit(1)
                }
                let client = SkillsShClient(store: store)
                do {
                    let summary = try await client.updateSkill(slug: resolved.slug, skillDir: resolved.dir)
                    _ = await scanner.scanMachineSkills()
                    if jsonMode {
                        printJSON(summary)
                    } else {
                        print("Updated \(resolved.slug) -> \(summary.statusBadgeText)")
                    }
                } catch {
                    fputs("Update failed: \(error.localizedDescription)\n", stderr)
                    exit(1)
                }

            default:
                fputs("Unknown version action: \(action). Use list, publish, restore, diff, check-updates, or update.\n", stderr)
                exit(1)
            }

        case "watch-folders":
            let action = positionals.count > 1 ? positionals[1] : "list"
            if action == "add", positionals.count > 2 {
                try? store.addWatchFolder(positionals[2])
                _ = await scanner.scanMachineSkills()
                print("Added watch folder: \(positionals[2])")
            } else if action == "remove", positionals.count > 2 {
                try? store.removeWatchFolder(positionals[2])
                _ = await scanner.scanMachineSkills()
                print("Removed watch folder: \(positionals[2])")
            } else {
                let folders = store.loadState().customWatchFolders
                if jsonMode {
                    printJSON(folders)
                } else {
                    for f in folders { print("• \(f)") }
                }
            }

        default:
            print("""
            skillshelf — Native macOS Agent Skill Manager

            Usage:
              skillshelf scan [--json]
              skillshelf list [--json]
              skillshelf probe <path> [--json]
              skillshelf issues [--json]
              skillshelf toggle <skill> <harness|all> <on|off>
              skillshelf sync [--set <id>] [--harness <k1,k2>] [--skills <s1,s2>] [--mirror] [--json]
              skillshelf export [id-or-name] [--set <id>] [--pack <id>] [--harness <key>] [--copy] [--json]
              skillshelf set list|save|delete [--json]
              skillshelf version list|publish|restore|diff <slug> [--note "..."] [--json]
              skillshelf watch-folders [list|add <dir>|remove <dir>]
            """)
        }
    }

    private static func filterPositionals(_ args: [String]) -> [String] {
        let flagsTakingValues: Set<String> = ["--set", "--pack", "--harness", "--skills", "--name", "--description", "--note", "-m", "--semver", "--author", "--path"]
        var out: [String] = []
        var skipNext = false
        for arg in args {
            if skipNext {
                skipNext = false
                continue
            }
            if flagsTakingValues.contains(arg) {
                skipNext = true
                continue
            }
            if arg.hasPrefix("--") { continue }
            out.append(arg)
        }
        return out
    }

    private static func flagValue(_ flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func printJSON<T: Encodable>(_ value: T) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? encoder.encode(value), let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }
}
