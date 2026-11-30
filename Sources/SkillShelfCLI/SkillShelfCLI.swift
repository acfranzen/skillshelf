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
              skillshelf watch-folders [list|add <dir>|remove <dir>]
            """)
        }
    }

    private static func filterPositionals(_ args: [String]) -> [String] {
        let flagsTakingValues: Set<String> = ["--set", "--pack", "--harness", "--skills", "--name", "--description"]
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
