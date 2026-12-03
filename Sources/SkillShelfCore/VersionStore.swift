import Foundation

public enum SkillProvenanceKind: String, Codable, Sendable, Hashable {
    case local
    case github
    case skillsSh = "skills.sh"
    case skillVault = "skillvault"
}

public struct SkillProvenance: Codable, Sendable, Hashable {
    public var kind: SkillProvenanceKind
    public var sourceRef: String?
    public var skillPath: String?
    public var installedHash: String?
    public var installedContentHash: String?
    public var upstreamUpdatedAt: String?
    public var upstreamVersion: String?
    public var upstreamHash: String?
    public var checkedAt: String?
    public var isForked: Bool?
    public var dismissedSourceRefs: [String]?

    public init(
        kind: SkillProvenanceKind = .local,
        sourceRef: String? = nil,
        skillPath: String? = nil,
        installedHash: String? = nil,
        installedContentHash: String? = nil,
        upstreamUpdatedAt: String? = nil,
        upstreamVersion: String? = nil,
        upstreamHash: String? = nil,
        checkedAt: String? = nil,
        isForked: Bool? = nil,
        dismissedSourceRefs: [String]? = nil
    ) {
        self.kind = kind
        self.sourceRef = sourceRef
        self.skillPath = skillPath
        self.installedHash = installedHash
        self.installedContentHash = installedContentHash
        self.upstreamUpdatedAt = upstreamUpdatedAt
        self.upstreamVersion = upstreamVersion
        self.upstreamHash = upstreamHash
        self.checkedAt = checkedAt
        self.isForked = isForked
        self.dismissedSourceRefs = dismissedSourceRefs
    }

    public var isRemoteUpstreamKind: Bool {
        kind == .skillsSh || kind == .github
    }

    public var isManagedUpstream: Bool {
        isRemoteUpstreamKind && isForked != true
    }

    public var displaySourceName: String {
        switch kind {
        case .skillsSh: return "skills.sh"
        case .github: return "GitHub"
        case .local: return "Local"
        case .skillVault: return "SkillVault"
        }
    }

    public var iconAppKey: String? {
        switch kind {
        case .skillsSh: return "skills.sh"
        case .github: return "github"
        case .local, .skillVault: return nil
        }
    }

    public var githubRepoUrl: URL? {
        guard isRemoteUpstreamKind, let sourceRef else { return nil }
        let cleaned = sourceRef
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://github.com/", with: "")
            .replacingOccurrences(of: "http://github.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = cleaned.split(separator: "/")
        guard parts.count >= 2 else { return nil }
        return URL(string: "https://github.com/\(parts[0])/\(parts[1])")
    }
}

public struct SkillVersionRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(label)-\(contentHash.prefix(8))" }
    public var versionNumber: Int
    public var label: String
    public var semver: String
    public var contentHash: String
    public var parentHash: String?
    public var fileCount: Int
    public var sizeBytes: Int
    public var archivePath: String
    public var note: String?
    public var author: String?
    public var publishedAt: String

    public init(
        versionNumber: Int,
        label: String? = nil,
        semver: String,
        contentHash: String,
        parentHash: String? = nil,
        fileCount: Int,
        sizeBytes: Int,
        archivePath: String,
        note: String? = nil,
        author: String? = nil,
        publishedAt: String
    ) {
        self.versionNumber = versionNumber
        self.label = label ?? "v\(versionNumber)"
        self.semver = semver
        self.contentHash = contentHash
        self.parentHash = parentHash
        self.fileCount = fileCount
        self.sizeBytes = sizeBytes
        self.archivePath = archivePath
        self.note = note
        self.author = author
        self.publishedAt = publishedAt
    }
}

public struct SkillVersionHistory: Codable, Sendable, Hashable {
    public var slug: String
    public var currentVersion: Int?
    public var activeChannel: String
    public var pinnedVersion: Int?
    public var provenance: SkillProvenance
    public var versions: [SkillVersionRecord]

    public init(
        slug: String,
        currentVersion: Int? = nil,
        activeChannel: String = "default",
        pinnedVersion: Int? = nil,
        provenance: SkillProvenance = SkillProvenance(),
        versions: [SkillVersionRecord] = []
    ) {
        self.slug = slug
        self.currentVersion = currentVersion
        self.activeChannel = activeChannel
        self.pinnedVersion = pinnedVersion
        self.provenance = provenance
        self.versions = versions
    }
}

public struct VersionIndexFile: Codable, Sendable, Hashable {
    public var schemaVersion: Int
    public var updatedAt: String
    public var skills: [String: SkillVersionHistory]

    public init(
        schemaVersion: Int = 1,
        updatedAt: String = PathUtils.isoTimestamp(),
        skills: [String: SkillVersionHistory] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.skills = skills
    }
}

public enum SkillVersionState: String, Codable, Sendable, Hashable {
    case unpublished
    case clean
    case draft
    case localEdits
    case updateAvailable
}

public struct SkillVersionSummary: Codable, Sendable, Hashable {
    public var slug: String
    public var state: SkillVersionState
    public var currentVersion: SkillVersionRecord?
    public var latestVersion: SkillVersionRecord?
    public var declaredVersion: String?
    public var workingHash: String
    public var history: [SkillVersionRecord]
    public var provenance: SkillProvenance

    public init(
        slug: String,
        state: SkillVersionState,
        currentVersion: SkillVersionRecord? = nil,
        latestVersion: SkillVersionRecord? = nil,
        declaredVersion: String? = nil,
        workingHash: String = "",
        history: [SkillVersionRecord] = [],
        provenance: SkillProvenance = SkillProvenance()
    ) {
        self.slug = slug
        self.state = state
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.declaredVersion = declaredVersion
        self.workingHash = workingHash
        self.history = history
        self.provenance = provenance
    }

    public var isManagedBySkillsSh: Bool {
        provenance.isManagedUpstream
    }

    public var isUpstreamTracked: Bool {
        provenance.isRemoteUpstreamKind
    }

    public var isGitHubTracked: Bool {
        provenance.kind == .github
    }

    public var isForkedFromSkillsSh: Bool {
        provenance.isRemoteUpstreamKind && provenance.isForked == true
    }

    public var statusBadgeText: String {
        if provenance.isManagedUpstream {
            switch state {
            case .localEdits:
                return "Local edits"
            case .updateAvailable:
                return "Update available"
            case .clean, .unpublished, .draft:
                if let declared = declaredVersion, !declared.isEmpty {
                    let prefix = declared.lowercased().hasPrefix("v") ? declared : "v\(declared)"
                    return "\(prefix) · Up to date"
                }
                let sourceName = provenance.displaySourceName
                if let dateLabel = Self.shortMonthDay(provenance.upstreamUpdatedAt) {
                    return "\(sourceName) · \(dateLabel)"
                }
                return "\(sourceName) · Up to date"
            }
        }

        switch state {
        case .unpublished:
            return "Draft"
        case .clean:
            if let cur = currentVersion {
                return "\(cur.label) · Up to date"
            }
            return "Up to date"
        case .draft, .localEdits:
            if let cur = currentVersion {
                return "Draft ahead of \(cur.label)"
            }
            return "Draft"
        case .updateAvailable:
            return "Update available"
        }
    }

    public var hasUnpublishedChanges: Bool {
        guard !provenance.isManagedUpstream else { return false }
        return state == .unpublished || state == .draft
    }

    private static func shortMonthDay(_ iso: String?) -> String? {
        guard let iso, !iso.isEmpty else { return nil }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let basic = ISO8601DateFormatter()
        guard let date = frac.date(from: iso) ?? basic.date(from: iso) else { return nil }
        let out = DateFormatter()
        out.dateFormat = "MMM d"
        return out.string(from: date)
    }
}

public enum SkillVersionError: LocalizedError, Sendable {
    case skillDirectoryMissing(String)
    case skillMarkdownMissing(String)
    case noChangesSinceLastVersion(String)
    case versionNotFound(slug: String, query: String)
    case archiveMissing(String)
    case archiveExtractionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .skillDirectoryMissing(let path):
            return "Skill folder not found at \(path)."
        case .skillMarkdownMissing(let path):
            return "SKILL.md not found in \(path)."
        case .noChangesSinceLastVersion(let label):
            return "No changes since \(label). Edit the skill before publishing a new version."
        case .versionNotFound(let slug, let query):
            return "Version '\(query)' was not found for '\(slug)'."
        case .archiveMissing(let path):
            return "Snapshot archive is missing at \(path)."
        case .archiveExtractionFailed(let detail):
            return "Failed to unpack snapshot archive: \(detail)"
        }
    }
}

public struct SkillVersionStore: Sendable {
    public let store: ShelfStore

    public init(store: ShelfStore = ShelfStore()) {
        self.store = store
    }

    public func loadIndex() -> VersionIndexFile {
        let fm = FileManager.default
        guard fm.fileExists(atPath: store.versionsIndexPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: store.versionsIndexPath)),
              let decoded = try? JSONDecoder().decode(VersionIndexFile.self, from: data)
        else {
            return VersionIndexFile()
        }
        return decoded
    }

    public func saveIndex(_ index: VersionIndexFile) throws {
        try store.ensureDirs()
        var updated = index
        updated.updatedAt = PathUtils.isoTimestamp()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(updated)
        try ZipArchiveWriter.writeDataAtomically(data, to: store.versionsIndexPath)
    }

    public func status(for slug: String, skillDir: String) -> SkillVersionSummary {
        let index = loadIndex()
        let lockEntry = SkillsShClient(store: store).lockEntry(for: slug)
        return computeStatus(for: slug, skillDir: skillDir, index: index, lockEntry: lockEntry)
    }

    /// Computes version summaries for all scanned skills while reading `versions.json`
    /// and `.skill-lock.json` only ONCE (instead of once per skill).
    public func allStatuses(
        for skills: [Skill],
        fingerprintsByRealPath: [String: DirectoryFingerprint] = [:]
    ) -> [String: SkillVersionSummary] {
        let index = loadIndex()
        let lockfile = SkillsShClient(store: store).loadLockfile()
        let lockByLower = Dictionary(uniqueKeysWithValues: lockfile.skills.map { ($0.key.lowercased(), $0.value) })
        let bestBySlug = Self.bestSkillsBySlug(from: skills)

        var out: [String: SkillVersionSummary] = [:]
        for (key, skill) in bestBySlug {
            if Task.isCancelled { break }
            let fingerprint = fingerprintsByRealPath[skill.realPath]
            out[key] = computeStatus(
                for: skill.slug,
                skillDir: skill.realPath,
                index: index,
                lockEntry: lockByLower[key],
                scannedVersion: fingerprint.map { ($0.contentHash, skill.declaredVersion) }
            )
        }
        return out
    }

    public static func bestSkillsBySlug(from skills: [Skill]) -> [String: Skill] {
        var bestBySlug: [String: Skill] = [:]
        for skill in skills where skill.invalid != true {
            let key = skill.slug.lowercased()
            if let existing = bestBySlug[key] {
                if ShelfHierarchyAnalyzer.rankSkillCopy(skill) < ShelfHierarchyAnalyzer.rankSkillCopy(existing) {
                    bestBySlug[key] = skill
                }
            } else {
                bestBySlug[key] = skill
            }
        }
        return bestBySlug
    }

    private func computeStatus(
        for slug: String,
        skillDir: String,
        index: VersionIndexFile,
        lockEntry: SkillsShLockEntry?,
        scannedVersion: (hash: String, declaredVersion: String?)? = nil
    ) -> SkillVersionSummary {
        let key = slug.lowercased()
        let workingHash: String
        let declaredVersion: String?
        if let scannedVersion {
            workingHash = scannedVersion.hash
            declaredVersion = scannedVersion.declaredVersion
        } else {
            let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
            workingHash = SkillScanner.computeDirectoryFingerprint(at: resolvedDir).contentHash
            let skillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
            declaredVersion = (try? String(contentsOfFile: skillMdPath, encoding: .utf8))
                .flatMap { FrontmatterParser.extractVersion(from: FrontmatterParser.parse($0).data) }
        }
        let history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        let sortedVersions = history.versions.sorted { $0.versionNumber < $1.versionNumber }
        let latest = sortedVersions.last
        let current = history.currentVersion.flatMap { num in
            sortedVersions.first { $0.versionNumber == num }
        } ?? latest

        var provenance = history.provenance
        if let lockEntry {
            provenance.kind = .skillsSh
            provenance.sourceRef = lockEntry.source
            provenance.skillPath = lockEntry.skillPath
            provenance.installedHash = lockEntry.skillFolderHash
            provenance.upstreamUpdatedAt = lockEntry.updatedAt ?? lockEntry.installedAt
        }

        if provenance.isManagedUpstream {
            let hasLocalEdits = provenance.installedContentHash != nil
                && workingHash != provenance.installedContentHash
            let hasUpstreamUpdate = provenance.upstreamHash != nil
                && provenance.installedHash != nil
                && provenance.upstreamHash != provenance.installedHash

            let state: SkillVersionState
            if hasLocalEdits {
                state = .localEdits
            } else if hasUpstreamUpdate {
                state = .updateAvailable
            } else {
                state = .clean
            }

            return SkillVersionSummary(
                slug: slug,
                state: state,
                currentVersion: nil,
                latestVersion: nil,
                declaredVersion: declaredVersion,
                workingHash: workingHash,
                history: [],
                provenance: provenance
            )
        }

        let state: SkillVersionState
        if let cur = current {
            state = (workingHash == cur.contentHash) ? .clean : .draft
        } else {
            state = .unpublished
        }

        return SkillVersionSummary(
            slug: slug,
            state: state,
            currentVersion: current,
            latestVersion: latest,
            declaredVersion: declaredVersion,
            workingHash: workingHash,
            history: sortedVersions.reversed(),
            provenance: provenance
        )
    }

    /// Silently baselines untracked local skills as `v1` (without modifying `SKILL.md`),
    /// while keeping `skills.sh`-managed skills pure upstream (recording only their installed content hash
    /// for local-edit detection — never creating a fake local `v1`).
    @discardableResult
    public func ensureBaselines(for skills: [Skill]) -> Int {
        let fm = FileManager.default
        var index = loadIndex()
        let lockfile = SkillsShClient(store: store).loadLockfile()
        let lockByLower = Dictionary(uniqueKeysWithValues: lockfile.skills.map { ($0.key.lowercased(), $0.value) })
        var changed = 0

        // Prefer highest-ranked copy per slug (shared vault > app > plugin > project)
        let bestBySlug = Self.bestSkillsBySlug(from: skills)

        for (key, skill) in bestBySlug {
            if Task.isCancelled { break }
            let existing = index.skills[key]
            if lockByLower[key] == nil, let existing {
                if existing.provenance.kind == .github {
                    if existing.provenance.isForked != true && existing.provenance.installedContentHash == nil {
                        let resolvedDir = PathUtils.expandTilde(skill.realPath, home: store.userHome)
                        let skillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
                        if fm.fileExists(atPath: skillMdPath) {
                            let fp = SkillScanner.computeDirectoryFingerprint(at: resolvedDir)
                            var updated = existing
                            updated.provenance.installedContentHash = fp.contentHash
                            index.skills[key] = updated
                            changed += 1
                        }
                    }
                    continue
                }
                if !existing.versions.isEmpty { continue }
            }
            let resolvedDir = PathUtils.expandTilde(skill.realPath, home: store.userHome)
            let skillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
            guard fm.fileExists(atPath: skillMdPath) else { continue }

            // Unforked skills.sh skill: record installedContentHash only (never create a local v1)
            if let lockEntry = lockByLower[key] {
                if existing?.provenance.isForked == true {
                    continue
                }
                let hasLegacyAutoV1 = existing?.versions.count == 1
                    && existing?.versions.first?.note == "Initial baseline"
                let needsInit = existing == nil || existing?.provenance.installedContentHash == nil || hasLegacyAutoV1
                if needsInit {
                    let fp = SkillScanner.computeDirectoryFingerprint(at: resolvedDir)
                    var provenance = existing?.provenance ?? SkillProvenance(kind: .skillsSh)
                    provenance.kind = .skillsSh
                    provenance.sourceRef = lockEntry.source
                    provenance.skillPath = lockEntry.skillPath
                    provenance.installedHash = lockEntry.skillFolderHash
                    provenance.installedContentHash = existing?.provenance.installedContentHash ?? fp.contentHash
                    provenance.upstreamUpdatedAt = lockEntry.updatedAt ?? lockEntry.installedAt
                    provenance.isForked = false
                    index.skills[key] = SkillVersionHistory(
                        slug: skill.slug,
                        currentVersion: nil,
                        activeChannel: "default",
                        pinnedVersion: nil,
                        provenance: provenance,
                        versions: []
                    )
                    changed += 1
                }
                continue
            }

            let fp = SkillScanner.computeDirectoryFingerprint(at: resolvedDir)
            let shortHash = String(fp.contentHash.prefix(8))
            let versionsFolder = store.versionsDir(for: skill.slug)
            do {
                try fm.createDirectory(atPath: versionsFolder, withIntermediateDirectories: true)
                let archiveFile = (versionsFolder as NSString).appendingPathComponent("v1-\(shortHash).zip")
                if !fm.fileExists(atPath: archiveFile) {
                    try ZipArchiveWriter.writeZip(fromDirectory: resolvedDir, to: archiveFile)
                }
                let declaredSemver = skill.declaredVersion.flatMap { isSemverLike($0) ? $0 : nil } ?? "1.0.0"
                let record = SkillVersionRecord(
                    versionNumber: 1,
                    label: "v1",
                    semver: declaredSemver,
                    contentHash: fp.contentHash,
                    parentHash: nil,
                    fileCount: fp.fileCount,
                    sizeBytes: fp.sizeBytes,
                    archivePath: PathUtils.toTilde(archiveFile, home: store.userHome),
                    note: "Initial baseline",
                    author: NSUserName().isEmpty ? nil : NSUserName(),
                    publishedAt: skill.updatedAt.isEmpty ? PathUtils.isoTimestamp() : skill.updatedAt
                )
                index.skills[key] = SkillVersionHistory(
                    slug: skill.slug,
                    currentVersion: 1,
                    activeChannel: "default",
                    pinnedVersion: nil,
                    provenance: SkillProvenance(
                        kind: .local,
                        dismissedSourceRefs: existing?.provenance.dismissedSourceRefs
                    ),
                    versions: [record]
                )
                changed += 1
            } catch {
                continue
            }
        }

        if changed > 0 {
            try? saveIndex(index)
        }
        return changed
    }

    /// Explicitly forks an upstream-managed (`skills.sh` or `GitHub`) skill into a locally versioned skill starting at `v1`.
    @discardableResult
    public func forkFromSkillsSh(
        slug: String,
        skillDir: String,
        note: String? = nil
    ) throws -> SkillVersionRecord {
        let key = slug.lowercased()
        var index = loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        let lockEntry = SkillsShClient(store: store).lockEntry(for: slug)
        if let lockEntry {
            history.provenance.kind = .skillsSh
            history.provenance.sourceRef = lockEntry.source
            history.provenance.skillPath = lockEntry.skillPath
            history.provenance.installedHash = lockEntry.skillFolderHash
            history.provenance.upstreamUpdatedAt = lockEntry.updatedAt ?? lockEntry.installedAt
        } else if history.provenance.kind != .github {
            history.provenance.kind = .skillsSh
        }
        history.provenance.isForked = true
        index.skills[key] = history
        try saveIndex(index)

        let sourceKindName = history.provenance.displaySourceName
        let sourceLabel = history.provenance.sourceRef ?? sourceKindName
        let effectiveNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try publish(
            slug: slug,
            skillDir: skillDir,
            note: (effectiveNote?.isEmpty == false) ? effectiveNote : "Forked from \(sourceKindName) (\(sourceLabel))",
            force: true
        )
    }

    /// Associates a local skill with a GitHub repository so it participates in upstream update checks, diffs, and 1-click updates.
    @discardableResult
    public func linkToGitHub(
        slug: String,
        repo: String,
        skillPath: String,
        treeHash: String?,
        exactMatch: Bool,
        skillDir: String
    ) throws -> SkillVersionSummary {
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let fp = SkillScanner.computeDirectoryFingerprint(at: resolvedDir)
        let now = PathUtils.isoTimestamp()
        let key = slug.lowercased()

        var index = loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        var dismissed = history.provenance.dismissedSourceRefs ?? []
        dismissed.removeAll { $0.caseInsensitiveCompare(repo) == .orderedSame }

        let installedHash: String?
        if exactMatch {
            installedHash = treeHash
        } else if let treeHash {
            // Distinct sentinel hash so skills older than GitHub HEAD immediately surface "Update available" + What Changed diff.
            installedHash = "linked-\(String(fp.contentHash.prefix(12)))"
            _ = treeHash
        } else {
            installedHash = nil
        }

        history.provenance.kind = .github
        history.provenance.sourceRef = repo
        history.provenance.skillPath = skillPath
        history.provenance.installedHash = installedHash
        history.provenance.installedContentHash = fp.contentHash
        history.provenance.upstreamHash = treeHash
        history.provenance.upstreamVersion = treeHash.map { String($0.prefix(7)) }
        history.provenance.upstreamUpdatedAt = exactMatch ? now : nil
        history.provenance.checkedAt = now
        history.provenance.isForked = false
        history.provenance.dismissedSourceRefs = dismissed.isEmpty ? nil : dismissed

        index.skills[key] = history
        try saveIndex(index)

        return status(for: slug, skillDir: resolvedDir)
    }

    /// Removes a GitHub repository association and returns the skill to local versioning.
    @discardableResult
    public func unlinkGitHub(
        slug: String,
        skillDir: String,
        rememberDismissal: Bool = true
    ) throws -> SkillVersionSummary {
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let key = slug.lowercased()
        var index = loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        var dismissed = history.provenance.dismissedSourceRefs ?? []
        if rememberDismissal, let prevRepo = history.provenance.sourceRef?.lowercased(), !prevRepo.isEmpty,
           !dismissed.contains(prevRepo) {
            dismissed.append(prevRepo)
        }
        history.provenance = SkillProvenance(
            kind: .local,
            dismissedSourceRefs: dismissed.isEmpty ? nil : dismissed
        )
        index.skills[key] = history
        try saveIndex(index)
        return status(for: slug, skillDir: resolvedDir)
    }

    /// Permanently dismisses a suggested GitHub repository for a skill so it won't be suggested again.
    public func dismissGitHubSuggestion(slug: String, repo: String) throws {
        let normalized = repo.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return }
        let key = slug.lowercased()
        var index = loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        var dismissed = history.provenance.dismissedSourceRefs ?? []
        if !dismissed.contains(normalized) {
            dismissed.append(normalized)
        }
        history.provenance.dismissedSourceRefs = dismissed
        index.skills[key] = history
        try saveIndex(index)
    }

    @discardableResult
    public func publish(
        slug: String,
        skillDir: String,
        note: String? = nil,
        semver: String? = nil,
        author: String? = nil,
        force: Bool = false
    ) throws -> SkillVersionRecord {
        let fm = FileManager.default
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedDir, isDirectory: &isDir), isDir.boolValue else {
            throw SkillVersionError.skillDirectoryMissing(skillDir)
        }
        let skillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        guard fm.fileExists(atPath: skillMdPath) else {
            throw SkillVersionError.skillMarkdownMissing(skillDir)
        }

        let key = slug.lowercased()
        var index = loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        let sortedVersions = history.versions.sorted { $0.versionNumber < $1.versionNumber }
        let latest = sortedVersions.last
        let activeBase = history.currentVersion.flatMap { num in
            sortedVersions.first { $0.versionNumber == num }
        } ?? latest

        let preFingerprint = SkillScanner.computeDirectoryFingerprint(at: resolvedDir)
        if !force, let base = activeBase, preFingerprint.contentHash == base.contentHash {
            throw SkillVersionError.noChangesSinceLastVersion(base.label)
        }

        let nextNumber = (latest?.versionNumber ?? 0) + 1
        let label = "v\(nextNumber)"

        let rawSkillMd = try String(contentsOfFile: skillMdPath, encoding: .utf8)
        let parsed = FrontmatterParser.parse(rawSkillMd)
        let existingDeclared = FrontmatterParser.extractVersion(from: parsed.data)

        let resolvedSemver: String
        if let explicit = semver?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            resolvedSemver = explicit
        } else if let existingDeclared, existingDeclared != activeBase?.semver, isSemverLike(existingDeclared) {
            resolvedSemver = existingDeclared
        } else {
            resolvedSemver = "\(nextNumber).0.0"
        }

        let updatedSkillMd = FrontmatterParser.upsertMetadataVersion(in: rawSkillMd, version: resolvedSemver)
        if updatedSkillMd != rawSkillMd {
            try ZipArchiveWriter.writeDataAtomically(Data(updatedSkillMd.utf8), to: skillMdPath)
        }

        let finalFingerprint = SkillScanner.computeDirectoryFingerprint(at: resolvedDir)
        let shortHash = String(finalFingerprint.contentHash.prefix(8))
        let versionsFolder = store.versionsDir(for: slug)
        try fm.createDirectory(atPath: versionsFolder, withIntermediateDirectories: true)
        let archiveFile = (versionsFolder as NSString).appendingPathComponent("\(label)-\(shortHash).zip")
        try ZipArchiveWriter.writeZip(fromDirectory: resolvedDir, to: archiveFile)

        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedAuthor = author?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? NSUserName()

        let record = SkillVersionRecord(
            versionNumber: nextNumber,
            label: label,
            semver: resolvedSemver,
            contentHash: finalFingerprint.contentHash,
            parentHash: activeBase?.contentHash,
            fileCount: finalFingerprint.fileCount,
            sizeBytes: finalFingerprint.sizeBytes,
            archivePath: PathUtils.toTilde(archiveFile, home: store.userHome),
            note: (cleanNote?.isEmpty == true) ? nil : cleanNote,
            author: resolvedAuthor.isEmpty ? nil : resolvedAuthor,
            publishedAt: PathUtils.isoTimestamp()
        )

        history.versions.append(record)
        history.currentVersion = nextNumber
        index.skills[key] = history
        try saveIndex(index)

        return record
    }

    @discardableResult
    public func restore(
        slug: String,
        versionQuery: String,
        skillDir: String
    ) throws -> SkillVersionRecord {
        let fm = FileManager.default
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let key = slug.lowercased()
        var index = loadIndex()
        guard var history = index.skills[key] else {
            throw SkillVersionError.versionNotFound(slug: slug, query: versionQuery)
        }
        guard let target = resolveVersion(query: versionQuery, in: history.versions) else {
            throw SkillVersionError.versionNotFound(slug: slug, query: versionQuery)
        }

        let archivePath = PathUtils.expandTilde(target.archivePath, home: store.userHome)
        guard fm.fileExists(atPath: archivePath) else {
            throw SkillVersionError.archiveMissing(target.archivePath)
        }

        // Silently back up unsaved draft edits before restoring so no work is ever lost.
        if fm.fileExists(atPath: resolvedDir) {
            let workingHash = SkillScanner.computeDirectoryFingerprint(at: resolvedDir).contentHash
            let currentRecord = history.currentVersion.flatMap { num in
                history.versions.first { $0.versionNumber == num }
            }
            if workingHash != target.contentHash && workingHash != currentRecord?.contentHash {
                let stamp = PathUtils.isoTimestamp()
                    .replacingOccurrences(of: ":", with: "-")
                    .replacingOccurrences(of: ".", with: "-")
                let backupPath = (store.backupsDir(for: slug) as NSString)
                    .appendingPathComponent("pre-restore-\(stamp)")
                try fm.createDirectory(atPath: store.backupsDir(for: slug), withIntermediateDirectories: true)
                try ShelfStore.copyDirectoryDereferencingSymlinks(from: resolvedDir, to: backupPath)
            }
        }

        let tempExtract = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("skillshelf-restore-\(UUID().uuidString)")
        defer { try? fm.removeItem(atPath: tempExtract) }
        try fm.createDirectory(atPath: tempExtract, withIntermediateDirectories: true)

        try extractZip(at: archivePath, to: tempExtract)

        let extractedSkillMd = (tempExtract as NSString).appendingPathComponent("SKILL.md")
        guard fm.fileExists(atPath: extractedSkillMd) else {
            throw SkillVersionError.archiveExtractionFailed("Extracted snapshot does not contain SKILL.md.")
        }

        // Replace directory contents in place (preserving `.git` and symlinks pointing to `resolvedDir`)
        try ShelfStore.replaceDirectoryContentsAtomically(at: resolvedDir, withStagedDirectory: tempExtract)

        history.currentVersion = target.versionNumber
        index.skills[key] = history
        try saveIndex(index)

        return target
    }

    public func diff(
        slug: String,
        skillDir: String,
        from: String? = nil,
        to: String? = nil
    ) throws -> SkillDiffResult {
        let key = slug.lowercased()
        let index = loadIndex()
        let history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let workingSkillMd = (resolvedDir as NSString).appendingPathComponent("SKILL.md")

        let tempDir = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("skillshelf-vdiff-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(atPath: tempDir) }
        try FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)

        let fromRecord: SkillVersionRecord
        if let from {
            guard let found = resolveVersion(query: from, in: history.versions) else {
                throw SkillVersionError.versionNotFound(slug: slug, query: from)
            }
            fromRecord = found
        } else {
            let sorted = history.versions.sorted { $0.versionNumber < $1.versionNumber }
            let base = history.currentVersion.flatMap { num in
                sorted.first { $0.versionNumber == num }
            } ?? sorted.last
            guard let base else {
                throw SkillVersionError.versionNotFound(slug: slug, query: "latest")
            }
            fromRecord = base
        }

        let fromText = try readSkillMarkdown(from: fromRecord)
        let fileA = (tempDir as NSString).appendingPathComponent("\(fromRecord.label)-SKILL.md")
        try fromText.write(toFile: fileA, atomically: true, encoding: .utf8)

        let fileB: String
        let labelB: String
        if let to {
            guard let toRecord = resolveVersion(query: to, in: history.versions) else {
                throw SkillVersionError.versionNotFound(slug: slug, query: to)
            }
            let toText = try readSkillMarkdown(from: toRecord)
            fileB = (tempDir as NSString).appendingPathComponent("\(toRecord.label)-SKILL.md")
            try toText.write(toFile: fileB, atomically: true, encoding: .utf8)
            labelB = toRecord.label
        } else {
            guard FileManager.default.fileExists(atPath: workingSkillMd) else {
                throw SkillVersionError.skillMarkdownMissing(skillDir)
            }
            fileB = workingSkillMd
            labelB = "Draft"
        }

        let triage = SkillTriage(store: store)
        var result = triage.computeDiff(fileA: fileA, fileB: fileB)
        result.fileA = "\(slug) (\(fromRecord.label))"
        result.fileB = "\(slug) (\(labelB))"
        return result
    }

    public func readSkillMarkdown(from record: SkillVersionRecord) throws -> String {
        let archivePath = PathUtils.expandTilde(record.archivePath, home: store.userHome)
        guard FileManager.default.fileExists(atPath: archivePath) else {
            throw SkillVersionError.archiveMissing(record.archivePath)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", archivePath, "SKILL.md"]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()

        // Drain stdout and stderr concurrently BEFORE waitUntilExit() to prevent 64 KB pipe deadlocks.
        final class DataBox: @unchecked Sendable { var data = Data() }
        let errBox = DataBox()
        let errGroup = DispatchGroup()
        errGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            errGroup.leave()
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        errGroup.wait()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            let err = String(data: errBox.data, encoding: .utf8) ?? "unzip failed"
            throw SkillVersionError.archiveExtractionFailed(err.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func resolveVersion(query: String, in versions: [SkillVersionRecord]) -> SkillVersionRecord? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed == "latest" {
            return versions.max(by: { $0.versionNumber < $1.versionNumber })
        }
        let numericString = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        if let num = Int(numericString), let match = versions.first(where: { $0.versionNumber == num }) {
            return match
        }
        if let match = versions.first(where: { $0.label.lowercased() == trimmed || $0.semver.lowercased() == trimmed }) {
            return match
        }
        return versions.first(where: { $0.contentHash.lowercased().hasPrefix(trimmed) })
    }

    private func extractZip(at archivePath: String, to destinationDir: String) throws {
        let zipData = try Data(contentsOf: URL(fileURLWithPath: archivePath))
        try ZipArchiveWriter.validateZipEntries(zipData)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-q", "-o", archivePath, "-d", destinationDir]
        let errPipe = Pipe()
        process.standardError = errPipe
        try process.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let err = String(data: errData, encoding: .utf8) ?? "unzip failed"
            throw SkillVersionError.archiveExtractionFailed(err.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if ZipArchiveWriter.containsSymlink(in: destinationDir) {
            throw SkillVersionError.archiveExtractionFailed("Snapshot archive contains disallowed symbolic links.")
        }
    }

    private func isSemverLike(_ value: String) -> Bool {
        let parts = value.split(separator: ".")
        return parts.count == 3 && parts.allSatisfy { Int($0) != nil }
    }
}
