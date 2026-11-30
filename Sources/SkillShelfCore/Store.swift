import Foundation
import AppKit

public struct ToggleSkillResult: Sendable {
    public var success: Bool
    public var error: String?

    public init(success: Bool, error: String? = nil) {
        self.success = success
        self.error = error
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
        let fm = FileManager.default
        let sessionsRoot = "\(userHome)/Library/Application Support/Claude/local-agent-mode-sessions/skills-plugin"
        guard fm.fileExists(atPath: sessionsRoot),
              let orgs = try? fm.contentsOfDirectory(atPath: sessionsRoot)
        else { return false }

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
                } catch {
                    continue
                }
            }
        }
        return true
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

        if app == "claude-desktop" {
            let ok = syncSkillToClaudeDesktop(skill: targetSkill, enable: enabled)
            return ToggleSkillResult(success: ok, error: ok ? nil : "Claude Desktop skills folder was not found.")
        }

        var state = loadState()
        let fm = FileManager.default
        let now = PathUtils.isoTimestamp()

        if HarnessCatalog.cloudExportHarnessKeys.contains(app) {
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
                    state.disabledSkills.removeAll { $0.skillId == skillId && $0.app == app }
                } else {
                    if fm.fileExists(atPath: destSkillDir) {
                        try fm.removeItem(atPath: destSkillDir)
                    }
                    currentSlugs.remove(targetSkill.slug)
                    state.disabledSkills.removeAll { $0.skillId == skillId && $0.app == app }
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
                return ToggleSkillResult(success: true)
            } catch {
                return ToggleSkillResult(success: false, error: error.localizedDescription)
            }
        }

        let appEntry = targetSkill.apps.first { $0.app == app }

        if !enabled {
            guard let appEntry else {
                return ToggleSkillResult(success: false, error: "Skill is not installed in \(HarnessCatalog.appLabel(for: app)).")
            }
            let fullAppPath = PathUtils.expandTilde(appEntry.path, home: userHome)
            let isLink = Self.isSymbolicLink(atPath: fullAppPath)

            if !isLink && !fm.fileExists(atPath: fullAppPath) {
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
                try? saveState(state)
                return ToggleSkillResult(success: true)
            }

            do {
                if isLink {
                    let symlinkTarget = try? fm.destinationOfSymbolicLink(atPath: fullAppPath)
                    try fm.removeItem(atPath: fullAppPath)
                    state.disabledSkills.removeAll { $0.skillId == skillId && $0.app == app }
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
                    } else {
                        let qDir = quarantineDir(for: app)
                        try fm.createDirectory(atPath: qDir, withIntermediateDirectories: true)
                        let qPath = (qDir as NSString).appendingPathComponent(targetSkill.slug)
                        if fm.fileExists(atPath: qPath) || Self.isSymbolicLink(atPath: qPath) {
                            try fm.removeItem(atPath: qPath)
                        }
                        try fm.moveItem(atPath: fullAppPath, toPath: qPath)
                        state.disabledSkills.removeAll { $0.skillId == skillId && $0.app == app }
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
                return ToggleSkillResult(success: true)
            } catch {
                return ToggleSkillResult(success: false, error: error.localizedDescription)
            }
        }

        // ENABLE IN APP
        if let disabledRecord = state.disabledSkills.first(where: { $0.skillId == skillId && $0.app == app }) {
            let originalFullPath = PathUtils.expandTilde(disabledRecord.originalPath, home: userHome)
            let parentDir = (originalFullPath as NSString).deletingLastPathComponent
            do {
                try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
                if disabledRecord.isSymlink, let target = disabledRecord.symlinkTarget, !target.isEmpty {
                    let expandedTarget = PathUtils.expandTilde(target, home: userHome)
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
                state.disabledSkills.removeAll { $0.skillId == skillId && $0.app == app }
                try saveState(state)
                return ToggleSkillResult(success: true)
            } catch {
                return ToggleSkillResult(success: false, error: error.localizedDescription)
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
            return ToggleSkillResult(success: true)
        } catch {
            return ToggleSkillResult(success: false, error: error.localizedDescription)
        }
    }

    public func toggleSkillMaster(
        skill: Skill,
        enabled: Bool,
        scanResult: ScanResult
    ) -> ToggleSkillResult {
        if skill.apps.isEmpty {
            if enabled {
                // Enable across installed primary local harnesses
                let targets = scanResult.apps.filter { $0.exists && $0.deliveryKind == .localDir }
                if targets.isEmpty {
                    return toggleSkillApp(skillId: skill.id, app: "claude", enabled: true, scanResult: scanResult)
                }
                for app in targets {
                    _ = toggleSkillApp(skillId: skill.id, app: app.key, enabled: true, scanResult: scanResult)
                }
            }
            return ToggleSkillResult(success: true)
        }

        var lastError: String?
        for entry in skill.apps {
            if enabled || entry.enabled {
                let res = toggleSkillApp(skillId: skill.id, app: entry.app, enabled: enabled, scanResult: scanResult)
                if !res.success {
                    lastError = res.error
                }
            }
        }
        return ToggleSkillResult(success: lastError == nil, error: lastError)
    }

    public func togglePack(
        pack: ShelfPack,
        enabled: Bool,
        scanResult: ScanResult
    ) -> ToggleSkillResult {
        var lastError: String?
        for skill in pack.skills {
            let res = toggleSkillMaster(skill: skill, enabled: enabled, scanResult: scanResult)
            if !res.success {
                lastError = res.error
            }
        }
        return ToggleSkillResult(success: lastError == nil, error: lastError)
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
            if name == ".DS_Store" || HarnessCatalog.isIgnoredDir(name) { continue }
            let srcItem = (sourceDir as NSString).appendingPathComponent(name)
            let dstItem = (destDir as NSString).appendingPathComponent(name)
            let resolvedSrc = resolveRealPath(srcItem)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolvedSrc, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                try copyDirectoryDereferencingSymlinks(from: resolvedSrc, to: dstItem, visited: nextVisited, depth: depth + 1)
            } else {
                try fm.copyItem(atPath: resolvedSrc, toPath: dstItem)
            }
        }
    }
}
