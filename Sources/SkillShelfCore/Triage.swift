import Foundation

public struct TriageActionResult: Sendable {
    public var success: Bool
    public var message: String
    public var error: String?

    public init(success: Bool, message: String = "", error: String? = nil) {
        self.success = success
        self.message = message
        self.error = error
    }
}

public struct SkillConsolidationPlan: Sendable {
    public let sourcePath: String
    public let vaultPath: String
    public let linkPaths: [String]
    public let vaultExists: Bool
    fileprivate let slug: String
}

public struct SkillTriage: Sendable {
    public let store: ShelfStore

    public init(store: ShelfStore = ShelfStore()) {
        self.store = store
    }

    public func proposedRepairTarget(brokenPath: String) -> String? {
        let home = store.userHome
        let resolvedBroken = fileEntryPath(brokenPath)
        guard !resolvedBroken.isEmpty else { return nil }
        let slug = (resolvedBroken as NSString).lastPathComponent
        let candidates = [
            configuredVaultPath(for: slug),
            "\(home)/.agents/skills/\(slug)",
            "\(home)/.claude/skills/\(slug)",
            "\(home)/.gemini/skills/\(slug)",
            "\(home)/.gemini/config/skills/\(slug)",
            "\(home)/.codex/skills/\(slug)",
            "\(home)/.cursor/skills/\(slug)"
        ]
        return candidates.map(fileEntryPath).first { candidate in
            candidate != resolvedBroken && isDirectory(candidate)
        }
    }

    public func repairBrokenSymlink(brokenPath: String, canonicalTarget: String? = nil) -> TriageActionResult {
        let fm = FileManager.default
        let home = store.userHome
        let resolvedBroken = fileEntryPath(brokenPath)
        let slug = (resolvedBroken as NSString).lastPathComponent
        let explicitTarget = canonicalTarget.map(fileEntryPath) ?? ""
        let targetToUse = explicitTarget.isEmpty ? proposedRepairTarget(brokenPath: brokenPath) : explicitTarget

        guard !resolvedBroken.isEmpty, let targetToUse, targetToUse != resolvedBroken, fm.fileExists(atPath: targetToUse) else {
            return TriageActionResult(success: false, error: "Canonical target for '\(slug)' was not found.")
        }

        do {
            if ShelfStore.isSymbolicLink(atPath: resolvedBroken) || fm.fileExists(atPath: resolvedBroken) {
                try fm.removeItem(atPath: resolvedBroken)
            }
            let parent = (resolvedBroken as NSString).deletingLastPathComponent
            try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
            try fm.createSymbolicLink(atPath: resolvedBroken, withDestinationPath: targetToUse)
            return TriageActionResult(success: true, message: "Linked \(slug) to \(PathUtils.toTilde(targetToUse, home: home)).")
        } catch {
            return TriageActionResult(success: false, error: error.localizedDescription)
        }
    }

    public func removeBrokenSkill(targetPath: String) -> TriageActionResult {
        let fm = FileManager.default
        let resolved = PathUtils.expandTilde(targetPath, home: store.userHome)
        do {
            if ShelfStore.isSymbolicLink(atPath: resolved) || fm.fileExists(atPath: resolved) {
                try fm.removeItem(atPath: resolved)
            }
            return TriageActionResult(success: true, message: "Removed broken shortcut.")
        } catch {
            return TriageActionResult(success: false, error: error.localizedDescription)
        }
    }

    public func consolidateToShared(
        slug: String,
        sourcePath: String,
        duplicatePaths: [String]
    ) -> TriageActionResult {
        consolidateToShared(consolidationPlan(slug: slug, sourcePath: sourcePath, duplicatePaths: duplicatePaths))
    }

    public func consolidationPlan(
        slug: String,
        sourcePath: String,
        duplicatePaths: [String],
        matchingCopies: Bool = false
    ) -> SkillConsolidationPlan {
        let vaultPath = configuredVaultPath(for: slug)
        let selectedPath = fileEntryPath(sourcePath)
        let vaultIsDirectory = isDirectory(vaultPath)
        let realVault = ShelfStore.resolveRealPath(vaultPath)
        let selectedIsVault = selectedPath == vaultPath || (
            !selectedPath.isEmpty && ShelfStore.resolveRealPath(selectedPath) == realVault
        )
        let keepVault = vaultIsDirectory && (matchingCopies || selectedIsVault)
        let linkPaths = Set((duplicatePaths + [sourcePath]).map(fileEntryPath)).filter { path in
            guard !path.isEmpty,
                  path != vaultPath,
                  !path.contains("/builtin/skills/"),
                  !path.contains("/plugins/"),
                  !VaultClient.isProtectedNonOverwritePath(path, home: store.userHome) else {
                return false
            }
            // Links through the vault already follow its contents, even if the vault entry will be replaced.
            if linkReferencesVault(path, vaultPath: vaultPath) { return false }
            // When keeping a vault symlink, its backing directory must stay in place to avoid a cycle.
            return !keepVault || ShelfStore.resolveRealPath(path) != realVault
        }.sorted()
        return SkillConsolidationPlan(
            sourcePath: keepVault ? vaultPath : selectedPath,
            vaultPath: vaultPath,
            linkPaths: linkPaths,
            vaultExists: pathExists(vaultPath),
            slug: slug
        )
    }

    public func consolidateToShared(_ plan: SkillConsolidationPlan) -> TriageActionResult {
        let fm = FileManager.default
        let home = store.userHome
        let vaultRoot = (plan.vaultPath as NSString).deletingLastPathComponent
        let replacingVault = plan.sourcePath != plan.vaultPath
        let stalePlan = "The shared vault changed. Review the affected locations again."
        guard plan.vaultPath == configuredVaultPath(for: plan.slug), plan.vaultExists == pathExists(plan.vaultPath) else {
            return TriageActionResult(success: false, error: stalePlan)
        }
        guard !plan.sourcePath.isEmpty, isDirectory(plan.sourcePath) else {
            return TriageActionResult(success: false, error: "Source folder does not exist: \(PathUtils.toTilde(plan.sourcePath, home: home))")
        }
        let realVault = ShelfStore.resolveRealPath(plan.vaultPath)
        guard replacingVault ? ShelfStore.resolveRealPath(plan.sourcePath) != realVault
            : !plan.linkPaths.contains(where: { ShelfStore.resolveRealPath($0) == realVault }) else {
            return TriageActionResult(success: false, error: stalePlan)
        }

        do {
            if replacingVault {
                try fm.createDirectory(atPath: vaultRoot, withIntermediateDirectories: true)
                let stagedCopy = (vaultRoot as NSString).appendingPathComponent(".\(UUID().uuidString)")
                defer { try? fm.removeItem(atPath: stagedCopy) }
                try ShelfStore.copyDirectoryDereferencingSymlinks(from: plan.sourcePath, to: stagedCopy)
                if plan.vaultExists {
                    try Self.replaceVaultCopy(at: plan.vaultPath, with: stagedCopy)
                } else {
                    try fm.moveItem(atPath: stagedCopy, toPath: plan.vaultPath)
                }
            }

            var linkedCount = 0
            for pathToReplace in plan.linkPaths {
                if VaultClient.isProtectedNonOverwritePath(pathToReplace, home: home) {
                    continue
                }
                if pathExists(pathToReplace) {
                    try fm.removeItem(atPath: pathToReplace)
                }
                let parent = (pathToReplace as NSString).deletingLastPathComponent
                try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
                try fm.createSymbolicLink(atPath: pathToReplace, withDestinationPath: plan.vaultPath)
                linkedCount += 1
            }

            return TriageActionResult(
                success: true,
                message: "Consolidated \(plan.slug) into \(PathUtils.toTilde(plan.vaultPath, home: home)) and linked \(linkedCount) path(s)."
            )
        } catch {
            return TriageActionResult(success: false, error: error.localizedDescription)
        }
    }

    static func replaceVaultCopy(at vaultPath: String, with stagedCopy: String) throws {
        let fm = FileManager.default
        let backupPath = "\(stagedCopy).backup"
        try fm.moveItem(atPath: vaultPath, toPath: backupPath)

        do {
            try fm.moveItem(atPath: stagedCopy, toPath: vaultPath)
        } catch let installError {
            do {
                try fm.moveItem(atPath: backupPath, toPath: vaultPath)
            } catch {
                throw CocoaError(.fileWriteUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "\(installError.localizedDescription) The original vault copy could not be restored and is at \(backupPath).",
                    NSUnderlyingErrorKey: error
                ])
            }
            throw installError
        }

        try? fm.removeItem(atPath: backupPath)
    }

    private func configuredVaultPath(for slug: String) -> String {
        let vaultRoot = store.loadState().syncSettings?.canonicalVaultPath ?? "~/.agents/skills"
        return fileEntryPath((vaultRoot as NSString).appendingPathComponent(slug))
    }

    private func fileEntryPath(_ path: String) -> String {
        let expanded = PathUtils.expandTilde(path, home: store.userHome)
        guard !expanded.isEmpty else { return "" }
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        return url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
    }

    private func isDirectory(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private func pathExists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path) || ShelfStore.isSymbolicLink(atPath: path)
    }

    private func linkReferencesVault(_ path: String, vaultPath: String) -> Bool {
        var current = path
        var visited = Set<String>()
        while visited.insert(current).inserted,
              let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: current) {
            let parent = (current as NSString).deletingLastPathComponent
            current = fileEntryPath(destination.hasPrefix("/") ? destination : (parent as NSString).appendingPathComponent(destination))
            if current == vaultPath { return true }
        }
        return false
    }

    public func linkToShared(
        slug: String,
        localPath: String,
        duplicatePaths: [String] = []
    ) -> TriageActionResult {
        let fm = FileManager.default
        let home = store.userHome
        let state = store.loadState()
        let vaultRoot = PathUtils.expandTilde(state.syncSettings?.canonicalVaultPath ?? "~/.agents/skills", home: home)
        let canonicalShared = fileEntryPath((vaultRoot as NSString).appendingPathComponent(slug))
        let resolvedLocal = fileEntryPath(localPath)

        do {
            if !fm.fileExists(atPath: canonicalShared) {
                guard !resolvedLocal.isEmpty, fm.fileExists(atPath: resolvedLocal) else {
                    return TriageActionResult(success: false, error: "Neither canonical nor local skill directory exists: \(localPath)")
                }
                try fm.createDirectory(atPath: vaultRoot, withIntermediateDirectories: true)
                try ShelfStore.copyDirectoryDereferencingSymlinks(from: resolvedLocal, to: canonicalShared)
            }

            let realCanonicalShared = ShelfStore.resolveRealPath(canonicalShared)
            let allTargets = Array(Set(([localPath] + duplicatePaths).map(fileEntryPath))).sorted()

            var linkedCount = 0
            for target in allTargets where !target.isEmpty && target != canonicalShared {
                // Never delete the backing directory when canonicalShared already resolves to target (prevents symlink cycle self-destruction).
                if ShelfStore.resolveRealPath(target) == realCanonicalShared {
                    continue
                }
                if target.contains("/builtin/skills/")
                    || target.contains("/plugins/")
                    || VaultClient.isProtectedNonOverwritePath(target, home: home)
                {
                    continue
                }
                if ShelfStore.isSymbolicLink(atPath: target) || fm.fileExists(atPath: target) {
                    try fm.removeItem(atPath: target)
                }
                let parent = (target as NSString).deletingLastPathComponent
                try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
                try fm.createSymbolicLink(atPath: target, withDestinationPath: canonicalShared)
                linkedCount += 1
            }

            return TriageActionResult(
                success: true,
                message: "Linked \(linkedCount) copy/copies to \(PathUtils.toTilde(canonicalShared, home: home))."
            )
        } catch {
            return TriageActionResult(success: false, error: error.localizedDescription)
        }
    }

    public func deleteSkillFromDisk(
        skillId: String? = nil,
        realPath: String,
        appPaths: [String] = []
    ) -> TriageActionResult {
        let fm = FileManager.default
        let home = store.userHome
        var targets = Set<String>()
        let expandedReal = PathUtils.expandTilde(realPath, home: home)
        if !expandedReal.isEmpty { targets.insert(expandedReal) }
        for p in appPaths {
            let exp = PathUtils.expandTilde(p, home: home)
            if !exp.isEmpty { targets.insert(exp) }
        }

        do {
            for target in targets {
                if ShelfStore.isSymbolicLink(atPath: target) || fm.fileExists(atPath: target) {
                    try fm.removeItem(atPath: target)
                }
            }
            if let skillId {
                var state = store.loadState()
                let before = state.disabledSkills.count
                state.disabledSkills.removeAll { $0.skillId == skillId }
                if state.disabledSkills.count != before {
                    try? store.saveState(state)
                }
            }
            return TriageActionResult(success: true, message: "Deleted skill and unlinked shortcuts.")
        } catch {
            return TriageActionResult(success: false, error: error.localizedDescription)
        }
    }

    public func resetDismissedIssues() {
        _ = try? updateDismissedIssues(dismissing: nil)
    }

    public func dismissIssue(issueId: String) {
        _ = try? updateDismissedIssues(dismissing: issueId)
    }

    public func updateDismissedIssues(dismissing issueId: String?) throws -> ShelfStateFile {
        var state = store.loadState()
        if let issueId {
            var current = state.dismissedIssues ?? []
            guard !current.contains(issueId) else { return state }
            current.append(issueId)
            state.dismissedIssues = current
        } else {
            state.dismissedIssues = []
        }
        try store.saveState(state)
        return state
    }

    public func computeDiff(fileA: String, fileB: String) -> SkillDiffResult {
        let home = store.userHome
        let pathA = resolveSkillFilePath(fileA, home: home)
        let pathB = resolveSkillFilePath(fileB, home: home)

        let contentA = (try? String(contentsOfFile: pathA, encoding: .utf8)) ?? ""
        let contentB = (try? String(contentsOfFile: pathB, encoding: .utf8)) ?? ""

        let linesA = contentA.isEmpty ? [] : contentA.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let linesB = contentB.isEmpty ? [] : contentB.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")

        if contentA == contentB {
            let normal = linesA.enumerated().map { idx, text in
                DiffLine(type: .normal, content: text, lineA: idx + 1, lineB: idx + 1)
            }
            return SkillDiffResult(
                fileA: pathA,
                fileB: pathB,
                lines: normal,
                unified: linesA.map { "  \($0)" }.joined(separator: "\n"),
                additions: 0,
                deletions: 0
            )
        }

        var prefixCount = 0
        while prefixCount < linesA.count && prefixCount < linesB.count && linesA[prefixCount] == linesB[prefixCount] {
            prefixCount += 1
        }

        var suffixCount = 0
        while suffixCount < (linesA.count - prefixCount) &&
              suffixCount < (linesB.count - prefixCount) &&
              linesA[linesA.count - 1 - suffixCount] == linesB[linesB.count - 1 - suffixCount] {
            suffixCount += 1
        }

        let midA = Array(linesA[prefixCount..<(linesA.count - suffixCount)])
        let midB = Array(linesB[prefixCount..<(linesB.count - suffixCount)])

        var diffLines: [DiffLine] = []
        for i in 0..<prefixCount {
            diffLines.append(DiffLine(type: .normal, content: linesA[i], lineA: i + 1, lineB: i + 1))
        }

        var additions = 0
        var deletions = 0

        if midA.isEmpty {
            for (j, text) in midB.enumerated() {
                diffLines.append(DiffLine(type: .add, content: text, lineB: prefixCount + j + 1))
                additions += 1
            }
        } else if midB.isEmpty {
            for (i, text) in midA.enumerated() {
                diffLines.append(DiffLine(type: .delete, content: text, lineA: prefixCount + i + 1))
                deletions += 1
            }
        } else if midA.count * midB.count > 250_000 {
            for (i, text) in midA.enumerated() {
                diffLines.append(DiffLine(type: .delete, content: text, lineA: prefixCount + i + 1))
                deletions += 1
            }
            for (j, text) in midB.enumerated() {
                diffLines.append(DiffLine(type: .add, content: text, lineB: prefixCount + j + 1))
                additions += 1
            }
        } else {
            let m = midA.count
            let n = midB.count
            var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
            for i in 0..<m {
                for j in 0..<n {
                    if midA[i] == midB[j] {
                        dp[i + 1][j + 1] = dp[i][j] + 1
                    } else {
                        dp[i + 1][j + 1] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
            var middleResult: [DiffLine] = []
            var i = m
            var j = n
            while i > 0 || j > 0 {
                if i > 0 && j > 0 && midA[i - 1] == midB[j - 1] {
                    middleResult.append(DiffLine(type: .normal, content: midA[i - 1], lineA: prefixCount + i, lineB: prefixCount + j))
                    i -= 1
                    j -= 1
                } else if j > 0 && (i == 0 || dp[i][j - 1] >= dp[i - 1][j]) {
                    middleResult.append(DiffLine(type: .add, content: midB[j - 1], lineB: prefixCount + j))
                    additions += 1
                    j -= 1
                } else if i > 0 {
                    middleResult.append(DiffLine(type: .delete, content: midA[i - 1], lineA: prefixCount + i))
                    deletions += 1
                    i -= 1
                }
            }
            diffLines.append(contentsOf: middleResult.reversed())
        }

        for s in 0..<suffixCount {
            let idxA = linesA.count - suffixCount + s
            let idxB = linesB.count - suffixCount + s
            diffLines.append(DiffLine(type: .normal, content: linesA[idxA], lineA: idxA + 1, lineB: idxB + 1))
        }

        let unified = diffLines.map { line -> String in
            switch line.type {
            case .add: return "+ \(line.content)"
            case .delete: return "- \(line.content)"
            case .normal: return "  \(line.content)"
            }
        }.joined(separator: "\n")

        return SkillDiffResult(
            fileA: pathA,
            fileB: pathB,
            lines: diffLines,
            unified: unified,
            additions: additions,
            deletions: deletions
        )
    }

    public func detectIssues(in scanResult: ScanResult, state: ShelfStateFile? = nil) -> [SkillIssue] {
        let effectiveState = state ?? store.loadState()
        let dismissed = Set(effectiveState.dismissedIssues ?? [])
        var issues: [SkillIssue] = []

        var bySlug: [String: [Skill]] = [:]
        for sk in scanResult.skills {
            bySlug[sk.slug, default: []].append(sk)
        }

        // 1. Broken shortcuts
        for skill in scanResult.skills {
            let brokenApps = skill.apps.filter { $0.kind == .broken }
            if skill.invalid == true || skill.error != nil || !brokenApps.isEmpty {
                let issueId = "broken-\(skill.slug)-\(skill.id)"
                guard !dismissed.contains(issueId),
                      !dismissed.contains("broken-\(skill.slug)"),
                      !dismissed.contains(skill.slug),
                      !dismissed.contains(skill.id) else {
                    continue
                }
                let appLabels = brokenApps.map { HarnessCatalog.appLabel(for: $0.app) }
                let appNames = appLabels.isEmpty ? "Harness" : appLabels.joined(separator: ", ")
                let primaryBroken = brokenApps.first?.path ?? PathUtils.toTilde(skill.realPath, home: store.userHome)
                var locations = skill.apps.map { a in
                    SkillIssueLocation(
                        app: a.app,
                        appLabel: HarnessCatalog.appLabel(for: a.app),
                        path: a.path,
                        kind: a.kind == .broken ? "broken" : (a.kind == .link ? "symlink" : "copy"),
                        size: a.kind == .broken ? nil : PathUtils.formatBytes(skill.sizeBytes),
                        sizeBytes: a.kind == .broken ? nil : skill.sizeBytes,
                        updatedAt: a.kind == .broken ? nil : skill.updatedAt,
                        detail: a.kind == .broken ? "Missing target" : nil
                    )
                }
                if !locations.contains(where: { $0.kind == "broken" }) {
                    locations.insert(
                        SkillIssueLocation(
                            app: skill.store.appKey ?? skill.store.key,
                            appLabel: skill.store.label,
                            path: primaryBroken,
                            kind: "broken",
                            size: nil,
                            sizeBytes: nil,
                            updatedAt: nil,
                            detail: "Missing target"
                        ),
                        at: 0
                    )
                }
                issues.append(
                    SkillIssue(
                        id: issueId,
                        name: skill.name,
                        slug: skill.slug,
                        type: .broken,
                        typeLabel: "Broken Shortcut",
                        severity: .error,
                        summary: "\(appNames) shortcut points to a missing folder.",
                        detail: "Shortcut at '\(primaryBroken)' no longer resolves on disk.",
                        recommendation: "Repair shortcut to ~/.agents/skills/\(skill.slug) or remove it.",
                        locations: locations,
                        canRepair: true,
                        canRemove: true
                    )
                )
            }
        }

        // 2. Drift & duplicate copies
        for (slug, group) in bySlug {
            guard let primary = group.first else { continue }
            let hasDrift = group.contains { sk in sk.apps.contains { $0.drifted == true } }
            let physicalCopies = group.flatMap { sk in sk.apps.filter { $0.kind == .copy && $0.enabled } }

            var allLocations: [SkillIssueLocation] = []
            var seenPaths = Set<String>()
            for sk in group {
                for a in sk.apps where a.enabled && a.kind != .broken && !seenPaths.contains(a.path) {
                    seenPaths.insert(a.path)
                    allLocations.append(
                        SkillIssueLocation(
                            app: a.app,
                            appLabel: HarnessCatalog.appLabel(for: a.app),
                            path: a.path,
                            kind: a.kind == .copy ? "copy" : "symlink",
                            size: PathUtils.formatBytes(sk.sizeBytes),
                            sizeBytes: sk.sizeBytes,
                            updatedAt: sk.updatedAt
                        )
                    )
                }
                let tildeReal = PathUtils.toTilde(sk.realPath, home: store.userHome)
                if !seenPaths.contains(tildeReal) {
                    seenPaths.insert(tildeReal)
                    allLocations.append(
                        SkillIssueLocation(
                            app: sk.store.appKey ?? sk.store.key,
                            appLabel: sk.store.label,
                            path: tildeReal,
                            kind: "store",
                            size: PathUtils.formatBytes(sk.sizeBytes),
                            sizeBytes: sk.sizeBytes,
                            updatedAt: sk.updatedAt
                        )
                    )
                }
            }

            if hasDrift && allLocations.count >= 2 {
                let issueId = "drift-\(slug)"
                guard !dismissed.contains(issueId), !dismissed.contains(slug) else { continue }
                let names = Array(Set(allLocations.map(\.appLabel))).sorted().joined(separator: ", ")
                issues.append(
                    SkillIssue(
                        id: issueId,
                        name: primary.name,
                        slug: slug,
                        type: .drift,
                        typeLabel: "Code Drift",
                        severity: .warning,
                        summary: "Copies across \(names) have different contents.",
                        detail: "Edits in one harness copy are out of sync with the others.",
                        recommendation: "Consolidate into ~/.agents/skills/\(slug) and link harnesses.",
                        locations: allLocations,
                        canConsolidate: true
                    )
                )
            } else if (physicalCopies.count > 1 || group.count > 1) && allLocations.count >= 2 {
                let issueId = "duplicate-\(slug)"
                guard !dismissed.contains(issueId), !dismissed.contains(slug) else { continue }
                let names = Array(Set(allLocations.map(\.appLabel))).sorted().joined(separator: ", ")
                issues.append(
                    SkillIssue(
                        id: issueId,
                        name: primary.name,
                        slug: slug,
                        type: .duplicate,
                        typeLabel: "Unlinked Copy",
                        severity: .info,
                        summary: "Identical standalone copies exist in \(names).",
                        detail: "These folders are separate copies rather than symlinks to ~/.agents/skills.",
                        recommendation: "Consolidate into ~/.agents/skills/\(slug) and replace copies with symlinks.",
                        locations: allLocations,
                        canConsolidate: true,
                        canLink: true
                    )
                )
            }
        }

        let rank: [SkillIssueSeverity: Int] = [.error: 0, .warning: 1, .info: 2]
        issues.sort { a, b in
            let ra = rank[a.severity] ?? 9
            let rb = rank[b.severity] ?? 9
            if ra != rb { return ra < rb }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
        return issues
    }

    private func resolveSkillFilePath(_ raw: String, home: String) -> String {
        let expanded = PathUtils.expandTilde(raw, home: home)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue {
            let candidate = (expanded as NSString).appendingPathComponent("SKILL.md")
            if FileManager.default.fileExists(atPath: candidate) {
                return candidate
            }
        }
        return expanded
    }
}
