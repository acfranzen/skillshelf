import Foundation
import AppKit

public struct ToggleSkillResult: Sendable {
    public var success: Bool
    public var error: String?
    public var appChanges: [String: [SkillAppEntry]]

    public init(success: Bool, error: String? = nil, appChanges: [String: [SkillAppEntry]] = [:]) {
        self.success = success
        self.error = error
        self.appChanges = appChanges
    }
}

public struct ShelfStore: Sendable {
    public let userHome: String
    public let skillemetryBase: String

    public init(userHome: String? = nil, skillemetryHome: String? = nil) {
        let rawHome = PathUtils.homeDirectory(override: userHome)
        let resolvedUserHome = FileManager.default.fileExists(atPath: rawHome)
            ? Self.resolveRealPath(rawHome)
            : rawHome
        self.userHome = resolvedUserHome
        if let skillemetryHome, !skillemetryHome.isEmpty {
            self.skillemetryBase = PathUtils.expandTilde(skillemetryHome, home: resolvedUserHome)
        } else if let env = ProcessInfo.processInfo.environment["SKILLEMETRY_HOME"], !env.isEmpty {
            self.skillemetryBase = PathUtils.expandTilde(env, home: resolvedUserHome)
        } else {
            self.skillemetryBase = (resolvedUserHome as NSString).appendingPathComponent(".skillemetry")
        }
    }

    public var shelfHome: String {
        (skillemetryBase as NSString).appendingPathComponent("shelf")
    }

    public var exportsRoot: String {
        (skillemetryBase as NSString).appendingPathComponent("exports")
    }

    public var stateFilePath: String {
        (shelfHome as NSString).appendingPathComponent("state.json")
    }

    public var indexCachePath: String {
        (shelfHome as NSString).appendingPathComponent("index.json")
    }

    public var manifestFilePath: String {
        (shelfHome as NSString).appendingPathComponent("manifest.json")
    }

    public var versionsIndexPath: String {
        (shelfHome as NSString).appendingPathComponent("versions.json")
    }

    public var vaultStatePath: String {
        (shelfHome as NSString).appendingPathComponent("vault.json")
    }

    public var vaultCredentialsPath: String {
        (skillemetryBase as NSString).appendingPathComponent("vault-credentials.json")
    }

    public var usageDatabasePath: String {
        (skillemetryBase as NSString).appendingPathComponent("usage.sqlite")
    }

    public func versionsDir(for slug: String) -> String {
        ((shelfHome as NSString).appendingPathComponent("versions") as NSString).appendingPathComponent(slug)
    }

    public func quarantineDir(for app: String) -> String {
        ((shelfHome as NSString).appendingPathComponent("disabled") as NSString).appendingPathComponent(app)
    }

    public func backupsDir(for slug: String) -> String {
        ((shelfHome as NSString).appendingPathComponent("backups") as NSString).appendingPathComponent(slug)
    }

    public func ensureDirs() throws {
        try FileManager.default.createDirectory(atPath: shelfHome, withIntermediateDirectories: true)
    }

    public func loadState() -> ShelfStateFile {
        let fm = FileManager.default
        guard fm.fileExists(atPath: stateFilePath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: stateFilePath)),
              var decoded = try? JSONDecoder().decode(ShelfStateFile.self, from: data)
        else {
            return ShelfStateFile()
        }
        if decoded.syncSettings == nil {
            decoded.syncSettings = SyncSettings()
        }
        if let rawHarnesses = decoded.customHarnesses {
            var deduped: [CustomHarness] = []
            var seen = Set<String>()
            for ch in rawHarnesses.reversed() {
                if !seen.contains(ch.key) {
                    seen.insert(ch.key)
                    deduped.append(ch)
                }
            }
            decoded.customHarnesses = deduped.reversed()
        } else {
            decoded.customHarnesses = []
        }
        if decoded.dismissedIssues == nil { decoded.dismissedIssues = [] }
        if decoded.skillSets == nil { decoded.skillSets = [] }
        if decoded.cloudTargetSkills == nil { decoded.cloudTargetSkills = [:] }
        return decoded
    }

    public func saveState(_ state: ShelfStateFile) throws {
        try ensureDirs()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(state)
        try atomicWrite(data: data, to: stateFilePath)
    }

    public func loadCachedScan() -> ScanResult? {
        guard FileManager.default.fileExists(atPath: indexCachePath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: indexCachePath))
        else { return nil }
        return try? JSONDecoder().decode(ScanResult.self, from: data)
    }

    public func saveCachedScan(_ result: ScanResult) throws {
        try ensureDirs()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        let data = try encoder.encode(result)
        try atomicWrite(data: data, to: indexCachePath)
    }

    private func atomicWrite(data: Data, to targetPath: String) throws {
        let fm = FileManager.default
        let dir = (targetPath as NSString).deletingLastPathComponent
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let tmpPath = "\(targetPath).tmp.\(UUID().uuidString)"
        try data.write(to: URL(fileURLWithPath: tmpPath))
        if fm.fileExists(atPath: targetPath) {
            _ = try fm.replaceItemAt(URL(fileURLWithPath: targetPath), withItemAt: URL(fileURLWithPath: tmpPath))
        } else {
            try fm.moveItem(atPath: tmpPath, toPath: targetPath)
        }
    }

    @MainActor
    public func revealInFinder(_ path: String) {
        let resolved = PathUtils.expandTilde(path, home: userHome)
        let url = URL(fileURLWithPath: resolved)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let parent = url.deletingLastPathComponent()
            NSWorkspace.shared.open(parent)
        }
    }

    @MainActor
    public func openInDefaultEditor(_ path: String) {
        let resolved = PathUtils.expandTilde(path, home: userHome)
        var isDir: ObjCBool = false
        var targetURL = URL(fileURLWithPath: resolved)
        if FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir), isDir.boolValue {
            let skillMd = (resolved as NSString).appendingPathComponent("SKILL.md")
            if FileManager.default.fileExists(atPath: skillMd) {
                targetURL = URL(fileURLWithPath: skillMd)
            }
        }
        NSWorkspace.shared.open(targetURL)
    }

    public func syncSkillToClaudeDesktop(skill: Skill, enable: Bool) -> Bool {
        syncClaudeDesktopSkill(skill: skill, enable: enable) != nil
    }

    private func syncClaudeDesktopSkill(skill: Skill, enable: Bool) -> String? {
        let fm = FileManager.default
        let sessionsRoot = "\(userHome)/Library/Application Support/Claude/local-agent-mode-sessions/skills-plugin"
        guard fm.fileExists(atPath: sessionsRoot),
              let orgs = try? fm.contentsOfDirectory(atPath: sessionsRoot)
        else { return nil }

        var updatedPath: String?
        for org in orgs where !org.hasPrefix(".") {
            let orgPath = (sessionsRoot as NSString).appendingPathComponent(org)
            guard let users = try? fm.contentsOfDirectory(atPath: orgPath) else { continue }
            for user in users where !user.hasPrefix(".") {
                let userPath = (orgPath as NSString).appendingPathComponent(user)
                let manifestPath = (userPath as NSString).appendingPathComponent("manifest.json")
                let skillsDir = (userPath as NSString).appendingPathComponent("skills")
                guard fm.fileExists(atPath: manifestPath),
                      let rawData = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)),
                      var jsonObj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any]
                else { continue }

                var manifestSkills = (jsonObj["skills"] as? [[String: Any]]) ?? []
                let destSkillDir = (skillsDir as NSString).appendingPathComponent(skill.slug)

                do {
                    if enable {
                        try fm.createDirectory(atPath: skillsDir, withIntermediateDirectories: true)
                        if fm.fileExists(atPath: destSkillDir) {
                            try fm.removeItem(atPath: destSkillDir)
                        }
                        let sourcePath = PathUtils.expandTilde(skill.realPath, home: userHome)
                        try Self.copyDirectoryDereferencingSymlinks(from: sourcePath, to: destSkillDir)
                        manifestSkills.removeAll { ($0["skillId"] as? String) == skill.slug }
                        manifestSkills.append([
                            "skillId": skill.slug,
                            "name": skill.name,
                            "description": skill.description.isEmpty ? "Custom agent skill." : skill.description,
                            "creatorType": "user",
                            "updatedAt": PathUtils.isoTimestamp(),
                            "enabled": true
                        ])
                    } else {
                        if fm.fileExists(atPath: destSkillDir) {
                            try fm.removeItem(atPath: destSkillDir)
                        }
                        manifestSkills.removeAll { ($0["skillId"] as? String) == skill.slug }
                    }

                    jsonObj["skills"] = manifestSkills
                    jsonObj["lastUpdated"] = Int(Date().timeIntervalSince1970 * 1000)
                    let outData = try JSONSerialization.data(withJSONObject: jsonObj, options: [.prettyPrinted, .sortedKeys])
                    try atomicWrite(data: outData, to: manifestPath)
                    if updatedPath == nil { updatedPath = destSkillDir }
                } catch {
                    continue
                }
            }
        }
        return updatedPath
    }

    public func toggleSkillApp(
        skillId: String,
        app: String,
        enabled: Bool,
        scanResult: ScanResult
    ) -> ToggleSkillResult {
        guard let targetSkill = scanResult.skills.first(where: { $0.id == skillId }) else {
            return ToggleSkillResult(success: false, error: "Skill not found in current scan.")
        }
        return toggleSkillApp(skill: targetSkill, app: app, enabled: enabled, scanResult: scanResult)
    }

    public func toggleSkillApp(skill targetSkill: Skill, app rawApp: String, enabled: Bool, scanResult: ScanResult) -> ToggleSkillResult {
        let app = (rawApp == "claude-desktop" || rawApp == "claude-code") ? "claude" : rawApp
        func matchesDisabledApp(_ recordApp: String) -> Bool {
            recordApp == app || (app == "claude" && recordApp == "claude-desktop")
        }
        let skillId = targetSkill.id
        let appEntry = targetSkill.apps.first { $0.app == app }
        func confirmed(path: String, kind: SkillAppKind) -> ToggleSkillResult {
            let entry = SkillAppEntry(app: app, path: PathUtils.toTilde(path, home: userHome), kind: kind, enabled: enabled)
            return ToggleSkillResult(success: true, appChanges: [skillId: [entry]])
        }

        var state = loadState()
        let fm = FileManager.default
        let now = PathUtils.isoTimestamp()

        let isCloudExport = HarnessCatalog.cloudExportHarnessKeys.contains(app)
            || (state.customHarnesses ?? []).contains(where: { $0.key == app && $0.deliveryKind == .cloudExport })
        if isCloudExport {
            let targetExportDir = "\(exportsRoot)/targets/\(app)"
            let destSkillDir = "\(targetExportDir)/\(targetSkill.slug)"
            var cloudMap = state.cloudTargetSkills ?? [:]
            var currentSlugs = Set(cloudMap[app] ?? [])

            do {
                if enabled {
                    try fm.createDirectory(atPath: targetExportDir, withIntermediateDirectories: true)
                    if fm.fileExists(atPath: destSkillDir) {
                        try fm.removeItem(atPath: destSkillDir)
                    }
                    let src = PathUtils.expandTilde(targetSkill.realPath, home: userHome)
                    try Self.copyDirectoryDereferencingSymlinks(from: src, to: destSkillDir)
                    currentSlugs.insert(targetSkill.slug)
                    state.disabledSkills.removeAll { $0.skillId == skillId && matchesDisabledApp($0.app) }
                } else {
                    if fm.fileExists(atPath: destSkillDir) {
                        try fm.removeItem(atPath: destSkillDir)
                    }
                    currentSlugs.remove(targetSkill.slug)
                    state.disabledSkills.removeAll { $0.skillId == skillId && matchesDisabledApp($0.app) }
                    state.disabledSkills.append(
                        DisabledSkillRecord(
                            skillId: skillId,
                            app: app,
                            slug: targetSkill.slug,
                            originalPath: PathUtils.toTilde(destSkillDir, home: userHome),
                            quarantinePath: "",
                            isSymlink: false,
                            disabledAt: now
                        )
                    )
                }
                cloudMap[app] = currentSlugs.sorted()
                state.cloudTargetSkills = cloudMap
                try saveState(state)
                return confirmed(path: destSkillDir, kind: .copy)
            } catch {
                return ToggleSkillResult(success: false, error: error.localizedDescription)
            }
        }

        if !enabled {
            guard let appEntry else {
                return ToggleSkillResult(success: false, error: "Skill is not installed in \(HarnessCatalog.appLabel(for: app)).")
            }
            let fullAppPath = PathUtils.expandTilde(appEntry.path, home: userHome)
            let isLink = Self.isSymbolicLink(atPath: fullAppPath)

            // Cloud-synced Claude Desktop Cowork/Chat cache (rpm/) is owned by claude.ai;
            // never delete its cache folder — record its actual Cowork path so re-enabling
            // restores Cowork-only state without installing a ~/.claude/skills Code symlink.
            if app == "claude" && fullAppPath.contains("/Library/Application Support/Claude/") {
                state.disabledSkills.removeAll { $0.skillId == skillId && matchesDisabledApp($0.app) }
                state.disabledSkills.append(
                    DisabledSkillRecord(
                        skillId: skillId,
                        app: app,
                        slug: targetSkill.slug,
                        originalPath: appEntry.path,
                        quarantinePath: "",
                        isSymlink: false,
                        symlinkTarget: nil,
                        disabledAt: now
                    )
                )
                do {
                    try saveState(state)
                    return confirmed(path: fullAppPath, kind: .copy)
                } catch {
                    return ToggleSkillResult(success: false, error: error.localizedDescription)
                }
            }

            if !isLink && !fm.fileExists(atPath: fullAppPath) {
                // Keep the original link target or quarantine path on a repeated disable.
                if let prior = state.disabledSkills.first(where: { $0.skillId == skillId && $0.app == app }) {
                    return confirmed(path: prior.originalPath, kind: prior.isSymlink ? .link : .copy)
                }
                // Virtual shared skill entry (e.g. ~/.agents/skills auto-loaded by Codex/Cursor/Gemini)
                state.disabledSkills.removeAll { $0.skillId == skillId && $0.app == app }
                state.disabledSkills.append(
                    DisabledSkillRecord(
                        skillId: skillId,
                        app: app,
                        slug: targetSkill.slug,
                        originalPath: appEntry.path,
                        quarantinePath: "",
                        isSymlink: true,
                        symlinkTarget: targetSkill.realPath,
                        disabledAt: now
                    )
                )
                do {
                    try saveState(state)
                    return confirmed(path: fullAppPath, kind: .link)
                } catch {
                    return ToggleSkillResult(success: false, error: error.localizedDescription)
                }
            }

            do {
                if isLink {
                    let symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: fullAppPath)
                    try fm.removeItem(atPath: fullAppPath)
                    state.disabledSkills.removeAll { $0.skillId == skillId && matchesDisabledApp($0.app) }
                    state.disabledSkills.append(
                        DisabledSkillRecord(
                            skillId: skillId,
                            app: app,
                            slug: targetSkill.slug,
                            originalPath: appEntry.path,
                            quarantinePath: "",
                            isSymlink: true,
                            symlinkTarget: symlinkTarget,
                            disabledAt: now
                        )
                    )
                } else {
                    let isSharedStore = targetSkill.store.key == "shared" ||
                        fullAppPath.contains("/.agents/skills/") ||
                        fullAppPath.contains("/.config/agents/skills/")

                    if isSharedStore && !fm.fileExists(atPath: fullAppPath) {
                        state.disabledSkills.removeAll { $0.skillId == skillId && matchesDisabledApp($0.app) }
                        state.disabledSkills.append(
                            DisabledSkillRecord(
                                skillId: skillId,
                                app: app,
                                slug: targetSkill.slug,
                                originalPath: appEntry.path,
                                quarantinePath: "",
                                isSymlink: true,
                                symlinkTarget: targetSkill.realPath,
                                disabledAt: now
                            )
                        )
                    } else {
                        if targetSkill.store.category == .project
                            || VaultClient.isProtectedNonOverwritePath(fullAppPath, home: userHome)
                        {
                            return ToggleSkillResult(
                                success: false,
                                error: "Cannot move a project repo or built-in skill folder into quarantine."
                            )
                        }
                        let qDir = quarantineDir(for: app)
                        try fm.createDirectory(atPath: qDir, withIntermediateDirectories: true)
                        let qPath = (qDir as NSString).appendingPathComponent(targetSkill.slug)
                        if fm.fileExists(atPath: qPath) || Self.isSymbolicLink(atPath: qPath) {
                            try fm.removeItem(atPath: qPath)
                        }
                        try fm.moveItem(atPath: fullAppPath, toPath: qPath)
                        state.disabledSkills.removeAll { $0.skillId == skillId && matchesDisabledApp($0.app) }
                        state.disabledSkills.append(
                            DisabledSkillRecord(
                                skillId: skillId,
                                app: app,
                                slug: targetSkill.slug,
                                originalPath: appEntry.path,
                                quarantinePath: PathUtils.toTilde(qPath, home: userHome),
                                isSymlink: false,
                                disabledAt: now
                            )
                        )
                    }
                }
                try saveState(state)
                return confirmed(path: fullAppPath, kind: isLink ? .link : .copy)
            } catch {
                return ToggleSkillResult(success: false, error: error.localizedDescription)
            }
        }

        // ENABLE IN APP
        let matchingDisabledRecord = state.disabledSkills.first(where: { $0.skillId == skillId && $0.app == app })
            ?? (app == "claude" ? state.disabledSkills.first(where: { $0.skillId == skillId && $0.app == "claude-desktop" }) : nil)
        if let disabledRecord = matchingDisabledRecord {
            let originalFullPath = PathUtils.expandTilde(disabledRecord.originalPath, home: userHome)
            let isClaudeCoworkOnlyRecord = app == "claude"
                && originalFullPath.contains("/Library/Application Support/Claude/")
                && !disabledRecord.isSymlink
                && disabledRecord.quarantinePath.isEmpty

            if isClaudeCoworkOnlyRecord {
                state.disabledSkills.removeAll { $0.skillId == skillId && ($0.app == "claude" || $0.app == "claude-desktop") }
                do {
                    try saveState(state)
                    if fm.fileExists(atPath: originalFullPath) {
                        return confirmed(path: originalFullPath, kind: .copy)
                    }
                    // Legacy pre-migration Desktop path no longer exists on disk; fall through to standard link creation.
                } catch {
                    return ToggleSkillResult(success: false, error: error.localizedDescription)
                }
            } else {
                let parentDir = (originalFullPath as NSString).deletingLastPathComponent
                do {
                    try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
                    if disabledRecord.isSymlink, let target = disabledRecord.symlinkTarget, !target.isEmpty {
                        let expandedTarget = PathUtils.expandTilde(target, home: userHome)
                        let destinationPath = expandedTarget.hasPrefix("/")
                            ? expandedTarget
                            : (parentDir as NSString).appendingPathComponent(expandedTarget)
                        guard fm.fileExists(atPath: destinationPath) else {
                            return ToggleSkillResult(success: false, error: "Source skill folder is missing on disk. Repair or remove the broken shortcut instead.")
                        }
                        if fm.fileExists(atPath: originalFullPath) || Self.isSymbolicLink(atPath: originalFullPath) {
                            try fm.removeItem(atPath: originalFullPath)
                        }
                        try fm.createSymbolicLink(atPath: originalFullPath, withDestinationPath: expandedTarget)
                    } else if !disabledRecord.quarantinePath.isEmpty {
                        let fullQuarantine = PathUtils.expandTilde(disabledRecord.quarantinePath, home: userHome)
                        if fm.fileExists(atPath: fullQuarantine) {
                            if fm.fileExists(atPath: originalFullPath) || Self.isSymbolicLink(atPath: originalFullPath) {
                                try fm.removeItem(atPath: originalFullPath)
                            }
                            try fm.moveItem(atPath: fullQuarantine, toPath: originalFullPath)
                        }
                    }
                    guard fm.fileExists(atPath: originalFullPath) else {
                        return ToggleSkillResult(success: false, error: "The disabled skill folder is missing on disk.")
                    }
                    state.disabledSkills.removeAll { $0.skillId == skillId && ($0.app == app || (app == "claude" && $0.app == "claude-desktop")) }
                    try saveState(state)
                    return confirmed(path: originalFullPath, kind: disabledRecord.isSymlink ? .link : .copy)
                } catch {
                    return ToggleSkillResult(success: false, error: error.localizedDescription)
                }
            }
        }

        // Create new symlink into harness global skills folder
        let matchingApp = scanResult.apps.first { $0.key == app }
        let knownApp = HarnessCatalog.knownApps(home: userHome).first { $0.key == app }
        let appGlobalFolder: String
        if let matchingApp {
            appGlobalFolder = PathUtils.expandTilde(matchingApp.path, home: userHome)
        } else if let knownApp {
            appGlobalFolder = knownApp.globalPath
        } else {
            appGlobalFolder = "\(userHome)/.\(app)/skills"
        }

        do {
            let realTarget = PathUtils.expandTilde(targetSkill.realPath, home: userHome)
            guard fm.fileExists(atPath: realTarget) else {
                return ToggleSkillResult(
                    success: false,
                    error: "Source skill folder is missing on disk. Repair or remove the broken shortcut instead."
                )
            }
            try fm.createDirectory(atPath: appGlobalFolder, withIntermediateDirectories: true)
            let targetLinkPath = (appGlobalFolder as NSString).appendingPathComponent(targetSkill.slug)
            if Self.isSymbolicLink(atPath: targetLinkPath) {
                try fm.removeItem(atPath: targetLinkPath)
            }
            try fm.createSymbolicLink(atPath: targetLinkPath, withDestinationPath: realTarget)
            return confirmed(path: targetLinkPath, kind: .link)
        } catch {
            return ToggleSkillResult(success: false, error: error.localizedDescription)
        }
    }

    public func toggleSkillMaster(
        skill: Skill,
        enabled: Bool,
        scanResult: ScanResult
    ) -> ToggleSkillResult {
        let targets: [String]
        if skill.apps.isEmpty {
            guard enabled else { return ToggleSkillResult(success: true) }
            let installed = scanResult.apps.filter { $0.exists && $0.deliveryKind == .localDir }.map(\.key)
            targets = installed.isEmpty ? ["claude"] : installed
        } else {
            targets = skill.apps.filter { enabled || $0.enabled }.map(\.app)
        }

        var lastError: String?
        var appChanges: [SkillAppEntry] = []
        for app in targets {
            let result = toggleSkillApp(skill: skill, app: app, enabled: enabled, scanResult: scanResult)
            appChanges.append(contentsOf: result.appChanges[skill.id] ?? [])
            if !result.success {
                lastError = result.error ?? "Could not update \(skill.name)."
            }
        }
        return ToggleSkillResult(success: lastError == nil, error: lastError, appChanges: [skill.id: appChanges])
    }

    public func togglePack(
        pack: ShelfPack,
        enabled: Bool,
        scanResult: ScanResult
    ) -> ToggleSkillResult {
        var lastError: String?
        var appChanges: [String: [SkillAppEntry]] = [:]
        for skill in pack.skills {
            let res = toggleSkillMaster(skill: skill, enabled: enabled, scanResult: scanResult)
            appChanges.merge(res.appChanges) { existing, updated in existing + updated }
            if !res.success {
                lastError = res.error
            }
        }
        return ToggleSkillResult(success: lastError == nil, error: lastError, appChanges: appChanges)
    }

    public func upsertCustomHarness(
        key: String,
        label: String,
        globalPath: String,
        deliveryKind: HarnessDeliveryKind = .localDir,
        createFolder: Bool = true
    ) throws -> CustomHarness {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPath = globalPath.trimmingCharacters(in: .whitespacesAndNewlines)

        if createFolder && deliveryKind == .localDir {
            let expanded = PathUtils.expandTilde(cleanPath, home: userHome)
            try FileManager.default.createDirectory(atPath: expanded, withIntermediateDirectories: true)
        }

        var state = loadState()
        var harnesses = state.customHarnesses ?? []
        let entry = CustomHarness(
            key: cleanKey.isEmpty ? "custom-harness" : cleanKey,
            label: cleanLabel.isEmpty ? "Custom Harness" : cleanLabel,
            globalPath: cleanPath,
            enabled: true,
            deliveryKind: deliveryKind
        )
        if let idx = harnesses.firstIndex(where: { $0.key == entry.key }) {
            harnesses[idx] = entry
        } else {
            harnesses.append(entry)
        }
        state.customHarnesses = harnesses
        try saveState(state)
        return entry
    }

    public func removeCustomHarness(key: String) throws {
        var state = loadState()
        state.customHarnesses = (state.customHarnesses ?? []).filter { $0.key != key }
        try saveState(state)
    }

    public func addWatchFolder(_ folder: String) throws {
        let tilde = PathUtils.toTilde(PathUtils.expandTilde(folder.trimmingCharacters(in: .whitespacesAndNewlines), home: userHome), home: userHome)
        guard !tilde.isEmpty else { return }
        var state = loadState()
        if !state.customWatchFolders.contains(tilde) {
            state.customWatchFolders.append(tilde)
            try saveState(state)
        }
    }

    public func removeWatchFolder(_ folder: String) throws {
        let tilde = PathUtils.toTilde(PathUtils.expandTilde(folder, home: userHome), home: userHome)
        var state = loadState()
        state.customWatchFolders.removeAll { $0 == folder || $0 == tilde }
        try saveState(state)
    }

    public static func isSymbolicLink(atPath path: String) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let type = attrs[.type] as? FileAttributeType
        else { return false }
        return type == .typeSymbolicLink
    }

    public static func resolveRealPath(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    public static func copyDirectoryDereferencingSymlinks(
        from sourceDir: String,
        to destDir: String,
        visited: Set<String> = [],
        depth: Int = 0
    ) throws {
        guard depth <= 8 else { return }
        let fm = FileManager.default
        let realSource = resolveRealPath(sourceDir)
        var nextVisited = visited
        guard !nextVisited.contains(realSource) else { return }
        nextVisited.insert(realSource)

        try fm.createDirectory(atPath: destDir, withIntermediateDirectories: true)
        let entries = try fm.contentsOfDirectory(atPath: sourceDir)
        for name in entries {
            if HarnessCatalog.isAlwaysIgnoredEntry(name) { continue }
            let srcItem = (sourceDir as NSString).appendingPathComponent(name)
            let dstItem = (destDir as NSString).appendingPathComponent(name)
            let resolvedSrc = resolveRealPath(srcItem)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolvedSrc, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if HarnessCatalog.isIgnoredDir(name) { continue }
                try copyDirectoryDereferencingSymlinks(from: resolvedSrc, to: dstItem, visited: nextVisited, depth: depth + 1)
            } else {
                try fm.copyItem(atPath: resolvedSrc, toPath: dstItem)
            }
        }
    }

    /// Replaces the contents of `destinationDir` with items from `tempStage` in place
    /// (so existing symlinks pointing to `destinationDir` remain valid), preserving any `.git`
    /// directory/file, removing any broken symlink at `destinationDir`, and rolling back
    /// atomically if copying any staged item fails.
    public static func replaceDirectoryContentsAtomically(
        at destinationDir: String,
        withStagedDirectory tempStage: String
    ) throws {
        let fm = FileManager.default
        if isSymbolicLink(atPath: destinationDir) && !fm.fileExists(atPath: destinationDir) {
            try fm.removeItem(atPath: destinationDir)
        }
        try fm.createDirectory(atPath: destinationDir, withIntermediateDirectories: true)

        let realDest = resolveRealPath(destinationDir)
        let rollbackParent = (realDest as NSString).deletingLastPathComponent
        let rollbackDir = (rollbackParent as NSString)
            .appendingPathComponent(".skillshelf-rollback-\(UUID().uuidString)")
        try fm.createDirectory(atPath: rollbackDir, withIntermediateDirectories: true)

        var movedToRollback: [String] = []
        var placedNewItems: [String] = []

        do {
            let existingItems = try fm.contentsOfDirectory(atPath: destinationDir)
            for item in existingItems where item != ".git" {
                let src = (destinationDir as NSString).appendingPathComponent(item)
                let dst = (rollbackDir as NSString).appendingPathComponent(item)
                try fm.moveItem(atPath: src, toPath: dst)
                movedToRollback.append(item)
            }

            let stagedItems = try fm.contentsOfDirectory(atPath: tempStage)
            for item in stagedItems where item != ".git" {
                let src = (tempStage as NSString).appendingPathComponent(item)
                let dst = (destinationDir as NSString).appendingPathComponent(item)
                try fm.copyItem(atPath: src, toPath: dst)
                placedNewItems.append(item)
            }
        } catch {
            // Roll back any partially placed items and restore original directory contents
            for item in placedNewItems {
                try? fm.removeItem(atPath: (destinationDir as NSString).appendingPathComponent(item))
            }
            for item in movedToRollback {
                let backupSrc = (rollbackDir as NSString).appendingPathComponent(item)
                let origDst = (destinationDir as NSString).appendingPathComponent(item)
                if fm.fileExists(atPath: origDst) || isSymbolicLink(atPath: origDst) {
                    try? fm.removeItem(atPath: origDst)
                }
                try? fm.moveItem(atPath: backupSrc, toPath: origDst)
            }
            try? fm.removeItem(atPath: rollbackDir)
            throw error
        }

        try? fm.removeItem(atPath: rollbackDir)
    }
}
