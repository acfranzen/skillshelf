import Foundation

// MARK: - Path Probe (Add Harness & Watch Folder live preview)

public struct PathProbeSampleSkill: Codable, Sendable, Hashable, Identifiable {
    public var id: String { path }
    public var name: String
    public var slug: String
    public var path: String

    public init(name: String, slug: String, path: String) {
        self.name = name
        self.slug = slug
        self.path = path
    }
}

public struct PathProbeResult: Codable, Sendable, Hashable {
    public var path: String
    public var resolvedPath: String
    public var exists: Bool
    public var isDirectory: Bool
    public var skillCount: Int
    public var skillFolders: [String]
    public var sampleSkills: [PathProbeSampleSkill]
    public var detectedApp: String?

    public init(
        path: String,
        resolvedPath: String,
        exists: Bool,
        isDirectory: Bool,
        skillCount: Int,
        skillFolders: [String],
        sampleSkills: [PathProbeSampleSkill],
        detectedApp: String? = nil
    ) {
        self.path = path
        self.resolvedPath = resolvedPath
        self.exists = exists
        self.isDirectory = isDirectory
        self.skillCount = skillCount
        self.skillFolders = skillFolders
        self.sampleSkills = sampleSkills
        self.detectedApp = detectedApp
    }
}

// MARK: - Harness Preset Catalog (AddHarnessModal parity)

public struct HarnessPreset: Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var defaultPath: String
    public var iconKey: String
    public var deliveryKind: HarnessDeliveryKind
    public var summary: String

    public init(
        key: String,
        label: String,
        defaultPath: String,
        iconKey: String,
        deliveryKind: HarnessDeliveryKind,
        summary: String
    ) {
        self.key = key
        self.label = label
        self.defaultPath = defaultPath
        self.iconKey = iconKey
        self.deliveryKind = deliveryKind
        self.summary = summary
    }
}

// MARK: - Repo & Workspace Isolation Models

public struct RepoHarnessSummary: Sendable, Hashable, Identifiable {
    public var id: String { harnessKey }
    public var harnessKey: String
    public var label: String
    public var skillCount: Int

    public init(harnessKey: String, label: String, skillCount: Int = 0) {
        self.harnessKey = harnessKey
        self.label = label
        self.skillCount = skillCount
    }
}

public struct SkillRepoInfo: Sendable, Hashable {
    public var id: String
    public var name: String
    public var path: String // tilde path e.g. ~/skillemetry
    public var scopeDir: String // e.g. .agents/skills or skills
    public var relativeSkillPath: String
    public var harnesses: [RepoHarnessSummary]

    public init(
        id: String,
        name: String,
        path: String,
        scopeDir: String,
        relativeSkillPath: String,
        harnesses: [RepoHarnessSummary]
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.scopeDir = scopeDir
        self.relativeSkillPath = relativeSkillPath
        self.harnesses = harnesses
    }
}

public struct DetectedRepo: Sendable, Hashable, Identifiable {
    public var id: String
    public var key: String
    public var name: String
    public var path: String
    public var skillCount: Int
    public var storeKeys: Set<String>
    public var harnesses: [RepoHarnessSummary]

    public init(
        id: String,
        key: String,
        name: String,
        path: String,
        skillCount: Int,
        storeKeys: Set<String>,
        harnesses: [RepoHarnessSummary]
    ) {
        self.id = id
        self.key = key
        self.name = name
        self.path = path
        self.skillCount = skillCount
        self.storeKeys = storeKeys
        self.harnesses = harnesses
    }
}

// MARK: - Variant Deduplication & Hierarchy Models

public struct MergedHarnessBadge: Sendable, Hashable, Identifiable {
    public var id: String { harnessKey }
    public var harnessKey: String
    public var label: String

    public init(harnessKey: String, label: String) {
        self.harnessKey = harnessKey
        self.label = label
    }
}

public struct CollapsedSkillItem: Sendable, Hashable, Identifiable {
    public var id: String { skill.id }
    public var skill: Skill
    public var variants: [Skill]
    public var hasDrift: Bool
    public var mergedHarnesses: [MergedHarnessBadge]
    public var repoInfo: SkillRepoInfo?

    public init(
        skill: Skill,
        variants: [Skill],
        hasDrift: Bool,
        mergedHarnesses: [MergedHarnessBadge],
        repoInfo: SkillRepoInfo? = nil
    ) {
        self.skill = skill
        self.variants = variants
        self.hasDrift = hasDrift
        self.mergedHarnesses = mergedHarnesses
        self.repoInfo = repoInfo
    }
}

public enum UnifiedShelfEntry: Sendable, Hashable, Identifiable {
    case pack(ShelfPack, updatedAt: String)
    case skill(CollapsedSkillItem)

    public var id: String {
        switch self {
        case .pack(let p, _): return "pack-\(p.id)"
        case .skill(let s): return "skill-\(s.skill.slug.lowercased())-\(s.skill.id)"
        }
    }

    public var sortName: String {
        switch self {
        case .pack(let p, _): return p.label
        case .skill(let s): return s.skill.name
        }
    }

    public var sortUpdatedAt: String {
        switch self {
        case .pack(_, let updatedAt): return updatedAt
        case .skill(let s): return s.skill.updatedAt
        }
    }

    public var isActive: Bool {
        switch self {
        case .pack(let p, _):
            return p.skills.contains { sk in sk.apps.contains { $0.enabled && $0.kind != .broken } }
        case .skill(let s):
            return !s.mergedHarnesses.isEmpty
        }
    }

    public var harnessCount: Int {
        switch self {
        case .pack(let p, _): return p.harnesses.count
        case .skill(let s): return s.mergedHarnesses.count
        }
    }
}

public struct HierarchicalStoreNode: Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var path: String
    public var count: Int
    public var category: StoreCategory?

    public init(key: String, label: String, path: String, count: Int, category: StoreCategory?) {
        self.key = key
        self.label = label
        self.path = path
        self.count = count
        self.category = category
    }
}

public struct AppStoreBreakdownNode: Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var path: String
    public var active: Int
    public var inactive: Int
    public var total: Int
    public var category: StoreCategory?

    public init(
        key: String,
        label: String,
        path: String,
        active: Int,
        inactive: Int,
        total: Int,
        category: StoreCategory?
    ) {
        self.key = key
        self.label = label
        self.path = path
        self.active = active
        self.inactive = inactive
        self.total = total
        self.category = category
    }
}

// MARK: - Side-by-Side Diff Row (ActionListView parity)

public struct SideBySideDiffRow: Sendable, Hashable, Identifiable {
    public var id: Int
    public var leftLineNumber: Int?
    public var leftContent: String?
    public var leftKind: DiffLineKind?
    public var rightLineNumber: Int?
    public var rightContent: String?
    public var rightKind: DiffLineKind?

    public init(
        id: Int,
        leftLineNumber: Int?,
        leftContent: String?,
        leftKind: DiffLineKind?,
        rightLineNumber: Int?,
        rightContent: String?,
        rightKind: DiffLineKind?
    ) {
        self.id = id
        self.leftLineNumber = leftLineNumber
        self.leftContent = leftContent
        self.leftKind = leftKind
        self.rightLineNumber = rightLineNumber
        self.rightContent = rightContent
        self.rightKind = rightKind
    }
}

// MARK: - ShelfHierarchyAnalyzer (Exact port of skillshelf-app.tsx repo, variant, & store logic)

public enum ShelfHierarchyAnalyzer {

    public static func harnessPresets() -> [HarnessPreset] {
        [
            HarnessPreset(key: "grok-bot", label: "Grok Bot", defaultPath: "~/.skillemetry/exports/targets/grok-bot", iconKey: "grok-bot", deliveryKind: .cloudExport, summary: "Stages ready-to-drop <slug>/SKILL.md folders for Grok Bot batch import."),
            HarnessPreset(key: "grok", label: "Grok CLI", defaultPath: "~/.grok/skills", iconKey: "grok", deliveryKind: .localDir, summary: "Syncs symlinks directly into ~/.grok/skills."),
            HarnessPreset(key: "claude-duet", label: "Claude Duet", defaultPath: "~/.skillemetry/exports/targets/claude-duet", iconKey: "claude-duet", deliveryKind: .cloudExport, summary: "Stages skill folders, .py installers, and .zip bundles."),
            HarnessPreset(key: "dot", label: "Dot", defaultPath: "~/.skillemetry/exports/targets/dot", iconKey: "dot", deliveryKind: .cloudExport, summary: "Stages skill folders and .zip bundles for Dot."),
            HarnessPreset(key: "muse", label: "Muse", defaultPath: "~/.config/muse/skills", iconKey: "muse", deliveryKind: .localDir, summary: "Meta Muse Code terminal agent (~/.config/muse/skills)."),
            HarnessPreset(key: "openclaw", label: "OpenClaw", defaultPath: "~/.openclaw/skills", iconKey: "openclaw", deliveryKind: .localDir, summary: "OpenClaw agent skills (~/.openclaw/skills)."),
            HarnessPreset(key: "kiro", label: "Kiro", defaultPath: "~/.kiro/skills", iconKey: "kiro", deliveryKind: .localDir, summary: "Kiro IDE agent skills (~/.kiro/skills)."),
            HarnessPreset(key: "cursor", label: "Cursor", defaultPath: "~/.cursor/skills", iconKey: "cursor", deliveryKind: .localDir, summary: "AI-first code editor. Recursively scans all skills in ~/.cursor."),
            HarnessPreset(key: "windsurf", label: "Windsurf", defaultPath: "~/.codeium/windsurf/skills", iconKey: "windsurf", deliveryKind: .localDir, summary: "Codeium agentic IDE. Manages skills in Windsurf global configuration."),
            HarnessPreset(key: "copilot", label: "GitHub Copilot", defaultPath: "~/.copilot/skills", iconKey: "copilot", deliveryKind: .localDir, summary: "GitHub Copilot agent CLI and editor extensions."),
            HarnessPreset(key: "zed", label: "Zed", defaultPath: "~/.config/zed/skills", iconKey: "opencode", deliveryKind: .localDir, summary: "High-performance multiplayer code editor."),
            HarnessPreset(key: "opencode", label: "OpenCode", defaultPath: "~/.config/opencode/skills", iconKey: "opencode", deliveryKind: .localDir, summary: "Open-source terminal and editor agent."),
            HarnessPreset(key: "continue", label: "Continue", defaultPath: "~/.continue/skills", iconKey: "continue", deliveryKind: .localDir, summary: "Open-source AI code assistant for VS Code and JetBrains."),
            HarnessPreset(key: "aider", label: "Aider", defaultPath: "~/.aider-desk/skills", iconKey: "aider", deliveryKind: .localDir, summary: "AI pair programming in your terminal."),
            HarnessPreset(key: "hermes", label: "Hermes", defaultPath: "~/.hermes/skills", iconKey: "hermes", deliveryKind: .localDir, summary: "Hermes local agent workflow skills (~/.hermes/skills)."),
            HarnessPreset(key: "custom", label: "Custom Harness", defaultPath: "~/my-agent/skills", iconKey: "universal", deliveryKind: .localDir, summary: "Connect any CLI, IDE, or AI agent tool by folder path.")
        ]
    }

    public static func rankSkillCopy(_ skill: Skill) -> Int {
        if skill.store.key == "shared" || skill.store.category == .shared { return 0 }
        if skill.store.category == .app { return 1 }
        if skill.store.category == .plugin { return 2 }
        return 3
    }

    public static func uniqueSkillCount(in skills: [Skill]) -> Int {
        Set(skills.map { $0.slug.lowercased() }).count
    }

    public static func getRepoHarnessFromScopeDir(_ scopeDir: String) -> (key: String, label: String)? {
        if scopeDir.hasPrefix(".claude") { return ("claude", "Claude Code") }
        if scopeDir.hasPrefix(".cursor") { return ("cursor", "Cursor") }
        if scopeDir.hasPrefix(".codex") { return ("codex", "Codex") }
        if scopeDir.hasPrefix(".gemini") { return ("gemini", "Antigravity") }
        if scopeDir.hasPrefix(".copilot") { return ("copilot", "Copilot") }
        if scopeDir.hasPrefix(".hermes") { return ("hermes", "Hermes") }
        if scopeDir.hasPrefix(".grok") { return ("grok", "Grok CLI") }
        if scopeDir.hasPrefix(".muse") { return ("muse", "Muse") }
        if scopeDir.hasPrefix(".openclaw") { return ("openclaw", "OpenClaw") }
        if scopeDir.hasPrefix(".kiro") { return ("kiro", "Kiro") }
        if scopeDir.hasPrefix(".aider") { return ("aider", "Aider") }
        if scopeDir.hasPrefix(".agents") || scopeDir == "skills" { return ("skills.sh", "skills.sh") }
        return nil
    }

    public static func skillRepoInfo(
        for skill: Skill,
        apps: [DetectedApp],
        home: String? = nil
    ) -> SkillRepoInfo? {
        let h = PathUtils.homeDirectory(override: home)
        let cat = skill.store.category
        if cat == .shared || cat == .app || cat == .plugin {
            return nil
        }

        let tildeReal = PathUtils.toTilde(skill.realPath, home: h)
        if tildeReal.hasPrefix("~/.") || tildeReal.hasPrefix("~/Library/") || tildeReal.hasPrefix("~/Applications/") {
            return nil
        }

        let isProjectStore = cat == .project || skill.store.key.hasPrefix("project-") || skill.store.key.hasPrefix("project:")
        guard isProjectStore || tildeReal.hasPrefix("~/") else {
            return nil
        }

        // Match <repoRoot>/(.claude|.agents|.cursor|.codex|.gemini|.copilot|.hermes|.grok|.muse|.openclaw|.kiro|.aider-desk|.aider)/(skills|rules|skills-cursor)/<rest> or <repoRoot>/skills/<rest>
        let scopes = [
            ".claude/skills", ".agents/skills", ".cursor/skills", ".cursor/rules", ".cursor/skills-cursor",
            ".codex/skills", ".gemini/skills", ".copilot/skills", ".hermes/skills", ".grok/skills",
            ".muse/skills", ".openclaw/skills", ".kiro/skills", ".aider-desk/skills", ".aider/skills",
            "skills"
        ]

        var matchedRepoPath: String?
        var matchedScopeDir: String?
        var matchedRelSkill: String?

        for scope in scopes {
            let marker = "/\(scope)/"
            if let range = tildeReal.range(of: marker) {
                matchedRepoPath = String(tildeReal[..<range.lowerBound])
                matchedScopeDir = scope
                let tail = String(tildeReal[range.upperBound...])
                matchedRelSkill = "\(scope)/\(tail)"
                break
            } else if tildeReal.hasSuffix("/\(scope)") {
                matchedRepoPath = String(tildeReal.dropLast(scope.count + 1))
                matchedScopeDir = scope
                matchedRelSkill = scope
                break
            }
        }

        guard let repoPath = matchedRepoPath, !repoPath.isEmpty, repoPath != "~",
              let scopeDir = matchedScopeDir,
              let relSkillPath = matchedRelSkill
        else {
            return nil
        }

        let repoName = (repoPath as NSString).lastPathComponent
        let repoId = "repo:\(repoPath.lowercased())"

        var harnessMap: [String: String] = [:]
        let hasAppEntries = !skill.apps.isEmpty
        let hasEnabledApp = skill.apps.contains { $0.enabled && $0.kind != .broken }

        if (!hasAppEntries || hasEnabledApp), let inferred = getRepoHarnessFromScopeDir(scopeDir) {
            harnessMap[inferred.key] = inferred.label
        }

        let appLabelByKey = Dictionary(uniqueKeysWithValues: apps.map { ($0.key, $0.label) })
        for entry in skill.apps where entry.enabled && entry.kind != .broken {
            // Ignore synthetic global links on .agents skills unless path is inside repoPath
            if scopeDir.hasPrefix(".agents") && !entry.path.hasPrefix(repoPath + "/") {
                continue
            }
            let mappedKey = entry.app == "shared" ? "skills.sh" : entry.app
            let label = appLabelByKey[mappedKey] ?? HarnessCatalog.appLabel(for: mappedKey)
            harnessMap[mappedKey] = label
        }

        if harnessMap.isEmpty && !hasAppEntries {
            harnessMap["claude"] = "Claude Code"
        }

        let harnesses = harnessMap.map { RepoHarnessSummary(harnessKey: $0.key, label: $0.value) }
            .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }

        return SkillRepoInfo(
            id: repoId,
            name: repoName,
            path: repoPath,
            scopeDir: scopeDir,
            relativeSkillPath: relSkillPath,
            harnesses: harnesses
        )
    }

    public static func detectRepos(in scanResult: ScanResult, home: String? = nil) -> [DetectedRepo] {
        struct Accumulator {
            var id: String
            var key: String
            var name: String
            var path: String
            var slugs: Set<String>
            var storeKeys: Set<String>
            var harnessSlugs: [String: (label: String, slugs: Set<String>)]
        }

        var map: [String: Accumulator] = [:]

        for skill in scanResult.skills {
            guard let info = skillRepoInfo(for: skill, apps: scanResult.apps, home: home) else { continue }
            var acc = map[info.id] ?? Accumulator(
                id: info.id,
                key: skill.store.key,
                name: info.name,
                path: info.path,
                slugs: [],
                storeKeys: [],
                harnessSlugs: [:]
            )
            let lowerSlug = skill.slug.lowercased()
            acc.slugs.insert(lowerSlug)
            acc.storeKeys.insert(skill.store.key)
            for h in info.harnesses {
                var hEntry = acc.harnessSlugs[h.harnessKey] ?? (h.label, [])
                hEntry.slugs.insert(lowerSlug)
                acc.harnessSlugs[h.harnessKey] = hEntry
            }
            map[info.id] = acc
        }

        return map.values.map { acc in
            let harnesses = acc.harnessSlugs.map { key, val in
                RepoHarnessSummary(harnessKey: key, label: val.label, skillCount: val.slugs.count)
            }.sorted {
                if $0.skillCount != $1.skillCount { return $0.skillCount > $1.skillCount }
                return $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
            }
            return DetectedRepo(
                id: acc.id,
                key: acc.key,
                name: acc.name,
                path: acc.path,
                skillCount: acc.slugs.count,
                storeKeys: acc.storeKeys,
                harnesses: harnesses
            )
        }.sorted { a, b in
            let aWt = a.name.contains("-wt-")
            let bWt = b.name.contains("-wt-")
            if aWt != bWt { return !aWt }
            if a.skillCount != b.skillCount { return a.skillCount > b.skillCount }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    public static func collapseStandaloneSkills(
        _ skills: [Skill],
        apps: [DetectedApp],
        home: String? = nil
    ) -> [CollapsedSkillItem] {
        var bySlug: [String: [Skill]] = [:]
        for sk in skills {
            bySlug[sk.slug.lowercased(), default: []].append(sk)
        }

        let appLabelByKey = Dictionary(uniqueKeysWithValues: apps.map { ($0.key, $0.label) })
        var items: [CollapsedSkillItem] = []

        for (_, rawVariants) in bySlug {
            let variants = rawVariants.sorted { a, b in
                let ra = rankSkillCopy(a)
                let rb = rankSkillCopy(b)
                if ra != rb { return ra < rb }
                return a.updatedAt > b.updatedAt
            }
            guard let primary = variants.first else { continue }

            let hasDrift = variants.count > 1 && (
                variants.contains { v in v.apps.contains { $0.drifted == true } } ||
                Set(variants.map { $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines) }).count > 1
            )

            var seenKeys = Set<String>()
            var merged: [MergedHarnessBadge] = []

            for variant in variants {
                if let repo = skillRepoInfo(for: variant, apps: apps, home: home) {
                    for h in repo.harnesses where !seenKeys.contains(h.harnessKey) {
                        seenKeys.insert(h.harnessKey)
                        merged.append(MergedHarnessBadge(harnessKey: h.harnessKey, label: h.label))
                    }
                } else {
                    for a in variant.apps where a.enabled && a.kind != .broken && !seenKeys.contains(a.app) {
                        seenKeys.insert(a.app)
                        let label = appLabelByKey[a.app] ?? HarnessCatalog.appLabel(for: a.app)
                        merged.append(MergedHarnessBadge(harnessKey: a.app, label: label))
                    }
                }
            }

            let priority = [
                "claude", "codex", "cursor", "gemini", "claude-desktop",
                "grok", "grok-bot", "claude-duet", "dot", "muse",
                "copilot", "windsurf", "openclaw", "kiro", "hermes", "opencode", "continue", "aider"
            ]
            merged.sort { a, b in
                let ia = priority.firstIndex(of: a.harnessKey) ?? 99
                let ib = priority.firstIndex(of: b.harnessKey) ?? 99
                if ia != ib { return ia < ib }
                return a.label < b.label
            }

            let primaryRepo = skillRepoInfo(for: primary, apps: apps, home: home)
            items.append(
                CollapsedSkillItem(
                    skill: primary,
                    variants: variants,
                    hasDrift: hasDrift,
                    mergedHarnesses: merged,
                    repoInfo: primaryRepo
                )
            )
        }

        return items
    }

    public static func computeHierarchicalStores(from scanResult: ScanResult) -> [HierarchicalStoreNode] {
        var map: [String: HierarchicalStoreNode] = [:]

        for st in scanResult.stores {
            if st.category == .plugin, let appKey = st.appKey {
                let homeKey = "\(appKey)-home"
                let parentLabel = "\(HarnessCatalog.appLabel(for: appKey)) folder"
                var existing = map[homeKey] ?? HierarchicalStoreNode(
                    key: homeKey,
                    label: parentLabel,
                    path: st.path,
                    count: 0,
                    category: .app
                )
                existing.count += st.count
                map[homeKey] = existing
            } else {
                var existing = map[st.key] ?? HierarchicalStoreNode(
                    key: st.key,
                    label: st.label,
                    path: st.path,
                    count: 0,
                    category: st.category
                )
                // Prefer the real non-plugin store path over a plugin subfolder path
                existing.path = st.path
                existing.label = st.label
                existing.count += st.count
                map[st.key] = existing
            }
        }

        return map.values.sorted { a, b in
            if (a.key == "shared") != (b.key == "shared") { return a.key == "shared" }
            if a.count != b.count { return a.count > b.count }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
    }

    public static func computeAppStoreBreakdown(
        appKey: String,
        scanResult: ScanResult
    ) -> [AppStoreBreakdownNode] {
        var map: [String: AppStoreBreakdownNode] = [:]

        for skill in scanResult.skills {
            guard let appEntry = skill.apps.first(where: { $0.app == appKey }) else { continue }
            let isActive = appEntry.enabled && appEntry.kind != .broken

            let targetKey: String
            let targetLabel: String
            let targetPath: String
            let targetCat: StoreCategory?

            if skill.store.category == .plugin, let ownerApp = skill.store.appKey {
                targetKey = "\(ownerApp)-home"
                targetLabel = "\(HarnessCatalog.appLabel(for: ownerApp)) folder"
                targetPath = skill.store.path
                targetCat = .app
            } else {
                targetKey = skill.store.key
                targetLabel = skill.store.label
                targetPath = skill.store.path
                targetCat = skill.store.category
            }

            var node = map[targetKey] ?? AppStoreBreakdownNode(
                key: targetKey,
                label: targetLabel,
                path: targetPath,
                active: 0,
                inactive: 0,
                total: 0,
                category: targetCat
            )
            if isActive { node.active += 1 } else { node.inactive += 1 }
            node.total += 1
            map[targetKey] = node
        }

        return map.values.sorted { a, b in
            if (a.key == "shared") != (b.key == "shared") { return a.key == "shared" }
            if a.total != b.total { return a.total > b.total }
            return a.label.localizedCaseInsensitiveCompare(b.label) == .orderedAscending
        }
    }

    public static func buildSideBySideRows(from lines: [DiffLine]) -> [SideBySideDiffRow] {
        var rows: [SideBySideDiffRow] = []
        var rowIdx = 0
        var i = 0

        while i < lines.count {
            let line = lines[i]
            if line.type == .normal {
                rows.append(
                    SideBySideDiffRow(
                        id: rowIdx,
                        leftLineNumber: line.lineA,
                        leftContent: line.content,
                        leftKind: .normal,
                        rightLineNumber: line.lineB,
                        rightContent: line.content,
                        rightKind: .normal
                    )
                )
                rowIdx += 1
                i += 1
            } else {
                var deletes: [DiffLine] = []
                var adds: [DiffLine] = []
                while i < lines.count && lines[i].type != .normal {
                    if lines[i].type == .delete {
                        deletes.append(lines[i])
                    } else if lines[i].type == .add {
                        adds.append(lines[i])
                    }
                    i += 1
                }
                let count = max(deletes.count, adds.count)
                for k in 0..<count {
                    let del = k < deletes.count ? deletes[k] : nil
                    let add = k < adds.count ? adds[k] : nil
                    rows.append(
                        SideBySideDiffRow(
                            id: rowIdx,
                            leftLineNumber: del?.lineA,
                            leftContent: del?.content,
                            leftKind: del != nil ? .delete : nil,
                            rightLineNumber: add?.lineB,
                            rightContent: add?.content,
                            rightKind: add != nil ? .add : nil
                        )
                    )
                    rowIdx += 1
                }
            }
        }

        return rows
    }
}
