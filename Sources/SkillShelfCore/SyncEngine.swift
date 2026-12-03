import Foundation

public struct SyncRunOptions: Sendable {
    public var setId: String?
    public var skillSlugs: [String]?
    public var harnesses: [String]?
    public var mode: SyncReconcileMode?
    public var consolidate: Bool
    public var includeHomeRepositories: Bool

    public init(
        setId: String? = nil,
        skillSlugs: [String]? = nil,
        harnesses: [String]? = nil,
        mode: SyncReconcileMode? = nil,
        consolidate: Bool = true,
        includeHomeRepositories: Bool = true
    ) {
        self.setId = setId
        self.skillSlugs = skillSlugs
        self.harnesses = harnesses
        self.mode = mode
        self.consolidate = consolidate
        self.includeHomeRepositories = includeHomeRepositories
    }
}

public enum ShelfSyncPhase: Sendable {
    case scanningSources
    case consolidating
    case linkingSkills
    case buildingExports
    case refreshingLibrary
    case writingManifest

    public var label: String {
        switch self {
        case .scanningSources: "Scanning sources…"
        case .consolidating: "Consolidating skills…"
        case .linkingSkills: "Linking skills…"
        case .buildingExports: "Building exports…"
        case .refreshingLibrary: "Refreshing Library…"
        case .writingManifest: "Writing manifest…"
        }
    }
}

public struct ShelfSyncOutcome: Sendable {
    public var report: SyncReport
    public var result: ScanResult
    public var state: ShelfStateFile
    public var fingerprintsByRealPath: [String: DirectoryFingerprint]
}

public struct ShelfSyncEngine: Sendable {
    public let store: ShelfStore

    public init(store: ShelfStore = ShelfStore()) {
        self.store = store
    }

    public static func slugifySetId(_ name: String) -> String {
        let lowered = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return lowered.isEmpty ? "skill-set" : lowered
    }

    public static func formatSyncSummary(_ report: SyncReport) -> String {
        var parts: [String] = ["Synced"]
        if report.consolidatedCount > 0 {
            parts.append("\(report.consolidatedCount) consolidated")
        }
        parts.append("\(report.linkedEntries.count) linked")
        if !report.exports.isEmpty {
            parts.append("\(report.exports.count) export bundle\(report.exports.count == 1 ? "" : "s") ready")
        }
        if !report.backedUpPaths.isEmpty {
            parts.append("\(report.backedUpPaths.count) drifted backup\(report.backedUpPaths.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ")
    }

    public func upsertSkillSet(
        id: String? = nil,
        name: String,
        description: String? = nil,
        skillSlugs: [String],
        targetHarnesses: [String],
        mode: SyncReconcileMode = .additive
    ) throws -> (set: SkillSet, state: ShelfStateFile) {
        var state = store.loadState()
        var sets = state.skillSets ?? []
        let now = PathUtils.isoTimestamp()
        let cleanSlugs = Array(Set(skillSlugs.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })).sorted()
        let cleanHarnesses = Array(Set(targetHarnesses.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })).sorted()

        var targetIdx: Int?
        if let id, let idx = sets.firstIndex(where: { $0.id == id }) {
            targetIdx = idx
        } else if let idx = sets.firstIndex(where: { $0.name.lowercased() == name.trimmingCharacters(in: .whitespaces).lowercased() }) {
            targetIdx = idx
        }

        let finalSet: SkillSet
        if let idx = targetIdx {
            var updated = sets[idx]
            let trimmedName = name.trimmingCharacters(in: .whitespaces)
            if !trimmedName.isEmpty { updated.name = trimmedName }
            if let description { updated.description = description.trimmingCharacters(in: .whitespaces) }
            updated.skillSlugs = cleanSlugs
            updated.targetHarnesses = cleanHarnesses
            updated.mode = mode
            updated.updatedAt = now
            sets[idx] = updated
            finalSet = updated
        } else {
            let baseId = Self.slugifySetId(id ?? name)
            var uniqueId = baseId
            var counter = 2
            while sets.contains(where: { $0.id == uniqueId }) {
                uniqueId = "\(baseId)-\(counter)"
                counter += 1
            }
            finalSet = SkillSet(
                id: uniqueId,
                name: name.trimmingCharacters(in: .whitespaces),
                description: description?.trimmingCharacters(in: .whitespaces),
                skillSlugs: cleanSlugs,
                targetHarnesses: cleanHarnesses,
                mode: mode,
                updatedAt: now
            )
            sets.append(finalSet)
        }

        state.skillSets = sets
        try store.saveState(state)
        return (finalSet, state)
    }

    public func deleteSkillSet(idOrName: String) throws -> Bool {
        var state = store.loadState()
        let before = (state.skillSets ?? []).count
        state.skillSets = (state.skillSets ?? []).filter {
            $0.id != idOrName && $0.name.lowercased() != idOrName.lowercased()
        }
        let changed = (state.skillSets?.count ?? 0) != before
        if changed {
            try store.saveState(state)
        }
        return changed
    }

    public func updateSyncSettings(
        autoSyncWatcher: Bool? = nil,
        notificationsEnabled: Bool? = nil,
        defaultMode: SyncReconcileMode? = nil,
        canonicalVaultPath: String? = nil
    ) throws -> SyncSettings {
        var state = store.loadState()
        var settings = state.syncSettings ?? SyncSettings()
        if let autoSyncWatcher { settings.autoSyncWatcher = autoSyncWatcher }
        if let notificationsEnabled { settings.notificationsEnabled = notificationsEnabled }
        if let defaultMode { settings.defaultMode = defaultMode }
        if let canonicalVaultPath, !canonicalVaultPath.trimmingCharacters(in: .whitespaces).isEmpty {
            settings.canonicalVaultPath = canonicalVaultPath.trimmingCharacters(in: .whitespaces)
        }
        state.syncSettings = settings
        try store.saveState(state)
        return settings
    }

    public func resolveLocalHarnessSkillsDir(_ harnessKey: String, state: ShelfStateFile) -> String {
        let home = store.userHome
        if let custom = (state.customHarnesses ?? []).first(where: { $0.key == harnessKey }), !custom.globalPath.isEmpty {
            return PathUtils.expandTilde(custom.globalPath, home: home)
        }
        if harnessKey == "gemini" {
            let configSkills = "\(home)/.gemini/config/skills"
            let directSkills = "\(home)/.gemini/skills"
            if FileManager.default.fileExists(atPath: configSkills) && !FileManager.default.fileExists(atPath: directSkills) {
                return configSkills
            }
        }
        if let known = HarnessCatalog.knownApps(home: home).first(where: { $0.key == harnessKey }) {
            return known.globalPath
        }
        return "\(home)/.\(harnessKey)/skills"
    }

    public func runSync(
        options: SyncRunOptions = SyncRunOptions(),
        onProgress: (@Sendable (ShelfSyncPhase) -> Void)? = nil
    ) async throws -> ShelfSyncOutcome {
        var lastPhase: ShelfSyncPhase?
        func reportProgress(_ phase: ShelfSyncPhase) {
            guard lastPhase != phase else { return }
            lastPhase = phase
            onProgress?(phase)
        }

        let fm = FileManager.default
        let home = store.userHome
        var state = store.loadState()
        let syncedAt = PathUtils.isoTimestamp()

        let rawVaultRoot = PathUtils.expandTilde(
            state.syncSettings?.canonicalVaultPath ?? "~/.agents/skills",
            home: home
        )
        let rawExportRoot = store.exportsRoot

        try fm.createDirectory(atPath: rawVaultRoot, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: rawExportRoot, withIntermediateDirectories: true)

        let vaultRoot = ShelfStore.resolveRealPath(rawVaultRoot)
        let exportRoot = ShelfStore.resolveRealPath(rawExportRoot)

        let scanner = SkillScanner(store: store)
        reportProgress(.scanningSources)
        let initialScan = await scanner.scanMachineSkills(includeHomeRepositories: options.includeHomeRepositories)

        var skillsBySlug: [String: [Skill]] = [:]
        for sk in initialScan.skills {
            skillsBySlug[sk.slug, default: []].append(sk)
        }

        var harnessDesiredSlugs: [String: Set<String>] = [:]
        var harnessModes: [String: SyncReconcileMode] = [:]
        var setsToSync: [SkillSet] = []
        var allScopedSlugs = Set<String>()
        var warnings: [String] = []
        let fallbackMode = state.syncSettings?.defaultMode ?? .additive

        if let setId = options.setId, !setId.isEmpty {
            guard let matched = (state.skillSets ?? []).first(where: {
                $0.id == setId || $0.name.lowercased() == setId.lowercased()
            }) else {
                throw NSError(domain: "SkillShelf", code: 404, userInfo: [NSLocalizedDescriptionKey: "Skill Set not found: \(setId)"])
            }
            setsToSync.append(matched)
            let targets = (options.harnesses?.isEmpty == false) ? options.harnesses! : matched.targetHarnesses
            let effMode = options.mode ?? matched.mode
            allScopedSlugs.formUnion(matched.skillSlugs)
            for hKey in targets {
                harnessDesiredSlugs[hKey, default: []].formUnion(matched.skillSlugs)
                if effMode == .mirror {
                    harnessModes[hKey] = .mirror
                } else if harnessModes[hKey] == nil {
                    harnessModes[hKey] = .additive
                }
            }
        } else if let explicitSlugs = options.skillSlugs, !explicitSlugs.isEmpty {
            let resolvedSlugs = explicitSlugs.contains("*") ? Array(skillsBySlug.keys) : explicitSlugs
            let targets = (options.harnesses?.isEmpty == false) ? options.harnesses! : initialScan.apps.map(\.key)
            let effMode = options.mode ?? fallbackMode
            allScopedSlugs.formUnion(resolvedSlugs)
            for hKey in targets {
                harnessDesiredSlugs[hKey, default: []].formUnion(resolvedSlugs)
                harnessModes[hKey] = effMode
            }
        } else {
            let configuredSets = state.skillSets ?? []
            for set in configuredSets {
                setsToSync.append(set)
                let targets = (options.harnesses?.isEmpty == false) ? options.harnesses! : set.targetHarnesses
                let effMode = options.mode ?? set.mode
                allScopedSlugs.formUnion(set.skillSlugs)
                for hKey in targets {
                    harnessDesiredSlugs[hKey, default: []].formUnion(set.skillSlugs)
                    if effMode == .mirror {
                        harnessModes[hKey] = .mirror
                    } else if harnessModes[hKey] == nil {
                        harnessModes[hKey] = .additive
                    }
                }
            }
            if configuredSets.isEmpty, let explicitHarnesses = options.harnesses, !explicitHarnesses.isEmpty {
                let effMode = options.mode ?? fallbackMode
                allScopedSlugs.formUnion(skillsBySlug.keys)
                for hKey in explicitHarnesses {
                    harnessDesiredSlugs[hKey] = allScopedSlugs
                    harnessModes[hKey] = effMode
                }
            }
        }

        var consolidatedCount = 0
        var backedUpPaths: [String] = []
        var linkedEntries: [SyncEntryRef] = []
        var disabledEntries: [SyncEntryRef] = []
        var fallbackSourceBySlug: [String: String] = [:]

        // Step 1: Consolidate scoped skills into canonical vault
        if options.consolidate && !allScopedSlugs.isEmpty {
            reportProgress(.consolidating)
        }
        for slug in allScopedSlugs.sorted() {
            let candidates = skillsBySlug[slug] ?? []
            let vaultSkillDir = (vaultRoot as NSString).appendingPathComponent(slug)
            let vaultExists = fm.fileExists(atPath: (vaultSkillDir as NSString).appendingPathComponent("SKILL.md"))

            if candidates.isEmpty && !vaultExists {
                warnings.append("Skill '\(slug)' was not found on disk.")
                continue
            }

            if !options.consolidate {
                if vaultExists {
                    fallbackSourceBySlug[slug] = vaultSkillDir
                } else if let first = candidates.first {
                    fallbackSourceBySlug[slug] = PathUtils.expandTilde(first.realPath, home: home)
                }
                continue
            }

            struct DirMeta {
                var mtime: Date
                var hash: String
                var label: String
                var replaceable: Bool
            }

            var physicalDirs: [String: DirMeta] = [:]
            if vaultExists {
                let realVault = ShelfStore.resolveRealPath(vaultSkillDir)
                let fp = SkillScanner.computeDirectoryFingerprint(at: realVault)
                physicalDirs[realVault] = DirMeta(mtime: fp.newestMtime, hash: fp.contentHash, label: "vault", replaceable: false)
            }

            for cand in candidates {
                let candReal = ShelfStore.resolveRealPath(PathUtils.expandTilde(cand.realPath, home: home))
                guard fm.fileExists(atPath: (candReal as NSString).appendingPathComponent("SKILL.md")) else { continue }
                if physicalDirs[candReal] != nil { continue }
                let fp = SkillScanner.computeDirectoryFingerprint(at: candReal)
                let rep = isReplaceableGlobalHarnessDir(candReal, state: state)
                physicalDirs[candReal] = DirMeta(mtime: fp.newestMtime, hash: fp.contentHash, label: rep.label, replaceable: rep.replaceable)
            }

            guard let winner = physicalDirs.max(by: { $0.value.mtime < $1.value.mtime }) else {
                warnings.append("No readable SKILL.md found for '\(slug)'.")
                continue
            }

            let existingVaultReal = fm.fileExists(atPath: vaultSkillDir) ? ShelfStore.resolveRealPath(vaultSkillDir) : vaultSkillDir
            if winner.key != existingVaultReal && winner.key != vaultSkillDir {
                if ShelfStore.isSymbolicLink(atPath: vaultSkillDir) {
                    try? fm.removeItem(atPath: vaultSkillDir)
                } else if fm.fileExists(atPath: vaultSkillDir) {
                    let existingFp = SkillScanner.computeDirectoryFingerprint(at: vaultSkillDir)
                    if existingFp.contentHash != winner.value.hash {
                        if let backup = try? backupSkillDirectory(slug: slug, label: "vault", dir: vaultSkillDir) {
                            backedUpPaths.append(PathUtils.toTilde(backup, home: home))
                        }
                    }
                    try? fm.removeItem(atPath: vaultSkillDir)
                }
                try ShelfStore.copyDirectoryDereferencingSymlinks(from: winner.key, to: vaultSkillDir)
                consolidatedCount += 1
            }

            fallbackSourceBySlug[slug] = vaultSkillDir

            for (dirPath, meta) in physicalDirs where dirPath != vaultSkillDir && meta.replaceable {
                if meta.hash != winner.value.hash {
                    if let backup = try? backupSkillDirectory(slug: slug, label: meta.label, dir: dirPath) {
                        backedUpPaths.append(PathUtils.toTilde(backup, home: home))
                    }
                }
                do {
                    if ShelfStore.isSymbolicLink(atPath: dirPath) || fm.fileExists(atPath: dirPath) {
                        try fm.removeItem(atPath: dirPath)
                    }
                    try fm.createSymbolicLink(atPath: dirPath, withDestinationPath: vaultSkillDir)
                    linkedEntries.append(SyncEntryRef(slug: slug, harness: meta.label, path: PathUtils.toTilde(dirPath, home: home)))
                } catch {
                    warnings.append("Failed to link '\(slug)' in \(meta.label): \(error.localizedDescription)")
                }
            }
        }

        // Step 2: Sync to each target harness
        var exports: [SyncExportArtifact] = []
        var cloudTargetSkills = state.cloudTargetSkills ?? [:]

        for hKey in harnessDesiredSlugs.keys.sorted() {
            let desiredSet = harnessDesiredSlugs[hKey] ?? []
            let mode = harnessModes[hKey] ?? .additive
            let customHarness = (state.customHarnesses ?? []).first(where: { $0.key == hKey })
            let isCloud = HarnessCatalog.cloudExportHarnessKeys.contains(hKey)
                || customHarness?.deliveryKind == .cloudExport

            if isCloud {
                let prevSlugs = cloudTargetSkills[hKey] ?? []
                let finalSlugs = mode == .mirror
                    ? desiredSet.sorted()
                    : Array(Set(prevSlugs).union(desiredSet)).sorted()

                cloudTargetSkills[hKey] = finalSlugs
                state.disabledSkills.removeAll { $0.app == hKey && finalSlugs.contains($0.slug) }

                if mode == .mirror {
                    for removed in prevSlugs where !desiredSet.contains(removed) {
                        disabledEntries.append(
                            SyncEntryRef(
                                slug: removed,
                                harness: hKey,
                                path: PathUtils.toTilde("\(exportRoot)/targets/\(hKey)/\(removed)", home: home)
                            )
                        )
                    }
                }

                reportProgress(.buildingExports)
                let cloudLabel = (customHarness?.label.isEmpty == false)
                    ? customHarness!.label
                    : HarnessCatalog.appLabel(for: hKey)
                let artifact = try buildExportBundle(
                    id: hKey,
                    label: cloudLabel,
                    kind: "harness",
                    slugs: finalSlugs,
                    vaultRoot: vaultRoot,
                    fallbackBySlug: fallbackSourceBySlug,
                    exportRoot: exportRoot,
                    includeIndividualSkillZips: true
                )
                exports.append(artifact)
                continue
            }

            reportProgress(.linkingSkills)
            if hKey == "claude-desktop" {
                for slug in desiredSet.sorted() {
                    let src = fallbackSourceBySlug[slug] ?? "\(vaultRoot)/\(slug)"
                    guard fm.fileExists(atPath: "\(src)/SKILL.md") else { continue }
                    let skill = (skillsBySlug[slug]?.first).map { existing -> Skill in
                        var copy = existing
                        copy.realPath = src
                        return copy
                    } ?? Skill(
                        id: PathUtils.sha1Prefix(src),
                        name: slug,
                        slug: slug,
                        description: "Synced agent skill",
                        prompt: "",
                        realPath: src,
                        store: SkillStore(key: "shared", label: "skills.sh", path: PathUtils.toTilde(vaultRoot, home: home), category: .shared),
                        updatedAt: syncedAt,
                        fileCount: 1,
                        sizeBytes: 0,
                        apps: []
                    )
                    if store.syncSkillToClaudeDesktop(skill: skill, enable: true) {
                        linkedEntries.append(SyncEntryRef(slug: slug, harness: hKey, path: "~/Library/Application Support/Claude/.../skills/\(slug)"))
                    }
                }
                if mode == .mirror {
                    for sk in initialScan.skills {
                        let inDesktop = sk.apps.contains { $0.app == "claude-desktop" && $0.enabled }
                        if inDesktop && !desiredSet.contains(sk.slug) {
                            if store.syncSkillToClaudeDesktop(skill: sk, enable: false) {
                                disabledEntries.append(
                                    SyncEntryRef(
                                        slug: sk.slug,
                                        harness: hKey,
                                        path: "~/Library/Application Support/Claude/.../skills/\(sk.slug)"
                                    )
                                )
                            } else {
                                warnings.append("Failed to disable '\(sk.slug)' in Claude Desktop.")
                            }
                        }
                    }
                }
                continue
            }

            let harnessSkillsDir = resolveLocalHarnessSkillsDir(hKey, state: state)
            try fm.createDirectory(atPath: harnessSkillsDir, withIntermediateDirectories: true)

            for slug in desiredSet.sorted() {
                let canonicalSkillDir = fallbackSourceBySlug[slug] ?? "\(vaultRoot)/\(slug)"
                guard fm.fileExists(atPath: "\(canonicalSkillDir)/SKILL.md") else { continue }
                let targetLinkPath = (harnessSkillsDir as NSString).appendingPathComponent(slug)
                if ShelfStore.resolveRealPath(targetLinkPath) == ShelfStore.resolveRealPath(canonicalSkillDir),
                   ShelfStore.isSymbolicLink(atPath: targetLinkPath) || targetLinkPath == canonicalSkillDir {
                    state.disabledSkills.removeAll { $0.app == hKey && $0.slug == slug }
                    continue
                }

                if ShelfStore.isSymbolicLink(atPath: targetLinkPath) {
                    try? fm.removeItem(atPath: targetLinkPath)
                } else if fm.fileExists(atPath: targetLinkPath) {
                    let existingFp = SkillScanner.computeDirectoryFingerprint(at: targetLinkPath)
                    let canonicalFp = SkillScanner.computeDirectoryFingerprint(at: canonicalSkillDir)
                    if existingFp.contentHash != canonicalFp.contentHash {
                        if let backup = try? backupSkillDirectory(slug: slug, label: hKey, dir: targetLinkPath) {
                            backedUpPaths.append(PathUtils.toTilde(backup, home: home))
                        }
                    }
                    try? fm.removeItem(atPath: targetLinkPath)
                }

                try fm.createSymbolicLink(atPath: targetLinkPath, withDestinationPath: canonicalSkillDir)
                linkedEntries.append(SyncEntryRef(slug: slug, harness: hKey, path: PathUtils.toTilde(targetLinkPath, home: home)))
                state.disabledSkills.removeAll { $0.app == hKey && $0.slug == slug }
            }

            if mode == .mirror && ShelfStore.resolveRealPath(harnessSkillsDir) != vaultRoot {
                let existingNames = (try? fm.contentsOfDirectory(atPath: harnessSkillsDir)) ?? []
                for entryName in existingNames where !entryName.hasPrefix(".") && !desiredSet.contains(entryName) {
                    let entryFull = (harnessSkillsDir as NSString).appendingPathComponent(entryName)
                    let resolvedReal = ShelfStore.resolveRealPath(entryFull)
                    let resolvedSkillId = PathUtils.sha1Prefix(resolvedReal)
                    if ShelfStore.isSymbolicLink(atPath: entryFull) {
                        let rawTarget = (try? fm.destinationOfSymbolicLink(atPath: entryFull)) ?? resolvedReal
                        do {
                            try fm.removeItem(atPath: entryFull)
                            state.disabledSkills.removeAll { $0.app == hKey && $0.slug == entryName }
                            state.disabledSkills.append(
                                DisabledSkillRecord(
                                    skillId: resolvedSkillId,
                                    app: hKey,
                                    slug: entryName,
                                    originalPath: PathUtils.toTilde(entryFull, home: home),
                                    quarantinePath: "",
                                    isSymlink: true,
                                    symlinkTarget: rawTarget,
                                    disabledAt: syncedAt
                                )
                            )
                            disabledEntries.append(SyncEntryRef(slug: entryName, harness: hKey, path: PathUtils.toTilde(entryFull, home: home)))
                        } catch {
                            warnings.append("Failed to unlink '\(entryName)' in \(hKey): \(error.localizedDescription)")
                        }
                    } else if fm.fileExists(atPath: "\(entryFull)/SKILL.md") {
                        let qDir = store.quarantineDir(for: hKey)
                        let qPath = (qDir as NSString).appendingPathComponent(entryName)
                        do {
                            try fm.createDirectory(atPath: qDir, withIntermediateDirectories: true)
                            if fm.fileExists(atPath: qPath) || ShelfStore.isSymbolicLink(atPath: qPath) {
                                try fm.removeItem(atPath: qPath)
                            }
                            try fm.moveItem(atPath: entryFull, toPath: qPath)
                            state.disabledSkills.removeAll { $0.app == hKey && $0.slug == entryName }
                            state.disabledSkills.append(
                                DisabledSkillRecord(
                                    skillId: resolvedSkillId,
                                    app: hKey,
                                    slug: entryName,
                                    originalPath: PathUtils.toTilde(entryFull, home: home),
                                    quarantinePath: PathUtils.toTilde(qPath, home: home),
                                    isSymlink: false,
                                    disabledAt: syncedAt
                                )
                            )
                            disabledEntries.append(SyncEntryRef(slug: entryName, harness: hKey, path: PathUtils.toTilde(entryFull, home: home)))
                        } catch {
                            warnings.append("Failed to quarantine '\(entryName)' in \(hKey): \(error.localizedDescription)")
                        }
                    }
                }
            }
        }

        state.cloudTargetSkills = cloudTargetSkills

        // Step 3: Build export folder + .zip for every synced Skill Set
        var currentSets = state.skillSets ?? []
        for set in setsToSync {
            reportProgress(.buildingExports)
            let artifact = try buildExportBundle(
                id: set.id,
                label: set.name,
                kind: "set",
                slugs: set.skillSlugs,
                vaultRoot: vaultRoot,
                fallbackBySlug: fallbackSourceBySlug,
                exportRoot: exportRoot,
                includeIndividualSkillZips: true
            )
            exports.append(artifact)
            if let idx = currentSets.firstIndex(where: { $0.id == set.id }) {
                currentSets[idx].lastSyncedAt = syncedAt
                currentSets[idx].exportDir = artifact.folderPath
                currentSets[idx].exportZip = artifact.zipPath
                currentSets[idx].exportScript = artifact.scriptPath
            }
        }
        state.skillSets = currentSets

        var syncSettings = state.syncSettings ?? SyncSettings()
        syncSettings.canonicalVaultPath = PathUtils.toTilde(vaultRoot, home: home)
        syncSettings.lastSyncedAt = syncedAt
        state.syncSettings = syncSettings
        try store.saveState(state)

        // Step 4: Refresh scan & write VaultManifest
        reportProgress(.refreshingLibrary)
        let (updatedScan, fingerprints) = await scanner.scanMachineSkillsWithFingerprints(
            includeHomeRepositories: options.includeHomeRepositories
        )
        reportProgress(.writingManifest)
        let vaultSkills = updatedScan.skills.filter {
            let parent = (ShelfStore.resolveRealPath(PathUtils.expandTilde($0.realPath, home: home)) as NSString).deletingLastPathComponent
            return parent == vaultRoot || parent == rawVaultRoot
        }
        let manifestEntries = vaultSkills.map { s -> VaultManifestSkillEntry in
            let fp = fingerprints[s.realPath]
                ?? SkillScanner.computeDirectoryFingerprint(at: PathUtils.expandTilde(s.realPath, home: home))
            return VaultManifestSkillEntry(
                slug: s.slug,
                name: s.name,
                description: s.description,
                contentHash: fp.contentHash,
                fileCount: fp.fileCount,
                updatedAt: s.updatedAt
            )
        }.sorted { $0.slug < $1.slug }

        let manifest = VaultManifest(
            schemaVersion: 1,
            updatedAt: syncedAt,
            canonicalVaultPath: PathUtils.toTilde(vaultRoot, home: home),
            remoteOrigin: syncSettings.remoteOrigin,
            skills: manifestEntries,
            sets: state.skillSets ?? []
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: URL(fileURLWithPath: store.manifestFilePath))

        let report = SyncReport(
            syncedAt: syncedAt,
            vaultPath: PathUtils.toTilde(vaultRoot, home: home),
            consolidatedCount: consolidatedCount,
            backedUpPaths: backedUpPaths,
            linkedEntries: linkedEntries,
            disabledEntries: disabledEntries,
            exports: exports,
            manifestPath: PathUtils.toTilde(store.manifestFilePath, home: home),
            warnings: warnings
        )

        return ShelfSyncOutcome(
            report: report,
            result: updatedScan,
            state: state,
            fingerprintsByRealPath: fingerprints
        )
    }

    public func exportSingleSkillZip(skill: Skill) throws -> String {
        let home = store.userHome
        let src = PathUtils.expandTilde(skill.realPath, home: home)
        let destZip = "\(store.exportsRoot)/single/\(skill.slug).zip"
        try ZipArchiveWriter.writeZip(fromDirectory: src, to: destZip, prefixDirName: skill.slug)
        return destZip
    }

    public func exportSkillsPackInstaller(
        id: String,
        label: String,
        skills: [Skill],
        bucket: String = "packs"
    ) throws -> String {
        let home = store.userHome
        let safeId = Self.slugifySetId(id)
        let destPath = "\(store.exportsRoot)/\(bucket)/\(safeId)-installer.py"
        let dirs: [(slug: String, dirPath: String)] = skills.map {
            (slug: $0.slug, dirPath: PathUtils.expandTilde($0.realPath, home: home))
        }
        _ = try ZipArchiveWriter.writePackInstaller(
            id: safeId,
            label: label,
            skillDirs: dirs,
            to: destPath
        )
        return destPath
    }

    public func exportSlugsPackInstaller(
        id: String,
        label: String,
        slugs: [String],
        state: ShelfStateFile,
        scanResult: ScanResult,
        bucket: String = "sets"
    ) throws -> String {
        let fm = FileManager.default
        let home = store.userHome
        let vaultRoot = PathUtils.expandTilde(state.syncSettings?.canonicalVaultPath ?? "~/.agents/skills", home: home)
        var dirs: [(slug: String, dirPath: String)] = []

        for slug in slugs {
            let vaultCand = "\(vaultRoot)/\(slug)"
            if fm.fileExists(atPath: "\(vaultCand)/SKILL.md") {
                dirs.append((slug: slug, dirPath: vaultCand))
            } else if let found = scanResult.skills.first(where: { $0.slug == slug }) {
                let real = PathUtils.expandTilde(found.realPath, home: home)
                if fm.fileExists(atPath: "\(real)/SKILL.md") {
                    dirs.append((slug: slug, dirPath: real))
                }
            }
        }

        let safeId = Self.slugifySetId(id)
        let destPath = "\(store.exportsRoot)/\(bucket)/\(safeId)-installer.py"
        _ = try ZipArchiveWriter.writePackInstaller(
            id: safeId,
            label: label,
            skillDirs: dirs,
            to: destPath
        )
        return destPath
    }

    private func buildExportBundle(
        id: String,
        label: String,
        kind: String,
        slugs: [String],
        vaultRoot: String,
        fallbackBySlug: [String: String],
        exportRoot: String,
        includeIndividualSkillZips: Bool
    ) throws -> SyncExportArtifact {
        let fm = FileManager.default
        let home = store.userHome
        let bucket = kind == "set" ? "sets" : "targets"
        let folderPath = "\(exportRoot)/\(bucket)/\(id)"
        let zipPath = "\(exportRoot)/\(bucket)/\(id).zip"
        let scriptPath = "\(exportRoot)/\(bucket)/\(id)-installer.py"
        let individualZipsDir = includeIndividualSkillZips ? "\(exportRoot)/\(bucket)/\(id)-skills" : nil

        if fm.fileExists(atPath: folderPath) { try fm.removeItem(atPath: folderPath) }
        try fm.createDirectory(atPath: folderPath, withIntermediateDirectories: true)

        if let individualZipsDir {
            if fm.fileExists(atPath: individualZipsDir) { try fm.removeItem(atPath: individualZipsDir) }
            try fm.createDirectory(atPath: individualZipsDir, withIntermediateDirectories: true)
        }

        var copiedCount = 0
        var copiedSlugs: [String] = []
        for slug in slugs {
            let vaultCand = "\(vaultRoot)/\(slug)"
            let src = fm.fileExists(atPath: vaultCand) ? vaultCand : (fallbackBySlug[slug] ?? "")
            guard !src.isEmpty, fm.fileExists(atPath: src) else { continue }
            let destSkillDir = "\(folderPath)/\(slug)"
            try ShelfStore.copyDirectoryDereferencingSymlinks(from: src, to: destSkillDir)
            copiedCount += 1
            copiedSlugs.append(slug)

            if let individualZipsDir {
                try ZipArchiveWriter.writeZip(
                    fromDirectory: destSkillDir,
                    to: "\(individualZipsDir)/\(slug).zip",
                    prefixDirName: slug
                )
            }
        }

        let (archiveData, fileCount) = ZipArchiveWriter.buildZipData(
            fromSources: [(dirPath: folderPath, prefixDirName: nil)]
        )
        try ZipArchiveWriter.writeDataAtomically(archiveData, to: zipPath)

        let installerScript = ZipArchiveWriter.renderPackInstallerScript(
            id: id,
            label: label,
            slugs: copiedSlugs,
            fileCount: fileCount,
            zipData: archiveData
        )
        try ZipArchiveWriter.writeDataAtomically(Data(installerScript.utf8), to: scriptPath)

        return SyncExportArtifact(
            id: id,
            label: label,
            kind: kind,
            skillCount: copiedCount,
            folderPath: PathUtils.toTilde(folderPath, home: home),
            zipPath: PathUtils.toTilde(zipPath, home: home),
            scriptPath: PathUtils.toTilde(scriptPath, home: home),
            individualZipsDir: individualZipsDir.map { PathUtils.toTilde($0, home: home) }
        )
    }

    private func backupSkillDirectory(slug: String, label: String, dir: String) throws -> String {
        let stamp = PathUtils.isoTimestamp().replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ".", with: "-")
        let dest = "\(store.backupsDir(for: slug))/\(stamp)-\(label)"
        try ShelfStore.copyDirectoryDereferencingSymlinks(from: dir, to: dest)
        return dest
    }

    private func isReplaceableGlobalHarnessDir(_ candidatePath: String, state: ShelfStateFile) -> (replaceable: Bool, label: String) {
        if candidatePath.contains("/builtin/skills/") || candidatePath.contains("/plugins/") || candidatePath.contains("/superpowers/skills/") {
            return (false, "plugin")
        }
        let home = store.userHome
        var parents: [(dir: String, label: String)] = [
            ("\(home)/.claude/skills", "claude"),
            ("\(home)/.codex/skills", "codex"),
            ("\(home)/.cursor/skills", "cursor"),
            ("\(home)/.grok/skills", "grok"),
            ("\(home)/.config/muse/skills", "muse"),
            ("\(home)/.muse/skills", "muse"),
            ("\(home)/.openclaw/skills", "openclaw"),
            ("\(home)/.kiro/skills", "kiro"),
            ("\(home)/.gemini/skills", "gemini"),
            ("\(home)/.gemini/config/skills", "gemini"),
            ("\(home)/.copilot/skills", "copilot"),
            ("\(home)/.hermes/skills", "hermes"),
            ("\(home)/.config/opencode/skills", "opencode"),
            ("\(home)/.codeium/windsurf/skills", "windsurf"),
            ("\(home)/.continue/skills", "continue"),
            ("\(home)/.aider-desk/skills", "aider")
        ]
        for ch in state.customHarnesses ?? [] where !HarnessCatalog.cloudExportHarnessKeys.contains(ch.key) && ch.deliveryKind != .cloudExport {
            parents.append((PathUtils.expandTilde(ch.globalPath, home: home), ch.key))
        }

        let parentDir = (candidatePath as NSString).deletingLastPathComponent
        let parentReal = ShelfStore.resolveRealPath(parentDir)
        for entry in parents {
            let entryReal = ShelfStore.resolveRealPath(entry.dir)
            if parentDir == entry.dir || parentReal == entryReal {
                return (true, entry.label)
            }
        }
        return (false, "external")
    }
}
