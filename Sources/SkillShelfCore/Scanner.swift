import Foundation

public struct DirectoryFingerprint: Sendable {
    public var fileCount: Int
    public var sizeBytes: Int
    public var newestMtime: Date
    public var contentHash: String

    public init(fileCount: Int, sizeBytes: Int, newestMtime: Date, contentHash: String) {
        self.fileCount = fileCount
        self.sizeBytes = sizeBytes
        self.newestMtime = newestMtime
        self.contentHash = contentHash
    }
}

public struct SkillScanner: Sendable {
    public let store: ShelfStore

    public init(store: ShelfStore = ShelfStore()) {
        self.store = store
    }

    public func probeSkillPath(_ targetPath: String) -> PathProbeResult {
        let home = store.userHome
        let resolved = PathUtils.expandTilde(targetPath, home: home)
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir)

        guard exists, isDir.boolValue else {
            return PathProbeResult(
                path: targetPath,
                resolvedPath: resolved,
                exists: exists,
                isDirectory: isDir.boolValue,
                skillCount: 0,
                skillFolders: [],
                sampleSkills: []
            )
        }

        let skillDirs = Self.findSkillDirectories(in: resolved, maxDepth: 4)
        var samples: [PathProbeSampleSkill] = []

        for dir in skillDirs.prefix(10) {
            let slug = (dir as NSString).lastPathComponent
            var rawName = slug
            let skillMd = (dir as NSString).appendingPathComponent("SKILL.md")
            if let content = try? String(contentsOfFile: skillMd, encoding: .utf8) {
                let parsed = FrontmatterParser.parse(content)
                if let fmName = parsed.data["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !fmName.isEmpty {
                    rawName = fmName
                }
            }
            samples.append(
                PathProbeSampleSkill(
                    name: PathUtils.formatTitleCase(rawName),
                    slug: slug,
                    path: PathUtils.toTilde(dir, home: home)
                )
            )
        }

        let detectedApp = HarnessCatalog.detectAppFromFoundPath(resolved, home: home)
        return PathProbeResult(
            path: targetPath,
            resolvedPath: resolved,
            exists: true,
            isDirectory: true,
            skillCount: skillDirs.count,
            skillFolders: skillDirs.map { PathUtils.toTilde($0, home: home) },
            sampleSkills: samples,
            detectedApp: detectedApp
        )
    }

    public static func computeDirectoryFingerprint(at dirPath: String) -> DirectoryFingerprint {
        let fm = FileManager.default
        var fileCount = 0
        var sizeBytes = 0
        var newestMtime = Date(timeIntervalSince1970: 0)
        var fileHashes: [(rel: String, hash: String)] = []
        var visitedDirs: Set<String> = [ShelfStore.resolveRealPath(dirPath)]

        func walk(_ current: String, relPrefix: String, depth: Int) {
            if depth > 8 { return }
            guard let names = try? fm.contentsOfDirectory(atPath: current) else { return }
            for name in names {
                if HarnessCatalog.isAlwaysIgnoredEntry(name) { continue }
                let full = (current as NSString).appendingPathComponent(name)
                let rel = relPrefix.isEmpty ? name : "\(relPrefix)/\(name)"
                let resolved = ShelfStore.resolveRealPath(full)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: resolved, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if HarnessCatalog.isIgnoredDir(name) { continue }
                    guard !visitedDirs.contains(resolved) else { continue }
                    visitedDirs.insert(resolved)
                    walk(resolved, relPrefix: rel, depth: depth + 1)
                } else {
                    let attrs = try? fm.attributesOfItem(atPath: resolved)
                    if let attrs {
                        fileCount += 1
                        if let fileSize = attrs[.size] as? Int {
                            sizeBytes += fileSize
                        }
                        if let mtime = attrs[.modificationDate] as? Date, mtime > newestMtime {
                            newestMtime = mtime
                        }
                    }
                    // Hash files up to 2 MB directly; larger binary assets hash size+mtime metadata
                    if let attrs, let fSize = attrs[.size] as? Int,
                       fSize > 2_000_000 {
                        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
                        fileHashes.append((rel: rel, hash: PathUtils.sha256Hex(Data("\(fSize):\(mtime)".utf8))))
                    } else if let data = try? Data(contentsOf: URL(fileURLWithPath: resolved)) {
                        fileHashes.append((rel: rel, hash: PathUtils.sha256Hex(data)))
                    }
                }
            }
        }

        walk(dirPath, relPrefix: "", depth: 0)
        fileHashes.sort { $0.rel < $1.rel }
        let combined = fileHashes.map { "\($0.rel):\($0.hash)\n" }.joined()
        let contentHash = PathUtils.sha256Hex(Data(combined.utf8))
        if newestMtime.timeIntervalSince1970 == 0 {
            newestMtime = Date()
        }
        return DirectoryFingerprint(
            fileCount: max(fileCount, 1),
            sizeBytes: sizeBytes,
            newestMtime: newestMtime,
            contentHash: contentHash
        )
    }

    public static func detectLinkedGitWorktree(at repoDir: String) -> (isWorktree: Bool, mainRepoPath: String?) {
        let dotGit = (repoDir as NSString).appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDir), !isDir.boolValue,
              let raw = try? String(contentsOfFile: dotGit, encoding: .utf8)
        else {
            return (false, nil)
        }
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("gitdir:") {
                let rawTarget = String(trimmed.dropFirst("gitdir:".count)).trimmingCharacters(in: .whitespaces)
                let resolvedTarget: String
                if rawTarget.hasPrefix("/") {
                    resolvedTarget = rawTarget
                } else {
                    resolvedTarget = URL(fileURLWithPath: repoDir).appendingPathComponent(rawTarget).standardized.path
                }
                if let range = resolvedTarget.range(of: "/.git/worktrees/") {
                    return (true, String(resolvedTarget[..<range.lowerBound]))
                }
            }
        }
        return (false, nil)
    }

    public static func findSkillDirectories(in searchRoot: String, maxDepth: Int = 4) -> [String] {
        let fm = FileManager.default
        let baseName = (searchRoot as NSString).lastPathComponent
        guard !HarnessCatalog.isIgnoredDir(baseName) else { return [] }

        var results: [String] = []
        var visited = Set<String>()

        let allowedDotDirs: Set<String> = [
            ".agents", ".claude", ".codex", ".gemini", ".cursor",
            ".copilot", ".continue", ".aider", ".aider-desk",
            ".hermes", ".grok", ".muse", ".openclaw", ".kiro", ".dot", ".config"
        ]

        func walk(_ current: String, depth: Int) {
            if depth > maxDepth { return }

            let isLink = ShelfStore.isSymbolicLink(atPath: current)
            if isLink {
                var targetIsDir: ObjCBool = false
                if !fm.fileExists(atPath: current, isDirectory: &targetIsDir) {
                    // Broken symlink inside a skills directory! Record it if parent looks like a skills container.
                    let parentName = ((current as NSString).deletingLastPathComponent as NSString).lastPathComponent
                    if parentName == "skills" || parentName == "skills-cursor" {
                        results.append(current)
                    }
                    return
                }
            }

            let realCurrent = ShelfStore.resolveRealPath(current)
            let visitKey = isLink ? "\(current)->\(realCurrent)" : realCurrent
            if visited.contains(visitKey) { return }
            visited.insert(visitKey)

            guard let entries = try? fm.contentsOfDirectory(atPath: current) else { return }

            if entries.contains(".git") {
                let wt = detectLinkedGitWorktree(at: current)
                if wt.isWorktree { return }
            }

            if entries.contains(where: { $0.lowercased() == "skill.md" }) {
                results.append(current)
                return
            }

            for name in entries {
                if name.hasPrefix(".") && !allowedDotDirs.contains(name) { continue }
                if HarnessCatalog.isIgnoredDir(name) { continue }
                let next = (current as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                if ShelfStore.isSymbolicLink(atPath: next) || (fm.fileExists(atPath: next, isDirectory: &isDir) && isDir.boolValue) {
                    walk(next, depth: depth + 1)
                }
            }
        }

        walk(searchRoot, depth: 0)
        return results
    }

    private struct SkillLocation: Sendable {
        var foundPath: String
        var isSymlink: Bool
        var symlinkTarget: String?
        var realPath: String
        var isBroken: Bool
        var detectedAppKey: String?
    }

    private struct SkillContents: Sendable {
        var frontmatter: [String: JSONValue]
        var name: String
        var slug: String
        var description: String
        var prompt: String
        var fingerprint: DirectoryFingerprint
    }

    private func resolveSkillLocation(
        _ skillDirPath: String,
        customHarnesses: [CustomHarness]
    ) -> SkillLocation {
        let fm = FileManager.default
        let home = store.userHome
        let isSymlink = ShelfStore.isSymbolicLink(atPath: skillDirPath)
        var symlinkTarget: String?
        var realPath = skillDirPath
        var isBroken = false

        if isSymlink {
            if let rawDest = try? fm.destinationOfSymbolicLink(atPath: skillDirPath) {
                let resolvedDest: String
                if rawDest.hasPrefix("/") {
                    resolvedDest = rawDest
                } else {
                    let parent = (skillDirPath as NSString).deletingLastPathComponent
                    resolvedDest = URL(fileURLWithPath: parent).appendingPathComponent(rawDest).standardized.path
                }
                symlinkTarget = resolvedDest
                if fm.fileExists(atPath: resolvedDest) {
                    realPath = ShelfStore.resolveRealPath(skillDirPath)
                } else {
                    isBroken = true
                    realPath = resolvedDest
                }
            } else {
                isBroken = true
            }
        } else {
            realPath = ShelfStore.resolveRealPath(skillDirPath)
        }

        let detectedApp = HarnessCatalog.detectAppFromFoundPath(skillDirPath, customHarnesses: customHarnesses, home: home)

        return SkillLocation(
            foundPath: skillDirPath,
            isSymlink: isSymlink,
            symlinkTarget: symlinkTarget,
            realPath: realPath,
            isBroken: isBroken,
            detectedAppKey: detectedApp
        )
    }

    private static func inspectSkillContents(at realPath: String) -> SkillContents? {
        let skillFile = (realPath as NSString).appendingPathComponent("SKILL.md")
        guard let skillContent = try? String(contentsOfFile: skillFile, encoding: .utf8) else {
            return nil
        }

        let parsed = FrontmatterParser.parse(skillContent)
        let slug = (realPath as NSString).lastPathComponent
        let rawName = parsed.data["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRawName = (rawName?.isEmpty == false) ? rawName! : slug
        let displayName = PathUtils.formatTitleCase(effectiveRawName)

        let rawDesc = parsed.data["description"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = (rawDesc?.isEmpty == false)
            ? rawDesc!
            : "Agent skill with custom instructions and workflow tools."
        let trimmedBody = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = trimmedBody.isEmpty ? skillContent.trimmingCharacters(in: .whitespacesAndNewlines) : trimmedBody

        let fp = Self.computeDirectoryFingerprint(at: realPath)

        return SkillContents(
            frontmatter: parsed.data,
            name: displayName,
            slug: slug,
            description: description,
            prompt: prompt,
            fingerprint: fp
        )
    }

    public func scanMachineSkills(
        customWatchRoots: [String]? = nil,
        includeHomeRepositories: Bool = true
    ) async -> ScanResult {
        await scanMachineSkillsWithFingerprints(
            customWatchRoots: customWatchRoots,
            includeHomeRepositories: includeHomeRepositories
        ).result
    }

    /// Returns fingerprints for live skill directories, keyed by resolved path.
    public func scanMachineSkillsWithFingerprints(
        customWatchRoots: [String]? = nil,
        includeHomeRepositories: Bool = true
    ) async -> (result: ScanResult, fingerprintsByRealPath: [String: DirectoryFingerprint]) {
        let fm = FileManager.default
        let home = store.userHome
        let state = store.loadState()
        let effectiveCustomRoots = customWatchRoots ?? state.customWatchFolders
        let exportsRoot = store.exportsRoot

        var allAppDefs: [AppDefinition] = HarnessCatalog.knownApps(home: home).map { app in
            if HarnessCatalog.cloudExportHarnessKeys.contains(app.key) {
                var copy = app
                copy.globalPath = "\(exportsRoot)/targets/\(app.key)"
                return copy
            }
            return app
        }

        var searchRoots: [String] = []
        var watchRoots: [String] = []
        for ch in state.customHarnesses ?? [] {
            if HarnessCatalog.retiredClaudeHarnessKeys.contains(ch.key) { continue }
            let resolvedPath = PathUtils.expandTilde(ch.globalPath, home: home)
            if let idx = allAppDefs.firstIndex(where: { $0.key == ch.key }) {
                allAppDefs[idx].globalPath = resolvedPath
                if !ch.label.isEmpty { allAppDefs[idx].label = ch.label }
                if let dk = ch.deliveryKind { allAppDefs[idx].deliveryKind = dk }
            } else {
                allAppDefs.append(
                    AppDefinition(
                        key: ch.key,
                        label: ch.label,
                        globalPath: resolvedPath,
                        deliveryKind: ch.deliveryKind ?? .localDir
                    )
                )
            }
            if !HarnessCatalog.cloudExportHarnessKeys.contains(ch.key) && ch.deliveryKind != .cloudExport {
                if !searchRoots.contains(resolvedPath) { searchRoots.append(resolvedPath) }
                if !watchRoots.contains(resolvedPath) { watchRoots.append(resolvedPath) }
            }
        }

        let configuredVault = PathUtils.expandTilde(
            state.syncSettings?.canonicalVaultPath ?? "~/.agents/skills",
            home: home
        )
        let configuredVaultReal = ShelfStore.resolveRealPath(configuredVault)
        let defaultVault = "\(home)/.agents/skills"
        let defaultConfigVault = "\(home)/.config/agents/skills"

        func isVaultSkillPath(_ skillPath: String) -> Bool {
            let parent = (skillPath as NSString).deletingLastPathComponent
            return parent == configuredVault ||
                parent == configuredVaultReal ||
                parent == defaultVault ||
                parent == defaultConfigVault
        }

        if !searchRoots.contains(configuredVault) { searchRoots.append(configuredVault) }
        if !searchRoots.contains(defaultVault) { searchRoots.append(defaultVault) }
        if !watchRoots.contains(configuredVault) { watchRoots.append(configuredVault) }
        if !watchRoots.contains(defaultVault) { watchRoots.append(defaultVault) }

        for app in allAppDefs {
            if HarnessCatalog.cloudExportHarnessKeys.contains(app.key) || app.deliveryKind == .cloudExport {
                continue
            }
            if !searchRoots.contains(app.globalPath) {
                searchRoots.append(app.globalPath)
            }
            if !watchRoots.contains(app.globalPath) {
                watchRoots.append(app.globalPath)
            }
            let parentRoot = (app.globalPath as NSString).deletingLastPathComponent
            if parentRoot != home && !searchRoots.contains(parentRoot) {
                searchRoots.append(parentRoot)
            }
        }

        for extra in HarnessCatalog.extraAppPaths(home: home) {
            if !searchRoots.contains(extra.path) {
                searchRoots.append(extra.path)
            }
            let leaf = (extra.path as NSString).lastPathComponent.lowercased()
            if (leaf.contains("skill") || leaf.contains("plugin") || leaf.contains("rule")) && !watchRoots.contains(extra.path) {
                watchRoots.append(extra.path)
            }
        }

        let expandedCustomSet = Set(effectiveCustomRoots.map { PathUtils.expandTilde($0, home: home) })
        for custom in expandedCustomSet where !custom.isEmpty {
            if !searchRoots.contains(custom) {
                searchRoots.append(custom)
            }
            if !watchRoots.contains(custom) {
                watchRoots.append(custom)
            }
        }

        // Parallel discovery across searchRoots
        let discoveredFromRoots = await withTaskGroup(of: [String].self) { group -> Set<String> in
            for root in searchRoots {
                let isCustom = expandedCustomSet.contains(root)
                group.addTask {
                    var isDir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else {
                        return []
                    }
                    let depth = root.hasSuffix("/skills") ? 2 : (isCustom ? 4 : 3)
                    return Self.findSkillDirectories(in: root, maxDepth: depth)
                }
            }
            var combined = Set<String>()
            for await paths in group {
                combined.formUnion(paths)
            }
            return combined
        }

        var discoveredSkillPaths = discoveredFromRoots

        if includeHomeRepositories {
            let projectSkillsFolders = [
                ".agents/skills", ".claude/skills", ".codex/skills",
                ".gemini/skills", ".cursor/skills", ".grok/skills",
                ".openclaw/skills", ".kiro/skills", "skills"
            ]
            var scannedRepoReals = Set<String>()

            func scanRepo(_ candidateDir: String) {
                let wt = Self.detectLinkedGitWorktree(at: candidateDir)
                let effective = wt.isWorktree ? (wt.mainRepoPath ?? "") : candidateDir
                guard !effective.isEmpty else { return }
                let realRepo = ShelfStore.resolveRealPath(effective)
                guard !scannedRepoReals.contains(realRepo) else { return }
                scannedRepoReals.insert(realRepo)

                for sub in projectSkillsFolders {
                    let subPath = (effective as NSString).appendingPathComponent(sub)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: subPath, isDirectory: &isDir), isDir.boolValue {
                        for p in Self.findSkillDirectories(in: subPath, maxDepth: 2) {
                            discoveredSkillPaths.insert(p)
                        }
                    }
                }
            }

            let containerRoots = ["\(home)/Projects", "\(home)/Developer"]
            for cRoot in containerRoots {
                if let entries = try? fm.contentsOfDirectory(atPath: cRoot) {
                    for name in entries.prefix(40) where !name.hasPrefix(".") && !HarnessCatalog.isIgnoredDir(name) {
                        let pDir = (cRoot as NSString).appendingPathComponent(name)
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: pDir, isDirectory: &isDir), isDir.boolValue {
                            scanRepo(pDir)
                        }
                    }
                }
            }

            let docsSkills = "\(home)/Documents/Skills"
            var isDocsDir: ObjCBool = false
            if fm.fileExists(atPath: docsSkills, isDirectory: &isDocsDir), isDocsDir.boolValue {
                scanRepo(docsSkills)
            }

            if let homeEntries = try? fm.contentsOfDirectory(atPath: home) {
                for name in homeEntries where !name.hasPrefix(".") && !HarnessCatalog.isIgnoredDir(name) {
                    let pDir = (home as NSString).appendingPathComponent(name)
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: pDir, isDirectory: &isDir), isDir.boolValue {
                        scanRepo(pDir)
                    }
                }
            }
        }

        let customHarnesses = state.customHarnesses ?? []
        let locations = discoveredSkillPaths.sorted().map {
            resolveSkillLocation($0, customHarnesses: customHarnesses)
        }
        let byRealPath = Dictionary(grouping: locations, by: \.realPath)
        let readablePaths = byRealPath.keys.filter { realPath in
            byRealPath[realPath]?.contains { !$0.isBroken } == true
        }
        let contentsByRealPath = await withTaskGroup(of: (String, SkillContents?).self) { group in
            for realPath in readablePaths {
                group.addTask { (realPath, Self.inspectSkillContents(at: realPath)) }
            }
            var contents: [String: SkillContents] = [:]
            for await (realPath, skill) in group {
                contents[realPath] = skill
            }
            return contents
        }
        let fingerprintsByRealPath = contentsByRealPath.mapValues(\.fingerprint)
        var realPathToHash = fingerprintsByRealPath.mapValues(\.contentHash)

        let disabledMap = Dictionary(grouping: state.disabledSkills, by: \.skillId)
        let claudeDesktopEnabledBySlug = Self.detectClaudeDesktopEnabledSkills(home: home)
        let extraPaths = HarnessCatalog.extraAppPaths(home: home)
        let availableSharedApps = allAppDefs.filter { app in
            HarnessCatalog.nativeSharedAgentsApps.contains(app.key) && (
                fm.fileExists(atPath: app.globalPath) ||
                extraPaths.contains { $0.app == app.key && fm.fileExists(atPath: $0.path) }
            )
        }
        var skillList: [Skill] = []

        for (realPath, locations) in byRealPath {
            let contents = contentsByRealPath[realPath]
            let group = contents == nil ? locations.filter(\.isBroken) : locations
            guard let primary = group.first(where: { !$0.isSymlink })
                ?? group.first(where: { !$0.isBroken }) ?? group.first else { continue }
            let skillId = PathUtils.sha1Prefix(realPath, length: 16)
            let slug = contents?.slug ?? (primary.foundPath as NSString).lastPathComponent
            let description = contents?.description ?? "Shortcut points to a missing directory on this Mac."
            let prompt = contents?.prompt ?? ""
            let fingerprint = contents?.fingerprint
            let skillStore = HarnessCatalog.resolveStore(realPath: realPath, home: home)

            var appEntries: [SkillAppEntry] = []
            var seenAppKeys = Set<String>()

            for member in group {
                let resolvedAppKey: String?
                if let appKey = member.detectedAppKey {
                    resolvedAppKey = appKey
                } else if member.isBroken {
                    resolvedAppKey = isVaultSkillPath(member.foundPath)
                        ? "shared"
                        : HarnessCatalog.resolveStore(realPath: member.foundPath, home: home).key
                } else {
                    resolvedAppKey = nil
                }

                if let appKey = resolvedAppKey, !seenAppKeys.contains(appKey) {
                    seenAppKeys.insert(appKey)
                    appEntries.append(
                        SkillAppEntry(
                            app: appKey,
                            path: PathUtils.toTilde(member.foundPath, home: home),
                            kind: member.isBroken ? .broken : (member.isSymlink ? .link : .copy),
                            enabled: true,
                            targetPath: member.symlinkTarget.map { PathUtils.toTilde($0, home: home) }
                        )
                    )
                }
            }

            let disabledForSkill = disabledMap[skillId] ?? []
            let isClaudeDisabled = disabledForSkill.contains { $0.app == "claude" || $0.app == "claude-desktop" }
            let lowerSlug = slug.lowercased()
            let claudeCoworkPath = claudeDesktopEnabledBySlug[lowerSlug]

            if let claudeIdx = appEntries.firstIndex(where: { $0.app == "claude" && $0.enabled && $0.kind != .broken }) {
                appEntries[claudeIdx].surfaces = claudeCoworkPath != nil ? ["Code", "Cowork"] : ["Code"]
            } else if let claudeCoworkPath,
                      !primary.isBroken,
                      !seenAppKeys.contains("claude"),
                      !isClaudeDisabled
            {
                seenAppKeys.insert("claude")
                appEntries.append(
                    SkillAppEntry(
                        app: "claude",
                        path: PathUtils.toTilde(claudeCoworkPath, home: home),
                        kind: .copy,
                        enabled: true,
                        surfaces: ["Cowork"]
                    )
                )
            }

            let isSharedSkill = skillStore.key == "shared" || isVaultSkillPath(primary.realPath)

            if isSharedSkill && !primary.isBroken {
                for appDef in availableSharedApps where !seenAppKeys.contains(appDef.key) {
                    let isDis = disabledForSkill.contains { $0.app == appDef.key }
                    seenAppKeys.insert(appDef.key)
                    let appLinkPath = PathUtils.toTilde(
                        (appDef.globalPath as NSString).appendingPathComponent(slug),
                        home: home
                    )
                    appEntries.append(
                        SkillAppEntry(
                            app: appDef.key,
                            path: appLinkPath,
                            kind: .link,
                            enabled: !isDis,
                            targetPath: PathUtils.toTilde(primary.realPath, home: home)
                        )
                    )
                }
            }

            for dis in disabledForSkill {
                if dis.app == "claude-duet" { continue }
                let normalizedApp = dis.app == "claude-desktop" ? "claude" : dis.app
                guard !seenAppKeys.contains(normalizedApp) else { continue }
                seenAppKeys.insert(normalizedApp)
                appEntries.append(
                    SkillAppEntry(
                        app: normalizedApp,
                        path: PathUtils.toTilde(dis.originalPath, home: home),
                        kind: dis.isSymlink ? .link : .copy,
                        enabled: false
                    )
                )
            }

            skillList.append(
                Skill(
                    id: skillId,
                    name: contents?.name ?? PathUtils.formatTitleCase(slug),
                    slug: slug,
                    description: description,
                    prompt: prompt.isEmpty ? description : prompt,
                    realPath: realPath,
                    store: skillStore,
                    updatedAt: fingerprint.map { PathUtils.isoTimestamp($0.newestMtime) } ?? PathUtils.isoTimestamp(),
                    fileCount: fingerprint?.fileCount ?? 0,
                    sizeBytes: fingerprint?.sizeBytes ?? 0,
                    apps: appEntries,
                    frontmatter: contents?.frontmatter ?? [:],
                    invalid: primary.isBroken ? true : nil,
                    error: primary.isBroken ? "Broken symlink target" : nil
                )
            )
        }

        // Reconstruct fully quarantined/disabled skills
        let presentIds = Set(skillList.map(\.id))
        let missingDisabled = state.disabledSkills.filter { !presentIds.contains($0.skillId) }
        var missingById: [String: [DisabledSkillRecord]] = [:]
        for dis in missingDisabled {
            missingById[dis.skillId, default: []].append(dis)
        }

        for (skillId, disabledEntries) in missingById {
            let primaryDis = disabledEntries[0]
            let originalFull = PathUtils.expandTilde(primaryDis.originalPath, home: home)
            let quarantineFull = primaryDis.quarantinePath.isEmpty ? "" : PathUtils.expandTilde(primaryDis.quarantinePath, home: home)
            let symlinkFull: String = {
                guard let rawTarget = primaryDis.symlinkTarget, !rawTarget.isEmpty else { return "" }
                let expanded = PathUtils.expandTilde(rawTarget, home: home)
                if expanded.hasPrefix("/") {
                    return URL(fileURLWithPath: expanded).standardizedFileURL.path
                }
                let origParent = (originalFull as NSString).deletingLastPathComponent
                return URL(fileURLWithPath: origParent).appendingPathComponent(expanded).standardizedFileURL.path
            }()

            var candidatePath = ""
            if !quarantineFull.isEmpty && fm.fileExists(atPath: quarantineFull) {
                candidatePath = quarantineFull
            } else if !symlinkFull.isEmpty && fm.fileExists(atPath: symlinkFull) {
                candidatePath = symlinkFull
            } else if fm.fileExists(atPath: originalFull) {
                candidatePath = originalFull
            }
            guard !candidatePath.isEmpty else { continue }

            var name = PathUtils.formatTitleCase(primaryDis.slug)
            var slug = primaryDis.slug
            var description = "Disabled skill"
            var prompt = ""
            var frontmatter: [String: JSONValue] = [:]
            let skillMdPath = (candidatePath as NSString).appendingPathComponent("SKILL.md")
            if let content = try? String(contentsOfFile: skillMdPath, encoding: .utf8) {
                let parsed = FrontmatterParser.parse(content)
                frontmatter = parsed.data
                if let fmName = parsed.data["name"]?.stringValue, !fmName.isEmpty {
                    name = PathUtils.formatTitleCase(fmName)
                }
                if let fmSlug = parsed.data["slug"]?.stringValue, !fmSlug.isEmpty {
                    slug = fmSlug
                }
                if let fmDesc = parsed.data["description"]?.stringValue, !fmDesc.isEmpty {
                    description = fmDesc
                }
                prompt = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let fp = Self.computeDirectoryFingerprint(at: candidatePath)
            let canonicalOriginal = symlinkFull.isEmpty ? originalFull : symlinkFull
            realPathToHash[canonicalOriginal] = fp.contentHash

            var seenMissingApps = Set<String>()
            var appEntries: [SkillAppEntry] = []
            for dis in disabledEntries {
                if dis.app == "claude-duet" { continue }
                let normalizedApp = dis.app == "claude-desktop" ? "claude" : dis.app
                guard seenMissingApps.insert(normalizedApp).inserted else { continue }
                appEntries.append(
                    SkillAppEntry(
                        app: normalizedApp,
                        path: PathUtils.toTilde(dis.originalPath, home: home),
                        kind: dis.isSymlink ? .link : .copy,
                        enabled: false,
                        targetPath: dis.symlinkTarget.map { PathUtils.toTilde($0, home: home) }
                    )
                )
            }

            skillList.append(
                Skill(
                    id: skillId,
                    name: name,
                    slug: slug,
                    description: description,
                    prompt: prompt.isEmpty ? description : prompt,
                    realPath: canonicalOriginal,
                    store: HarnessCatalog.resolveStore(realPath: canonicalOriginal, home: home),
                    updatedAt: PathUtils.isoTimestamp(fp.newestMtime),
                    fileCount: fp.fileCount,
                    sizeBytes: fp.sizeBytes,
                    apps: appEntries,
                    frontmatter: frontmatter
                )
            )
        }

        // Detect independent copies & code drift across distinct realPaths sharing a skill slug
        var indicesBySlug: [String: [Int]] = [:]
        for idx in skillList.indices where skillList[idx].invalid != true {
            indicesBySlug[skillList[idx].slug.lowercased(), default: []].append(idx)
        }

        for (_, indices) in indicesBySlug where indices.count > 1 {
            let hashes = Set(indices.map { realPathToHash[skillList[$0].realPath] ?? "unknown" })
            let hasDrift = hashes.count > 1
            if hasDrift {
                for idx in indices {
                    for appIdx in skillList[idx].apps.indices {
                        if skillList[idx].apps[appIdx].kind != .broken {
                            skillList[idx].apps[appIdx].drifted = true
                        }
                    }
                }
            }
        }

        // Attach cloud-export targets (Grok Bot, Dot)
        let cloudMap = state.cloudTargetSkills ?? [:]
        func storePriority(_ sk: Skill) -> Int {
            if sk.store.key == "shared" || isVaultSkillPath(sk.realPath) { return 0 }
            if sk.store.category == .app { return 1 }
            if sk.store.category == .plugin { return 2 }
            return 3
        }

        var winnerIdxBySlug: [String: Int] = [:]
        for idx in skillList.indices {
            let slug = skillList[idx].slug
            if let existingIdx = winnerIdxBySlug[slug] {
                let pNew = storePriority(skillList[idx])
                let pOld = storePriority(skillList[existingIdx])
                if pNew < pOld || (pNew == pOld && skillList[idx].updatedAt > skillList[existingIdx].updatedAt) {
                    winnerIdxBySlug[slug] = idx
                }
            } else {
                winnerIdxBySlug[slug] = idx
            }
        }

        for (cloudKey, slugs) in cloudMap where !HarnessCatalog.retiredClaudeHarnessKeys.contains(cloudKey) {
            for slug in slugs {
                guard let winnerIdx = winnerIdxBySlug[slug] else { continue }
                if skillList[winnerIdx].apps.contains(where: { $0.app == cloudKey }) { continue }
                let winnerId = skillList[winnerIdx].id
                let isDis = (disabledMap[winnerId] ?? []).contains { $0.app == cloudKey }
                let exportSkillPath = PathUtils.toTilde("\(exportsRoot)/targets/\(cloudKey)/\(slug)", home: home)
                skillList[winnerIdx].apps.append(
                    SkillAppEntry(
                        app: cloudKey,
                        path: exportSkillPath,
                        kind: .link,
                        enabled: !isDis,
                        targetPath: PathUtils.toTilde(skillList[winnerIdx].realPath, home: home)
                    )
                )
            }
        }

        skillList.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        var appActiveCounts: [String: Int] = [:]
        for sk in skillList {
            for a in sk.apps where a.enabled && a.kind != .broken {
                appActiveCounts[a.app, default: 0] += 1
            }
        }

        let customKeys = Set((state.customHarnesses ?? []).map(\.key).filter { !HarnessCatalog.retiredClaudeHarnessKeys.contains($0) })
        let setTargetKeys = Set((state.skillSets ?? []).flatMap(\.targetHarnesses).filter { !HarnessCatalog.retiredClaudeHarnessKeys.contains($0) })

        func isHarnessInstalled(_ appDef: AppDefinition) -> Bool {
            if fm.fileExists(atPath: appDef.globalPath) { return true }
            if extraPaths.contains(where: { $0.app == appDef.key && fm.fileExists(atPath: $0.path) }) { return true }
            switch appDef.key {
            case "claude":
                return fm.fileExists(atPath: "\(home)/.claude") ||
                    fm.fileExists(atPath: "\(home)/Library/Application Support/Claude") ||
                    fm.fileExists(atPath: "/Applications/Claude.app")
            case "grok-bot":
                return fm.fileExists(atPath: "\(home)/.grokbot") ||
                    fm.fileExists(atPath: "\(home)/Library/Application Support/Grok Bot") ||
                    fm.fileExists(atPath: "/Applications/Grok Bot.app")
            case "muse":
                return fm.fileExists(atPath: "\(home)/.config/muse") || fm.fileExists(atPath: "\(home)/.muse")
            case "openclaw":
                return fm.fileExists(atPath: "\(home)/.openclaw")
            case "kiro":
                return fm.fileExists(atPath: "\(home)/.kiro")
            case "dot":
                return fm.fileExists(atPath: "\(home)/.dot")
            default:
                return false
            }
        }

        var detectedApps: [DetectedApp] = []
        for appDef in allAppDefs {
            let active = appActiveCounts[appDef.key] ?? 0
            let exists = isHarnessInstalled(appDef) || active > 0
            let explicitlyAdded = customKeys.contains(appDef.key) || setTargetKeys.contains(appDef.key)
            if exists || active > 0 || explicitlyAdded {
                detectedApps.append(
                    DetectedApp(
                        key: appDef.key,
                        label: appDef.label,
                        path: PathUtils.toTilde(appDef.globalPath, home: home),
                        count: active,
                        activeCount: active,
                        exists: exists,
                        deliveryKind: appDef.deliveryKind ?? .localDir
                    )
                )
            }
        }

        var storeMap: [String: DetectedStore] = [:]
        for sk in skillList {
            var entry = storeMap[sk.store.key] ?? DetectedStore(
                key: sk.store.key,
                label: sk.store.label,
                path: sk.store.path,
                count: 0,
                category: sk.store.category,
                appKey: sk.store.appKey
            )
            entry.count += 1
            storeMap[sk.store.key] = entry
        }
        let detectedStores = storeMap.values.sorted { $0.count > $1.count }

        let worthALook = skillList.filter(\.hasAttention).count
        let summary = ShelfSummary(
            totalSkills: skillList.count,
            totalPlaces: detectedStores.count,
            totalApps: detectedApps.count,
            totalStores: detectedStores.count,
            worthALookCount: worthALook
        )

        let watchedTilde = Array(Set(watchRoots.map { PathUtils.toTilde($0, home: home) })).sorted()
        let result = ScanResult(
            skills: skillList,
            apps: detectedApps,
            stores: detectedStores,
            summary: summary,
            scannedAt: PathUtils.isoTimestamp(),
            watchedFolders: watchedTilde
        )

        try? store.saveCachedScan(result)
        return (result, fingerprintsByRealPath)
    }

    /// Reads Claude Desktop's `plugin-list/<account>/<org>/plugins.json` registry and maps
    /// enabled Cowork/Chat ("My Uploads" & marketplace) skill slugs to their local `rpm/` directories.
    public static func detectClaudeDesktopEnabledSkills(home: String) -> [String: String] {
        let fm = FileManager.default
        let pluginListRoot = "\(home)/Library/Application Support/Claude/plugin-list"
        guard fm.fileExists(atPath: pluginListRoot),
              let accounts = try? fm.contentsOfDirectory(atPath: pluginListRoot)
        else { return [:] }

        var bySlug: [String: String] = [:]
        for account in accounts where !account.hasPrefix(".") {
            let accountDir = (pluginListRoot as NSString).appendingPathComponent(account)
            guard let orgs = try? fm.contentsOfDirectory(atPath: accountDir) else { continue }
            for org in orgs where !org.hasPrefix(".") {
                let pluginsFile = ((accountDir as NSString).appendingPathComponent(org) as NSString)
                    .appendingPathComponent("plugins.json")
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: pluginsFile)),
                      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let plugins = root["plugins"] as? [[String: Any]]
                else { continue }

                for plugin in plugins {
                    guard (plugin["enabled"] as? Bool) == true else { continue }
                    let installPath = (plugin["installPath"] as? String) ?? ""
                    let skillsDir = (installPath as NSString).appendingPathComponent("skills")
                    var foundInsideInstall = false

                    if !installPath.isEmpty,
                       let skillDirs = try? fm.contentsOfDirectory(atPath: skillsDir)
                    {
                        for name in skillDirs where !name.hasPrefix(".") {
                            let dir = (skillsDir as NSString).appendingPathComponent(name)
                            if let entries = try? fm.contentsOfDirectory(atPath: dir),
                               entries.contains(where: { $0.lowercased() == "skill.md" })
                            {
                                bySlug[name.lowercased()] = dir
                                foundInsideInstall = true
                            }
                        }
                    }

                    if !foundInsideInstall, !installPath.isEmpty,
                       let entries = try? fm.contentsOfDirectory(atPath: installPath),
                       entries.contains(where: { $0.lowercased() == "skill.md" }),
                       let rawName = plugin["name"] as? String, !rawName.isEmpty
                    {
                        bySlug[rawName.lowercased()] = installPath
                    } else if !foundInsideInstall,
                              let id = plugin["id"] as? String, id.hasSuffix("@My Uploads"),
                              let rawName = plugin["name"] as? String, !rawName.isEmpty
                    {
                        bySlug[rawName.lowercased()] = installPath.isEmpty ? pluginsFile : installPath
                    }
                }
            }
        }
        return bySlug
    }
}
