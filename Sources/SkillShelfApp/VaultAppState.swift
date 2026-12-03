import AppKit
import Foundation
import Observation
import SkillShelfCore

public struct VaultPublishConflictState: Identifiable, Sendable {
    public let id = UUID()
    public let skill: Skill
    public let namespace: String
    public let slug: String
    public let note: String?
    public let info: VaultConflictInfo
    public let message: String
}

public enum VaultSkillCloudStatus: Equatable, Sendable {
    case localUnsynced
    case synced(namespace: String, slug: String, label: String)
    case localDraft(namespace: String, slug: String, baseLabel: String?)
    case updateAvailable(namespace: String, slug: String, currentLabel: String, remoteLabel: String)

    public var namespaceBadge: String? {
        switch self {
        case .localUnsynced:
            return nil
        case .synced(let ns, _, _),
             .localDraft(let ns, _, _),
             .updateAvailable(let ns, _, _, _):
            return ns
        }
    }

    public var statusText: String {
        switch self {
        case .localUnsynced:
            return "Local"
        case .synced(_, _, let label):
            return "Synced \(label)"
        case .localDraft(_, _, let base):
            return base.map { "Local draft · \($0)" } ?? "Local draft"
        case .updateAvailable(_, _, _, let remote):
            return "Team update \(remote) available"
        }
    }
}

/// Manages SkillVault cloud authentication, guided zero-terminal onboarding,
/// GitHub repo linking, unified Skill Sets / Packs, cloud harness tokens,
/// and per-skill publish/pull/conflict workflows for `SkillShelf.app`.
@MainActor
@Observable
public final class VaultAppState {
    private static let bannerDismissedKey = "skillshelf.vault.setupBannerDismissed"

    private struct CachedDirHash {
        let fingerprint: String
        let hash: String
    }

    private struct VaultLookupTables {
        var revision: Int = -1
        var lockedByFolder: [String: VaultLockSkillEntry] = [:]
        var lockedByBareSlug: [String: VaultLockSkillEntry] = [:]
        var syncedByFolder: [String: VaultSyncedSkillState] = [:]
        var syncedByBareSlug: [String: VaultSyncedSkillState] = [:]
        var externalByKey: [String: VaultLockSkillEntry] = [:]
    }

    public let client: VaultClient
    public var localState: VaultLocalState {
        didSet { vaultStateRevision &+= 1 }
    }
    public var me: VaultMeResponse? {
        didSet { vaultStateRevision &+= 1 }
    }
    public var profileLock: VaultProfileLockResponse? {
        didSet { vaultStateRevision &+= 1 }
    }
    public private(set) var vaultStateRevision: Int = 0
    private var busyDepth: Int = 0
    public var isBusy: Bool {
        get { busyDepth > 0 }
        set { busyDepth = newValue ? max(busyDepth, 1) : 0 }
    }
    private(set) public var hasCachedToken: Bool = false
    @ObservationIgnored private var canonicalHashCache: [String: CachedDirHash] = [:]
    @ObservationIgnored private var lookupTables = VaultLookupTables()
    @ObservationIgnored private var cachedSkillsShLockMtime: Date?
    @ObservationIgnored private var cachedSkillsShLockSize: UInt64?
    @ObservationIgnored private var cachedSkillsShSlugs: Set<String> = []
    @ObservationIgnored private var hasLoadedSkillsShSlugs: Bool = false
    public var lastError: String?
    public var lastNotice: String?
    public var pendingOAuthState: String?
    public var lastMintedHarnessToken: VaultMintedTokenResponse?
    public var harnessTokens: [String: VaultMintedTokenResponse] = [:]
    public var activeConflict: VaultPublishConflictState?
    public var showingAddPackSheet: Bool = false
    public var pendingPackInviteInput: String = ""
    public var showingSetupSheet: Bool = false
    public var setupBannerDismissed: Bool
    public var gitHubRepos: [VaultGitHubRepoCandidate] = []
    public var isLoadingGitHubRepos: Bool = false
    public var lastImportedSkillCount: Int = 0
    public var lastImportedSkills: [VaultImportedSkillBrief] = []
    public var lastLinkedRepoVisibility: String? = nil
    public var lastLinkedRepoCreated: Bool = false

    public var onSkillsChanged: (() async -> Void)?
    public var onVaultStateChanged: (() -> Void)?
    public var onSkillMigrated: ((_ oldId: String, _ newId: String) -> Void)?
    public var onToast: ((NotchToastPayload) -> Void)?

    public init(
        store: ShelfStore = ShelfStore(),
        client: VaultClient? = nil
    ) {
        let resolvedClient = client ?? VaultClient(store: store)
        self.client = resolvedClient
        self.localState = resolvedClient.loadLocalState()
        self.hasCachedToken = !(resolvedClient.activeToken() ?? "").isEmpty
        self.setupBannerDismissed = UserDefaults.standard.bool(forKey: Self.bannerDismissedKey)
    }

    private func beginBusy() {
        busyDepth += 1
    }

    private func endBusy() {
        busyDepth = max(0, busyDepth - 1)
    }

    /// Runs a multi-step async Vault batch while holding `busyDepth > 0` across every iteration.
    public func performBatch(_ operation: () async -> Void) async {
        beginBusy()
        defer { endBusy() }
        await operation()
    }

    public func refreshCachedToken() {
        hasCachedToken = !(client.activeToken() ?? "").isEmpty
    }

    public func invalidateHashCache() {
        canonicalHashCache.removeAll()
        hasLoadedSkillsShSlugs = false
        vaultStateRevision &+= 1
    }

    private func ensureLookupTables() -> VaultLookupTables {
        if lookupTables.revision == vaultStateRevision {
            return lookupTables
        }
        var tables = VaultLookupTables(revision: vaultStateRevision)
        if let lock = profileLock {
            for entry in lock.skills {
                if entry.isExternal {
                    tables.externalByKey[entry.folderName.lowercased()] = entry
                    tables.externalByKey[entry.slug.lowercased()] = entry
                } else {
                    tables.lockedByFolder[entry.folderName.lowercased()] = entry
                    if tables.lockedByBareSlug[entry.slug.lowercased()] == nil {
                        tables.lockedByBareSlug[entry.slug.lowercased()] = entry
                    }
                }
            }
        } else if let externals = localState.externalSkills {
            for entry in externals {
                tables.externalByKey[entry.folderName.lowercased()] = entry
                tables.externalByKey[entry.slug.lowercased()] = entry
            }
        }
        for (_, entry) in localState.syncedSkills where entry.origin != "external" {
            let folderLower = entry.folderName.lowercased()
            tables.syncedByFolder[folderLower] = entry
            if let bare = VaultNamespaceHelper.parseFolderName(folderLower)?.slug {
                if tables.syncedByBareSlug[bare] == nil {
                    tables.syncedByBareSlug[bare] = entry
                }
            } else if tables.syncedByBareSlug[folderLower] == nil {
                tables.syncedByBareSlug[folderLower] = entry
            }
        }
        lookupTables = tables
        return tables
    }

    public func fastExternalProfileEntry(matchingSlug slug: String) -> VaultLockSkillEntry? {
        ensureLookupTables().externalByKey[slug.lowercased()]
    }

    private func isSkillsShLockedSlug(_ slug: String) -> Bool {
        let lockPath = (client.store.userHome as NSString).appendingPathComponent(".agents/.skill-lock.json")
        let attrs = try? FileManager.default.attributesOfItem(atPath: lockPath)
        let mtime = attrs?[.modificationDate] as? Date
        let size = (attrs?[.size] as? NSNumber)?.uint64Value
        if !hasLoadedSkillsShSlugs || mtime != cachedSkillsShLockMtime || size != cachedSkillsShLockSize {
            let lock = SkillsShClient(store: client.store).loadLockfile()
            cachedSkillsShSlugs = Set(lock.skills.keys.map { $0.lowercased() })
            cachedSkillsShLockMtime = mtime
            cachedSkillsShLockSize = size
            hasLoadedSkillsShSlugs = true
        }
        return cachedSkillsShSlugs.contains(slug.lowercased())
    }

    /// Lightweight recursive `stat()`-only fingerprint (zero file content reads) matching
    /// `computeCanonicalContentHash`'s walk so edits inside subdirectories or sibling files
    /// immediately invalidate the cached SHA-256 hash.
    private static func computeDirectoryStatFingerprint(at rootDir: String) -> String {
        let fm = FileManager.default
        var parts: [String] = []
        var visitedDirs: Set<String> = [ShelfStore.resolveRealPath(rootDir)]

        func walk(_ current: String, relPrefix: String, depth: Int) {
            guard depth <= 8 else { return }
            guard let names = try? fm.contentsOfDirectory(atPath: current).sorted() else { return }
            for name in names {
                if name == ".DS_Store" || name == "__MACOSX" || name == ".git" { continue }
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
                    let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
                    let size = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
                    parts.append("\(rel)|\(mtime)|\(size)")
                }
            }
        }

        walk(rootDir, relPrefix: "", depth: 0)
        return parts.joined(separator: "\n")
    }

    public func cachedCanonicalHash(at resolvedDir: String) -> String {
        let canonical = URL(fileURLWithPath: resolvedDir).standardizedFileURL.path
        let fingerprint = Self.computeDirectoryStatFingerprint(at: canonical)
        if let cached = canonicalHashCache[canonical], cached.fingerprint == fingerprint {
            return cached.hash
        }
        let (computed, _) = VaultClient.computeCanonicalContentHash(at: canonical)
        canonicalHashCache[canonical] = CachedDirHash(
            fingerprint: fingerprint,
            hash: computed
        )
        return computed
    }

    private func notifyErrorToast(title: String, message: String) {
        onToast?(NotchToastPayload(
            title: title,
            subtitle: message,
            symbol: "exclamationmark.triangle.fill",
            isWarning: true
        ))
    }

    public var isSignedIn: Bool {
        guard hasCachedToken else { return false }
        return me != nil || localState.accountHandle != nil
    }

    public var baseUrl: String {
        if let envUrl = ProcessInfo.processInfo.environment["SKILLVAULT_URL"], !envUrl.isEmpty {
            return envUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let cleaned = localState.baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleaned.isEmpty || cleaned == VaultLocalState.legacyUnroutedCustomDomainUrl {
            return client.activeBaseUrl()
        }
        return cleaned
    }

    /// Returns the linked personal GitHub repo (`owner/repo`) ONLY when `namespace` is the user's
    /// personal namespace; org/team pack skills always display their own namespace instead.
    public func displayRepoOrNamespace(for namespace: String) -> String {
        let personalNs = (me?.personalNamespace?.slug ?? localState.accountHandle ?? activeDefaultNamespace).lowercased()
        if !personalNs.isEmpty,
           namespace.lowercased() == personalNs,
           let repo = localState.githubRepo,
           !repo.isEmpty
        {
            return repo
        }
        return namespace.isEmpty ? "SkillVault" : namespace
    }

    public var availableNamespaces: [String] {
        var list: [String] = []
        if let personal = me?.personalNamespace?.slug ?? localState.accountHandle {
            list.append(personal)
        }
        if let orgs = me?.organizations {
            for org in orgs where !list.contains(org.slug) {
                list.append(org.slug)
            }
        }
        return list
    }

    public var activeDefaultNamespace: String {
        localState.defaultNamespace
            ?? me?.personalNamespace?.slug
            ?? localState.accountHandle
            ?? ""
    }

    public var subscribedPacks: [VaultSubscribedPackState] {
        if let lock = profileLock {
            return lock.packs.map {
                VaultSubscribedPackState(
                    vaultId: $0.vaultId,
                    pinnedRelease: $0.pinnedRelease,
                    latestRelease: $0.latestRelease,
                    updateAvailable: $0.updateAvailable
                )
            }
        }
        return localState.subscribedPacks
    }

    public var packUpdateCount: Int {
        subscribedPacks.filter(\.hasUpdate).count
    }

    public var allProfileSkills: [VaultLockSkillEntry] {
        if let lock = profileLock {
            return lock.skills
        }
        var entries: [VaultLockSkillEntry] = localState.syncedSkills.values
            .filter { $0.origin != "external" }
            .map { synced in
                let parsed = VaultNamespaceHelper.parseFolderName(synced.folderName)
                let ns = parsed?.namespace ?? activeDefaultNamespace
                let slug = parsed?.slug ?? synced.folderName
                return VaultLockSkillEntry(
                    origin: "vault",
                    vaultId: synced.vaultId,
                    namespace: ns,
                    slug: slug,
                    folderName: synced.folderName,
                    skillId: synced.vaultId,
                    versionId: synced.label,
                    versionNumber: synced.versionNumber,
                    label: synced.label,
                    contentHash: synced.contentHash,
                    gitCommitSha: synced.gitCommitSha,
                    sourcePack: synced.sourcePack
                )
            }
        entries.append(contentsOf: localState.externalSkills ?? [])
        return entries
    }

    public var allProfileFolderNames: Set<String> {
        var names = Set(allProfileSkills.map { $0.folderName.lowercased() })
        for (key, value) in localState.syncedSkills where value.origin != "external" {
            names.insert(key.lowercased())
        }
        return names
    }

    public var vaultProfileSkills: [VaultLockSkillEntry] {
        allProfileSkills.filter { !$0.isExternal }
    }

    public var externalProfileSkills: [VaultLockSkillEntry] {
        if let lock = profileLock {
            return lock.skills.filter(\.isExternal)
        }
        return localState.externalSkills ?? []
    }

    public var externalUpdateCount: Int {
        externalProfileSkills.filter { $0.external?.updateAvailable == true }.count
    }

    public var totalCloudUpdateCount: Int {
        packUpdateCount + externalUpdateCount
    }

    /// Resolves upstream external descriptor for a `skills.sh` or un-forked third-party `GitHub` skill.
    public func externalTargetDescriptor(
        for skill: Skill,
        versionSummary: SkillVersionSummary
    ) -> VaultAddExternalSkillRequest? {
        guard versionSummary.provenance.isManagedUpstream else { return nil }

        let lockClient = SkillsShClient(store: client.store)
        if versionSummary.provenance.kind == .skillsSh,
           let lockEntry = lockClient.lockEntry(for: skill.slug)
        {
            if let repoSlug = lockEntry.githubRepoSlug {
                let parts = repoSlug.split(separator: "/").map(String.init)
                if parts.count == 2 {
                    return VaultAddExternalSkillRequest(
                        sourceKind: "skills_sh",
                        upstreamHost: "github",
                        owner: parts[0].lowercased(),
                        repo: parts[1].lowercased(),
                        skillPath: lockEntry.skillFolderPath,
                        slug: skill.slug.lowercased(),
                        trackMode: "auto"
                    )
                }
            }
            // .well-known hosted skills.sh entry
            let rawDomain = (lockEntry.sourceUrl ?? lockEntry.source)
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
            if !rawDomain.isEmpty, !rawDomain.contains("/"), rawDomain.contains(".") {
                return VaultAddExternalSkillRequest(
                    sourceKind: "skills_sh",
                    upstreamHost: "well_known",
                    owner: rawDomain,
                    repo: nil,
                    skillPath: lockEntry.skillFolderPath,
                    slug: skill.slug.lowercased(),
                    trackMode: "auto"
                )
            }
        }

        guard let sourceRef = versionSummary.provenance.sourceRef, !sourceRef.isEmpty else {
            return nil
        }

        if let repoSlug = SkillsShClient.normalizeGitHubRepoSlug(sourceRef) {
            let parts = repoSlug.split(separator: "/").map(String.init)
            guard parts.count == 2 else { return nil }
            let rawPath = (versionSummary.provenance.skillPath ?? "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let folderPath: String
            if rawPath.hasSuffix("/SKILL.md") {
                folderPath = String(rawPath.dropLast("/SKILL.md".count))
            } else if rawPath == "SKILL.md" {
                folderPath = ""
            } else {
                folderPath = rawPath
            }
            return VaultAddExternalSkillRequest(
                sourceKind: versionSummary.provenance.kind == .skillsSh ? "skills_sh" : "github_repo",
                upstreamHost: "github",
                owner: parts[0].lowercased(),
                repo: parts[1].lowercased(),
                skillPath: folderPath,
                slug: skill.slug.lowercased(),
                trackMode: "auto"
            )
        }

        // Fallback for .well-known provenance without lockfile entry
        let cleanedDomain = sourceRef
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .lowercased()
        if versionSummary.provenance.kind == .skillsSh,
           !cleanedDomain.isEmpty,
           !cleanedDomain.contains("/"),
           cleanedDomain.contains(".")
        {
            return VaultAddExternalSkillRequest(
                sourceKind: "skills_sh",
                upstreamHost: "well_known",
                owner: cleanedDomain,
                repo: nil,
                skillPath: versionSummary.provenance.skillPath,
                slug: skill.slug.lowercased(),
                trackMode: "auto"
            )
        }

        return nil
    }

    public func matchedExternalEntry(
        for skill: Skill,
        versionSummary: SkillVersionSummary
    ) -> VaultLockSkillEntry? {
        let externals = externalProfileSkills
        guard !externals.isEmpty else { return nil }

        if let descriptor = externalTargetDescriptor(for: skill, versionSummary: versionSummary) {
            let normPath = (descriptor.skillPath ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            if let exact = externals.first(where: { entry in
                guard let ext = entry.external else { return false }
                let entryPath = (ext.skillPath ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
                let sameRepo = (ext.repo ?? "").lowercased() == (descriptor.repo ?? "").lowercased()
                return ext.upstreamHost == descriptor.upstreamHost
                    && ext.owner.lowercased() == descriptor.owner.lowercased()
                    && sameRepo
                    && (entryPath == normPath || entry.slug.lowercased() == descriptor.slug.lowercased())
            }) {
                return exact
            }
        }

        let lowerSlug = skill.slug.lowercased()
        return externals.first(where: {
            $0.folderName.lowercased() == lowerSlug || $0.slug.lowercased() == lowerSlug
        })
    }

    public func toggleExternalSkillInCloudProfile(
        _ skill: Skill,
        versionSummary: SkillVersionSummary,
        include: Bool,
        trackMode: String = "auto"
    ) async -> Bool {
        guard isSignedIn else {
            lastError = VaultClientError.notSignedIn.localizedDescription
            return false
        }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            if include {
                guard var req = externalTargetDescriptor(for: skill, versionSummary: versionSummary) else {
                    lastError = "Could not determine upstream source for \(skill.name)."
                    notifyErrorToast(title: "Cloud Profile failed", message: lastError ?? "Unknown error")
                    return false
                }
                req.trackMode = trackMode
                let res = try await client.addExternalSkill(req, profile: localState.activeProfile)
                profileLock = res.lock
                localState = client.loadLocalState()
                onVaultStateChanged?()
                let idLabel = res.externalSkill?.vaultId ?? "\(req.owner)/\(req.slug)"
                lastNotice = "Added \(idLabel) to Cloud Profile."
                onToast?(NotchToastPayload(
                    title: "Added to Cloud Profile",
                    subtitle: "\(idLabel) · \(trackMode == "auto" ? "Auto-track" : "Pinned")",
                    symbol: "icloud.and.arrow.up.fill"
                ))
                return true
            } else {
                guard let existing = matchedExternalEntry(for: skill, versionSummary: versionSummary),
                      let extId = existing.external?.id
                else {
                    return true
                }
                let res = try await client.removeExternalSkill(id: extId, profile: localState.activeProfile)
                profileLock = res.lock
                localState = client.loadLocalState()
                onVaultStateChanged?()
                lastNotice = "Removed \(existing.vaultId) from Cloud Profile."
                onToast?(NotchToastPayload(
                    title: "Removed from Cloud Profile",
                    subtitle: existing.vaultId,
                    symbol: "icloud.slash"
                ))
                return true
            }
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Cloud Profile failed", message: error.localizedDescription)
            return false
        }
    }

    public func setExternalSkillTrackMode(id: String, trackMode: String) async -> Bool {
        guard isSignedIn else { return false }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let res = try await client.updateExternalSkill(
                id: id,
                trackMode: trackMode,
                profile: localState.activeProfile
            )
            profileLock = res.lock
            if trackMode == "auto", let updatedEntry = res.externalSkill, updatedEntry.external?.updateAvailable == false {
                let dest = ((client.store.userHome as NSString).appendingPathComponent(".agents/skills") as NSString)
                    .appendingPathComponent(updatedEntry.folderName)
                let diskHash = FileManager.default.fileExists(atPath: dest)
                    ? cachedCanonicalHash(at: dest)
                    : ""
                if !updatedEntry.contentHash.isEmpty && diskHash != updatedEntry.contentHash {
                    if let pulled = try? await client.pullExternalSkill(entry: updatedEntry) {
                        var state = client.loadLocalState()
                        state.syncedSkills[pulled.folderName] = VaultSyncedSkillState(
                            origin: "external",
                            vaultId: updatedEntry.vaultId,
                            folderName: updatedEntry.folderName,
                            versionNumber: updatedEntry.versionNumber,
                            label: updatedEntry.label,
                            contentHash: pulled.contentHash,
                            gitCommitSha: updatedEntry.gitCommitSha
                        )
                        state.updatedAt = PathUtils.isoTimestamp()
                        try? client.saveLocalState(state)
                        invalidateHashCache()
                        await onSkillsChanged?()
                    }
                }
            }
            localState = client.loadLocalState()
            onVaultStateChanged?()
            lastNotice = "Updated tracking to \(trackMode == "auto" ? "Auto-track" : "Pinned")."
            return true
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Update failed", message: error.localizedDescription)
            return false
        }
    }

    /// Downloads an external skill's cached archive to `~/.agents/skills/<folderName>` without
    /// advancing or unpinning its remote snapshot (used on a second Mac when the skill is missing locally).
    public func pullExternalSkillToDisk(_ entry: VaultLockSkillEntry) async -> Bool {
        guard isSignedIn else { return false }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let pulled = try await client.pullExternalSkill(entry: entry)
            var state = client.loadLocalState()
            state.syncedSkills[pulled.folderName] = VaultSyncedSkillState(
                origin: "external",
                vaultId: entry.vaultId,
                folderName: entry.folderName,
                versionNumber: entry.versionNumber,
                label: entry.label,
                contentHash: pulled.contentHash,
                gitCommitSha: entry.gitCommitSha
            )
            state.updatedAt = PathUtils.isoTimestamp()
            try? client.saveLocalState(state)
            localState = state
            invalidateHashCache()
            await onSkillsChanged?()
            lastNotice = "Downloaded \(entry.vaultId)."
            onToast?(NotchToastPayload(
                title: "Downloaded cloud skill",
                subtitle: entry.vaultId,
                symbol: "icloud.and.arrow.down.fill"
            ))
            return true
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Download failed", message: error.localizedDescription)
            return false
        }
    }

    public func applyExternalSkillUpdate(id: String, vaultId: String) async -> Bool {
        guard isSignedIn else { return false }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let res = try await client.updateExternalSkill(
                id: id,
                applyUpdate: true,
                profile: localState.activeProfile
            )
            profileLock = res.lock
            if let updatedEntry = res.externalSkill {
                let pulled = try await client.pullExternalSkill(entry: updatedEntry)
                var state = client.loadLocalState()
                state.syncedSkills[pulled.folderName] = VaultSyncedSkillState(
                    origin: "external",
                    vaultId: updatedEntry.vaultId,
                    folderName: updatedEntry.folderName,
                    versionNumber: updatedEntry.versionNumber,
                    label: updatedEntry.label,
                    contentHash: pulled.contentHash,
                    gitCommitSha: updatedEntry.gitCommitSha
                )
                state.updatedAt = PathUtils.isoTimestamp()
                try? client.saveLocalState(state)
            }
            localState = client.loadLocalState()
            invalidateHashCache()
            await onSkillsChanged?()
            lastNotice = "Updated \(vaultId)."
            onToast?(NotchToastPayload(
                title: "Cloud skill updated",
                subtitle: vaultId,
                symbol: "arrow.triangle.2.circlepath.circle.fill"
            ))
            return true
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Update failed", message: error.localizedDescription)
            return false
        }
    }

    public func removeExternalSkillFromProfile(id: String, vaultId: String) async -> Bool {
        guard isSignedIn else { return false }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let res = try await client.removeExternalSkill(id: id, profile: localState.activeProfile)
            profileLock = res.lock
            localState = client.loadLocalState()
            onVaultStateChanged?()
            lastNotice = "Removed \(vaultId) from Cloud Profile."
            return true
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Remove failed", message: error.localizedDescription)
            return false
        }
    }

    @discardableResult
    public func checkExternalUpdates(
        applyPinned: Bool = false,
        silent: Bool = false
    ) async -> VaultProfileUpdateResponse? {
        guard isSignedIn else { return nil }
        if !silent {
            beginBusy()
            lastError = nil
        }
        defer {
            if !silent { endBusy() }
        }

        do {
            let res = try await client.checkPackUpdates(
                profile: localState.activeProfile,
                pack: nil,
                apply: applyPinned,
                includeExternal: true
            )
            if let lock = try? await client.fetchProfileLock(profile: localState.activeProfile) {
                profileLock = lock
                localState = client.loadLocalState()
            }
            let extUpdates = res.externalUpdates ?? []
            let updatedIds = Set(extUpdates.filter { $0.status == "updated" }.map(\.vaultId))
            var pulledAny = false
            if !updatedIds.isEmpty, let lock = profileLock {
                for entry in lock.skills where entry.isExternal && updatedIds.contains(entry.vaultId) {
                    if let pulled = try? await client.pullExternalSkill(entry: entry) {
                        var state = client.loadLocalState()
                        state.syncedSkills[pulled.folderName] = VaultSyncedSkillState(
                            origin: "external",
                            vaultId: entry.vaultId,
                            folderName: entry.folderName,
                            versionNumber: entry.versionNumber,
                            label: entry.label,
                            contentHash: pulled.contentHash,
                            gitCommitSha: entry.gitCommitSha
                        )
                        state.updatedAt = PathUtils.isoTimestamp()
                        try? client.saveLocalState(state)
                        pulledAny = true
                    }
                }
            }
            localState = client.loadLocalState()
            if pulledAny {
                await onSkillsChanged?()
            } else {
                onVaultStateChanged?()
            }
            let autoUpdated = updatedIds.count
            let pinnedAvailable = extUpdates.filter { $0.status == "update_available" }.count
            if !silent {
                if autoUpdated > 0 && pinnedAvailable > 0 {
                    lastNotice = "\(autoUpdated) auto-updated · \(pinnedAvailable) pinned update(s) available."
                } else if autoUpdated > 0 {
                    lastNotice = "Updated \(autoUpdated) auto-tracked cloud skill\(autoUpdated == 1 ? "" : "s")."
                } else if pinnedAvailable > 0 {
                    lastNotice = "\(pinnedAvailable) pinned cloud update\(pinnedAvailable == 1 ? "" : "s") available."
                } else if res.packUpdates.isEmpty {
                    lastNotice = "Cloud Profile is up to date."
                } else {
                    lastNotice = "\(res.packUpdates.count) shared pack update(s) available."
                }
            }
            return res
        } catch {
            if !silent {
                lastError = error.localizedDescription
            }
            return nil
        }
    }

    public func dismissSetupBanner() {
        setupBannerDismissed = true
        UserDefaults.standard.set(true, forKey: Self.bannerDismissedKey)
    }

    // MARK: - Auth & Guided Setup

    public func updateBaseUrl(_ raw: String) {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !cleaned.isEmpty else { return }
        localState.baseUrl = cleaned
        localState.updatedAt = PathUtils.isoTimestamp()
        try? client.saveLocalState(localState)
    }

    public func setDefaultNamespace(_ ns: String) {
        let cleaned = ns.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty else { return }
        localState.defaultNamespace = cleaned
        localState.updatedAt = PathUtils.isoTimestamp()
        try? client.saveLocalState(localState)
    }

    public func startBrowserSignIn(baseUrl: String? = nil) {
        if let baseUrl, !baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateBaseUrl(baseUrl)
        }
        let state = UUID().uuidString
        pendingOAuthState = state
        lastError = nil
        guard let url = client.browserLoginURL(baseUrl: self.baseUrl, state: state) else {
            lastError = "Invalid SkillVault URL."
            return
        }
        NSWorkspace.shared.open(url)
        lastNotice = "Opened GitHub sign-in in your browser."
    }

    public func handleDeepLink(_ url: URL) async -> Bool {
        guard url.scheme?.lowercased() == "skillshelf",
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else {
            return false
        }

        let host = url.host?.lowercased() ?? ""

        // Deep link for shared Skill Set / Pack invite: skillshelf://pack?invite=svi_...
        if host == "pack" {
            if let invite = comps.queryItems?.first(where: { $0.name == "invite" })?.value, !invite.isEmpty {
                pendingPackInviteInput = invite
                showingAddPackSheet = true
                return true
            }
            if let pack = comps.queryItems?.first(where: { $0.name == "slug" || $0.name == "pack" })?.value, !pack.isEmpty {
                pendingPackInviteInput = pack
                showingAddPackSheet = true
                return true
            }
            return false
        }

        guard host == "auth",
              let code = comps.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.isEmpty
        else {
            return false
        }

        if let expectedState = pendingOAuthState {
            let incomingState = comps.queryItems?.first(where: { $0.name == "state" })?.value
            guard incomingState == expectedState else {
                lastError = "Sign-in state mismatch. Please try signing in again."
                return false
            }
        }
        pendingOAuthState = nil
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            _ = try await client.exchangeAuthCode(code, baseUrl: baseUrl)
            refreshCachedToken()
            await refreshStatus()
            await loadGitHubRepos()
            let handle = me?.user.handle ?? localState.accountHandle ?? "SkillVault"
            lastNotice = "Signed in as \(handle)."
            if !localState.repoLinked {
                showingSetupSheet = true
            }
            onToast?(NotchToastPayload(
                title: "GitHub connected",
                subtitle: "Signed in as \(handle)",
                symbol: "checkmark.icloud.fill"
            ))
            return true
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Sign-in failed", message: error.localizedDescription)
            return false
        }
    }

    public func signInWithToken(_ rawToken: String, baseUrl: String? = nil) async {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        if let baseUrl, !baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateBaseUrl(baseUrl)
        }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            try client.saveToken(token, baseUrl: self.baseUrl)
            refreshCachedToken()
            await refreshStatus()
            if lastError == nil {
                lastNotice = "Connected to SkillVault."
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func signOut() {
        do {
            try client.signOut()
            me = nil
            profileLock = nil
            lastMintedHarnessToken = nil
            harnessTokens = [:]
            gitHubRepos = []
            lastImportedSkills = []
            lastImportedSkillCount = 0
            lastLinkedRepoVisibility = nil
            lastLinkedRepoCreated = false
            localState = client.loadLocalState()
            refreshCachedToken()
            invalidateHashCache()
            onVaultStateChanged?()
            lastError = nil
            lastNotice = "Signed out of SkillVault."
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func refreshStatus(onlyIfMissingProfile: Bool = false) async {
        let hadSessionState = me != nil || profileLock != nil || localState.accountHandle != nil
        refreshCachedToken()
        guard hasCachedToken else {
            if hadSessionState {
                me = nil
                profileLock = nil
                lastMintedHarnessToken = nil
                harnessTokens = [:]
                gitHubRepos = []
                lastImportedSkills = []
                lastImportedSkillCount = 0
                lastLinkedRepoVisibility = nil
                lastLinkedRepoCreated = false
                invalidateHashCache()
            }
            localState = client.loadLocalState()
            if hadSessionState {
                onVaultStateChanged?()
            }
            return
        }
        if onlyIfMissingProfile && me != nil && profileLock != nil {
            return
        }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let status = try await client.loginStatus()
            me = status
            localState = client.loadLocalState()
            if let lock = try? await client.fetchProfileLock(profile: localState.activeProfile) {
                profileLock = lock
                localState = client.loadLocalState()
            }
            invalidateHashCache()
            onVaultStateChanged?()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func loadGitHubRepos() async {
        guard isSignedIn else { return }
        isLoadingGitHubRepos = true
        defer { isLoadingGitHubRepos = false }
        do {
            gitHubRepos = try await client.listGitHubRepos()
        } catch {
            // Keep existing list on transient error
        }
    }

    public func linkOrCreateGitHubRepo(
        repoName: String = "skillvault",
        owner: String? = nil,
        visibility: String = "private",
        create: Bool = true
    ) async -> Bool {
        let ns = activeDefaultNamespace
        guard !ns.isEmpty else {
            lastError = "Sign in first to link a GitHub repository."
            return false
        }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let res = try await client.linkOrCreateRepo(
                namespace: ns,
                owner: owner,
                repo: repoName,
                visibility: visibility,
                create: create,
                syncOnLink: !create
            )
            localState = client.loadLocalState()
            lastImportedSkills = res.importedSkills ?? []
            lastImportedSkillCount = lastImportedSkills.count
            lastLinkedRepoVisibility = res.githubVisibility ?? visibility
            lastLinkedRepoCreated = res.created ?? create
            let full = [res.githubOwner, res.githubRepo].compactMap { $0 }.joined(separator: "/")
            if lastImportedSkillCount > 0 {
                lastNotice = "Linked \(full) and imported \(lastImportedSkillCount) skill\(lastImportedSkillCount == 1 ? "" : "s")."
            } else {
                lastNotice = "\(res.created == true ? "Created" : "Linked") \(full) (\(res.githubVisibility ?? visibility))."
            }
            await refreshStatus()
            await onSkillsChanged?()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    /// True only for user-authored local skills (excludes built-in harness skills, plugins,
    /// project-scoped repo skills, third-party `skills.sh` installs, un-forked external GitHub skills,
    /// and skills already synced to SkillVault).
    public func isAuthoredUploadCandidate(_ skill: Skill, versionSummary: SkillVersionSummary) -> Bool {
        guard skill.invalid != true else { return false }
        guard skillCloudStatus(for: skill) == .localUnsynced else { return false }
        if GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: skill.realPath, storeKey: skill.store.key) {
            return false
        }
        if skill.store.category == .plugin || skill.store.category == .project {
            return false
        }
        let lowerPath = skill.realPath.lowercased()
        if lowerPath.contains("/plugins/") || lowerPath.contains("/builtin/") || lowerPath.contains("/superpowers/skills/") {
            return false
        }
        if versionSummary.provenance.kind == .skillsSh {
            return false
        }
        if versionSummary.provenance.kind == .github && versionSummary.provenance.isForked != true {
            return false
        }
        return true
    }

    public func publishSelectedLocalSkills(_ skills: [Skill]) async -> Int {
        beginBusy()
        defer { endBusy() }
        var count = 0
        for skill in skills {
            let ok = await publishSkill(
                skill,
                targetNamespace: activeDefaultNamespace,
                note: "Initial sync from SkillShelf",
                force: false,
                migrateIfLegacy: true
            )
            if ok {
                count += 1
            } else if activeConflict != nil {
                // Stop batch on first conflict so the conflict sheet is not overwritten by subsequent skills
                break
            }
        }
        if count > 0 {
            lastNotice = "Synced \(count) skill\(count == 1 ? "" : "s") to GitHub."
        }
        return count
    }

    // MARK: - Cloud Harnesses (Grok Bot, Claude Duet, Dot)

    public func mintCloudHarnessToken(name: String = "cloud-harness") async -> VaultMintedTokenResponse? {
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let profile = localState.activeProfile
            let minted = try await client.createScopedToken(
                name: name,
                scopes: ["read:profile:\(profile)"]
            )
            lastMintedHarnessToken = minted
            lastNotice = "Created read-only token for '\(name)'."
            return minted
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    public func ensureHarnessToken(for harnessKey: String, label: String) async -> VaultMintedTokenResponse? {
        if let existing = harnessTokens[harnessKey] {
            return existing
        }
        if let minted = await mintCloudHarnessToken(name: label.lowercased().replacingOccurrences(of: " ", with: "-")) {
            harnessTokens[harnessKey] = minted
            return minted
        }
        return nil
    }

    public func bootstrapCommand(tokenOverride: String? = nil) -> String {
        let token = tokenOverride ?? lastMintedHarnessToken?.token ?? "<SKILLVAULT_TOKEN>"
        return "SKILLVAULT_TOKEN=\(token) curl -sSL \(baseUrl)/bootstrap.sh | sh -s -- --profile \(localState.activeProfile) --target ~/.agents/skills"
    }

    public func mcpConfigSnippet(token: String) -> String {
        """
        {
          "mcpServers": {
            "skillvault": {
              "url": "\(mcpEndpointUrl)",
              "headers": {
                "Authorization": "Bearer \(token)"
              }
            }
          }
        }
        """
    }

    public var mcpEndpointUrl: String {
        "\(baseUrl)/mcp"
    }

    public func downloadSignedBundleToDownloads() async -> URL? {
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let bundle = try await client.createBundleUrl(profile: localState.activeProfile, ttlSeconds: 900)
            guard let url = URL(string: bundle.url) else { return nil }
            let (data, _) = try await client.session.data(from: url)
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: client.store.userHome).appendingPathComponent("Downloads")
            let fileURL = downloads.appendingPathComponent("skillvault-\(localState.activeProfile).zip")
            try data.write(to: fileURL, options: .atomic)
            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
            lastNotice = "Downloaded skillvault-\(localState.activeProfile).zip to Downloads."
            onToast?(NotchToastPayload(
                title: "Bundle downloaded",
                subtitle: "\(bundle.skillCount) skill(s) ready to upload",
                symbol: "arrow.down.doc.fill"
            ))
            return fileURL
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Download failed", message: error.localizedDescription)
            return nil
        }
    }

    // MARK: - Unified Skill Sets / Packs Subscriptions & 1-Click Share

    public func subscribePack(rawInput: String, pinned: Bool = false) async -> Bool {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        beginBusy()
        lastError = nil
        defer { endBusy() }

        var inviteToken: String?
        var packSlug: String?
        if let range = trimmed.range(of: "svi_[A-Za-z0-9_-]+", options: .regularExpression) {
            inviteToken = String(trimmed[range])
        } else if trimmed.contains("/") {
            packSlug = trimmed
        } else {
            inviteToken = trimmed
        }

        do {
            let res = try await client.subscribePack(
                pack: packSlug,
                inviteToken: inviteToken,
                profile: localState.activeProfile,
                pinned: pinned
            )
            profileLock = res.lock
            localState = client.loadLocalState()
            let report = try await client.syncProfileLock(profile: localState.activeProfile)
            localState = client.loadLocalState()
            invalidateHashCache()
            await onSkillsChanged?()
            lastNotice = "Added \(res.subscribedPack) · \(res.pinnedRelease) (\(report.synced.count) synced)."
            onToast?(NotchToastPayload(
                title: "Skill Set added",
                subtitle: "\(res.subscribedPack) · \(res.pinnedRelease)",
                symbol: "shippingbox.fill"
            ))
            return true
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Failed to add Skill Set", message: error.localizedDescription)
            return false
        }
    }

    public func sharePackToClipboard(_ packVaultId: String) async -> String? {
        let parts = packVaultId.split(separator: "/")
        guard parts.count == 2 else { return nil }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let res = try await client.sharePack(
                namespace: String(parts[0]),
                slug: String(parts[1])
            )
            let link = "skillshelf://pack?invite=\(res.inviteToken)"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
            lastNotice = "Copied share link for \(packVaultId)."
            onToast?(NotchToastPayload(
                title: "Share link copied",
                subtitle: "\(packVaultId) · paste to teammates",
                symbol: "link.circle.fill"
            ))
            return link
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Share failed", message: error.localizedDescription)
            return nil
        }
    }

    public func syncAndShareLocalSkillSet(_ set: SkillSet, allSkills: [Skill]) async -> String? {
        guard isSignedIn else {
            showingSetupSheet = true
            return nil
        }
        let ns = activeDefaultNamespace
        guard !ns.isEmpty else { return nil }

        beginBusy()
        lastError = nil
        defer { endBusy() }

        // Ensure each skill in the set is published under its namespace before building the pack
        let rankedSkills = allSkills.sorted {
            ShelfHierarchyAnalyzer.rankSkillCopy($0) < ShelfHierarchyAnalyzer.rankSkillCopy($1)
        }
        var refs: [String] = []
        for slug in set.skillSlugs {
            let matchedSkill = rankedSkills.first(where: { $0.slug.lowercased() == slug.lowercased() })
            if let skill = matchedSkill {
                let status = skillCloudStatus(for: skill)
                switch status {
                case .synced(let skillNs, let skillSlug, _),
                     .updateAvailable(let skillNs, let skillSlug, _, _):
                    refs.append("\(skillNs)/\(skillSlug)@default")
                case .localDraft(let skillNs, let skillSlug, _):
                    let ok = await publishSkill(
                        skill,
                        targetNamespace: skillNs,
                        note: "Shared in Skill Set \(set.name)",
                        force: false,
                        migrateIfLegacy: false
                    )
                    if ok {
                        refs.append("\(skillNs)/\(skillSlug)@default")
                    }
                case .localUnsynced:
                    let parsed = VaultNamespaceHelper.parseFolderName(skill.slug)
                    let targetNs = parsed?.namespace ?? ns
                    let rawSlug = parsed?.slug ?? skill.slug.lowercased()
                    let ok = await publishSkill(
                        skill,
                        targetNamespace: targetNs,
                        note: "Shared in Skill Set \(set.name)",
                        force: false,
                        migrateIfLegacy: parsed == nil
                    )
                    if ok {
                        refs.append("\(targetNs)/\(rawSlug)@default")
                    }
                }
            } else if let parsed = VaultNamespaceHelper.parseFolderName(slug),
                      allProfileFolderNames.contains(slug.lowercased())
            {
                refs.append("\(parsed.namespace)/\(parsed.slug)@default")
            }
        }
        guard !refs.isEmpty else {
            lastError = "Add at least one skill to '\(set.name)' before sharing."
            notifyErrorToast(title: "Share failed", message: lastError ?? "")
            return nil
        }

        let packSlug = set.name
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let safeSlug = packSlug.isEmpty ? "skill-set" : packSlug

        do {
            try await client.publishPackRelease(
                namespace: ns,
                slug: safeSlug,
                name: set.name,
                skills: refs,
                note: "Published from SkillShelf"
            )
            _ = try? await client.subscribePack(
                pack: "\(ns)/\(safeSlug)",
                profile: localState.activeProfile
            )
            profileLock = try? await client.fetchProfileLock(profile: localState.activeProfile)
            localState = client.loadLocalState()
            return await sharePackToClipboard("\(ns)/\(safeSlug)")
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Share failed", message: error.localizedDescription)
            return nil
        }
    }

    public func updateSubscribedPack(_ packVaultId: String? = nil) async {
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let updateRes = try await client.checkPackUpdates(
                profile: localState.activeProfile,
                pack: packVaultId,
                apply: true
            )
            let syncReport = try await client.syncProfileLock(profile: localState.activeProfile)
            profileLock = try? await client.fetchProfileLock(profile: localState.activeProfile)
            localState = client.loadLocalState()
            invalidateHashCache()
            await onSkillsChanged?()
            lastNotice = updateRes.hasUpdates
                ? "Updated (\(syncReport.synced.count) skill\(syncReport.synced.count == 1 ? "" : "s") synced)."
                : "Everything is up to date."
            onToast?(NotchToastPayload(
                title: "Skill Sets updated",
                subtitle: lastNotice ?? "",
                symbol: "arrow.triangle.2.circlepath.circle.fill"
            ))
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Update failed", message: error.localizedDescription)
        }
    }

    public func unsubscribePack(_ packVaultId: String) async {
        let parts = packVaultId.split(separator: "/")
        guard parts.count == 2 else { return }
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            try await client.unsubscribePack(
                namespace: String(parts[0]),
                slug: String(parts[1]),
                profile: localState.activeProfile
            )
            profileLock = try? await client.fetchProfileLock(profile: localState.activeProfile)
            localState = client.loadLocalState()
            onVaultStateChanged?()
            lastNotice = "Removed \(packVaultId)."
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Remove failed", message: error.localizedDescription)
        }
    }

    @discardableResult
    public func syncAllPinnedSkills() async -> VaultSyncReport? {
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let report = try await client.syncProfileLock(profile: localState.activeProfile)
            profileLock = try? await client.fetchProfileLock(profile: localState.activeProfile)
            localState = client.loadLocalState()
            invalidateHashCache()
            await onSkillsChanged?()
            lastNotice = "Synced \(report.synced.count) skill(s) (\(report.skipped.count) up to date)."
            onToast?(NotchToastPayload(
                title: "SkillVault synced",
                subtitle: lastNotice ?? "",
                symbol: "icloud.and.arrow.down.fill"
            ))
            return report
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Sync failed", message: error.localizedDescription)
            return nil
        }
    }

    // MARK: - Per-Skill Cloud Status, Publish, Pull & Conflict Resolution

    public func skillCloudStatus(for skill: Skill) -> VaultSkillCloudStatus {
        let lowerSlug = skill.slug.lowercased()
        let parsed = VaultNamespaceHelper.parseFolderName(skill.slug)
        let tables = ensureLookupTables()

        // Fast O(1) early exit: non-Vault skills (~95% of library) never touch the filesystem or .skill-lock.json.
        let candidateLocked: VaultLockSkillEntry?
        let candidateSynced: VaultSyncedSkillState?
        if parsed != nil {
            candidateLocked = tables.lockedByFolder[lowerSlug]
            candidateSynced = tables.syncedByFolder[lowerSlug]
        } else {
            candidateLocked = tables.lockedByFolder[lowerSlug] ?? tables.lockedByBareSlug[lowerSlug]
            candidateSynced = tables.syncedByFolder[lowerSlug] ?? tables.syncedByBareSlug[lowerSlug]
        }
        guard candidateSynced != nil || candidateLocked != nil else {
            return .localUnsynced
        }

        let resolvedDir = PathUtils.expandTilde(skill.realPath, home: client.store.userHome)
        let canonicalSkillDir = URL(fileURLWithPath: resolvedDir).standardizedFileURL.path

        let locked: VaultLockSkillEntry?
        let synced: VaultSyncedSkillState?
        let resolvedNamespace: String
        let resolvedSlug: String
        var computedWorkingHash: String?
        func workingHashValue() -> String {
            if let existing = computedWorkingHash { return existing }
            let computed = cachedCanonicalHash(at: resolvedDir)
            computedWorkingHash = computed
            return computed
        }

        if let parsed {
            locked = candidateLocked
            synced = candidateSynced
            resolvedNamespace = parsed.namespace
            resolvedSlug = parsed.slug
        } else {
            let agentsRoot = (client.store.userHome as NSString).appendingPathComponent(".agents/skills")
            let isBuiltInOrPlugin = GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: skill.realPath, storeKey: skill.store.key)
                || skill.store.category == .plugin
                || canonicalSkillDir.lowercased().contains("/plugins/")
                || canonicalSkillDir.lowercased().contains("/builtin/")
            let isProjectSkill = skill.store.category == .project
            let isSkillsShManaged = isSkillsShLockedSlug(skill.slug)
            let matchingSynced: VaultSyncedSkillState? = {
                guard let entry = candidateSynced else { return nil }
                if let savedPath = entry.localPath, !savedPath.isEmpty {
                    let expandedSaved = URL(fileURLWithPath: PathUtils.expandTilde(savedPath, home: client.store.userHome))
                        .standardizedFileURL.path
                    return expandedSaved == canonicalSkillDir ? entry : nil
                }
                let defaultNamespacedDir = URL(
                    fileURLWithPath: (agentsRoot as NSString).appendingPathComponent(entry.folderName)
                ).standardizedFileURL.path
                if FileManager.default.fileExists(atPath: defaultNamespacedDir) {
                    return defaultNamespacedDir == canonicalSkillDir ? entry : nil
                }
                // Never let a legacy syncedSkills entry with nil localPath hijack an unrelated project or skills.sh copy
                if isProjectSkill || isSkillsShManaged {
                    return nil
                }
                return entry
            }()
            let matchingLocked: VaultLockSkillEntry? = {
                guard let match = candidateLocked else { return nil }
                // If syncedSkills already binds this vault skill to a different explicit localPath, do not claim this copy
                if let boundEntry = tables.syncedByFolder[match.folderName.lowercased()],
                   let boundPath = boundEntry.localPath,
                   !boundPath.isEmpty
                {
                    let expandedBound = URL(fileURLWithPath: PathUtils.expandTilde(boundPath, home: client.store.userHome))
                        .standardizedFileURL.path
                    if expandedBound != canonicalSkillDir {
                        return nil
                    }
                }
                // Avoid claiming an unrelated project/built-in/plugin/skills.sh skill via bare-slug fallback,
                // UNLESS its content hash matches the cloud snapshot verbatim (e.g. a personal skill also listed in .skill-lock.json).
                let globalNamespacedDir = URL(
                    fileURLWithPath: (agentsRoot as NSString).appendingPathComponent(match.folderName)
                ).standardizedFileURL.path
                if FileManager.default.fileExists(atPath: globalNamespacedDir),
                   globalNamespacedDir != canonicalSkillDir,
                   matchingSynced == nil
                {
                    return nil
                }
                if matchingSynced == nil {
                    if isBuiltInOrPlugin || isProjectSkill {
                        return nil
                    }
                    let exactHashMatch = !match.contentHash.isEmpty && workingHashValue() == match.contentHash
                    if isSkillsShManaged && !exactHashMatch {
                        return nil
                    }
                    let globalBareDir = URL(
                        fileURLWithPath: (agentsRoot as NSString).appendingPathComponent(lowerSlug)
                    ).standardizedFileURL.path
                    if canonicalSkillDir != globalNamespacedDir && canonicalSkillDir != globalBareDir && !exactHashMatch {
                        return nil
                    }
                }
                return match
            }()
            synced = matchingSynced
            locked = matchingLocked
            guard synced != nil || locked != nil else {
                return .localUnsynced
            }
            if let synced, let syncedParsed = VaultNamespaceHelper.parseFolderName(synced.folderName) {
                resolvedNamespace = syncedParsed.namespace
                resolvedSlug = syncedParsed.slug
            } else if let locked {
                resolvedNamespace = locked.namespace
                resolvedSlug = locked.slug
            } else {
                resolvedNamespace = activeDefaultNamespace
                resolvedSlug = lowerSlug
            }
        }

        let workingHash = workingHashValue()

        if let locked, let synced, locked.versionNumber > synced.versionNumber {
            return .updateAvailable(
                namespace: resolvedNamespace,
                slug: resolvedSlug,
                currentLabel: synced.label,
                remoteLabel: locked.label
            )
        }

        // Live server lockfile is authoritative: if disk matches the cloud hash verbatim, it is synced
        // even if local vault.json still holds an older cached contentHash.
        if let locked, !locked.contentHash.isEmpty, locked.contentHash == workingHash {
            return .synced(namespace: resolvedNamespace, slug: resolvedSlug, label: locked.label)
        }

        if let synced {
            if synced.contentHash == workingHash {
                return .synced(namespace: resolvedNamespace, slug: resolvedSlug, label: synced.label)
            }
            return .localDraft(namespace: resolvedNamespace, slug: resolvedSlug, baseLabel: synced.label)
        }

        if let locked {
            return .localDraft(namespace: resolvedNamespace, slug: resolvedSlug, baseLabel: locked.label)
        }

        return .localUnsynced
    }

    public func publishSkill(
        _ skill: Skill,
        targetNamespace: String? = nil,
        note: String? = nil,
        force: Bool = false,
        migrateIfLegacy: Bool = true
    ) async -> Bool {
        guard isSignedIn else {
            lastError = VaultClientError.notSignedIn.localizedDescription
            notifyErrorToast(title: "Not signed in", message: lastError ?? "")
            return false
        }

        beginBusy()
        lastError = nil
        defer { endBusy() }

        let parsed = VaultNamespaceHelper.parseFolderName(skill.slug)
        let ns = (targetNamespace?.isEmpty == false ? targetNamespace : nil)
            ?? parsed?.namespace
            ?? activeDefaultNamespace
        guard !ns.isEmpty else {
            lastError = "Choose a default namespace in Settings → SkillVault."
            notifyErrorToast(title: "Publish failed", message: lastError ?? "")
            return false
        }

        let rawSlug = parsed?.slug ?? skill.slug.lowercased()
        let dirToPublish = PathUtils.expandTilde(skill.realPath, home: client.store.userHome)

        // Defer legacy folder migration until AFTER the upload succeeds so offline/401/409 failures
        // never mutate the local filesystem or break symlinks.
        let globalAgentsRoot = URL(
            fileURLWithPath: (client.store.userHome as NSString).appendingPathComponent(".agents/skills")
        ).standardizedFileURL.path
        let normalizedPublishDir = URL(fileURLWithPath: dirToPublish).standardizedFileURL.path
        let isDirectChildOfGlobalAgents = ((normalizedPublishDir as NSString).deletingLastPathComponent == globalAgentsRoot)
        let shouldMigrateAfterSuccess = (parsed == nil && migrateIfLegacy && isDirectChildOfGlobalAgents)

        let targetFolder = VaultNamespaceHelper.folderName(namespace: ns, slug: rawSlug)
        let baseSyncedHash: String? = {
            if force { return nil }
            let syncedEntry = localState.syncedSkills[targetFolder]
            return syncedEntry?.origin == "external" ? nil : syncedEntry?.contentHash
        }()

        func finalizeDeferredMigrationIfNeeded() {
            guard shouldMigrateAfterSuccess else { return }
            if let migrated = try? VaultNamespaceHelper.migrateLegacySkillToNamespaced(
                slug: skill.slug,
                namespace: ns,
                store: client.store,
                stampVaultMetadata: false
            ) {
                let newId = PathUtils.sha1Prefix(ShelfStore.resolveRealPath(migrated.newPath), length: 16)
                var updatedState = client.loadLocalState()
                if var entry = updatedState.syncedSkills[targetFolder] {
                    entry.localPath = nil
                    updatedState.syncedSkills[targetFolder] = entry
                    updatedState.updatedAt = PathUtils.isoTimestamp()
                    try? client.saveLocalState(updatedState)
                    localState = updatedState
                }
                // Notify selection remap BEFORE onSkillsChanged so ensureValidSelection retains newId
                onSkillMigrated?(skill.id, newId)
            }
        }

        do {
            let published = try await client.publishVersion(
                skillDir: dirToPublish,
                slug: rawSlug,
                namespace: ns,
                note: note,
                parentHashOverride: baseSyncedHash,
                force: force
            )
            localState = client.loadLocalState()
            if let lock = try? await client.fetchProfileLock(profile: localState.activeProfile) {
                profileLock = lock
                localState = client.loadLocalState()
            }
            finalizeDeferredMigrationIfNeeded()
            activeConflict = nil
            invalidateHashCache()
            await onSkillsChanged?()
            onVaultStateChanged?()
            lastNotice = "Published \(published.skill.vaultId) · \(published.version.label)."
            onToast?(NotchToastPayload(
                title: "Published to SkillVault",
                subtitle: "\(published.skill.vaultId) · \(published.version.label)",
                symbol: "icloud.and.arrow.up.fill"
            ))
            return true
        } catch VaultClientError.duplicateContent(let latestLabel, _) {
            // Local files already match the remote snapshot; reconcile local syncedSkills so UI stops showing pending.
            let (workingHash, _) = VaultClient.computeCanonicalContentHash(at: dirToPublish)
            let locked = profileLock?.skills.first(where: { !$0.isExternal && $0.folderName.lowercased() == targetFolder.lowercased() })
            let label = latestLabel ?? locked?.label ?? "v1"
            let verNum = locked?.versionNumber ?? Int(label.lowercased().replacingOccurrences(of: "v", with: "")) ?? 1
            let defaultAgentsDest = ((client.store.userHome as NSString).appendingPathComponent(".agents/skills") as NSString)
                .appendingPathComponent(targetFolder)
            let storedLocalPath: String? = URL(fileURLWithPath: dirToPublish).standardizedFileURL.path
                == URL(fileURLWithPath: defaultAgentsDest).standardizedFileURL.path
                ? nil
                : PathUtils.toTilde(dirToPublish, home: client.store.userHome)
            var state = client.loadLocalState()
            state.syncedSkills[targetFolder] = VaultSyncedSkillState(
                origin: "vault",
                vaultId: VaultNamespaceHelper.vaultId(namespace: ns, slug: rawSlug),
                folderName: targetFolder,
                versionNumber: verNum,
                label: label,
                contentHash: workingHash,
                gitCommitSha: locked?.gitCommitSha,
                sourcePack: locked?.sourcePack,
                localPath: storedLocalPath
            )
            state.updatedAt = PathUtils.isoTimestamp()
            try? client.saveLocalState(state)
            localState = state
            finalizeDeferredMigrationIfNeeded()
            activeConflict = nil
            invalidateHashCache()
            await onSkillsChanged?()
            onVaultStateChanged?()
            lastNotice = "Already up to date (\(label))."
            return true
        } catch VaultClientError.conflict(let info, let message) {
            activeConflict = VaultPublishConflictState(
                skill: skill,
                namespace: ns,
                slug: rawSlug,
                note: note,
                info: info,
                message: message
            )
            return false
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Publish failed", message: error.localizedDescription)
            return false
        }
    }

    public func pullSkill(
        namespace: String,
        slug: String,
        version: String = "default",
        targetDirOverride explicitTargetDir: String? = nil
    ) async -> Bool {
        beginBusy()
        lastError = nil
        defer { endBusy() }

        do {
            let folderName = VaultNamespaceHelper.folderName(namespace: namespace, slug: slug)
            let locked = profileLock?.skills.first(where: {
                !$0.isExternal && $0.folderName.lowercased() == folderName.lowercased()
            })
            let prevSynced = localState.syncedSkills[folderName]
            let targetDirOverride: String? = {
                if let explicitTargetDir, !explicitTargetDir.isEmpty {
                    let expanded = PathUtils.expandTilde(explicitTargetDir, home: client.store.userHome)
                    if FileManager.default.fileExists(atPath: expanded),
                       !VaultClient.isProtectedNonOverwritePath(expanded, home: client.store.userHome)
                    {
                        return expanded
                    }
                }
                if let savedPath = prevSynced?.localPath, !savedPath.isEmpty {
                    let expanded = PathUtils.expandTilde(savedPath, home: client.store.userHome)
                    if FileManager.default.fileExists(atPath: expanded),
                       !VaultClient.isProtectedNonOverwritePath(expanded, home: client.store.userHome)
                    {
                        return expanded
                    }
                }
                return nil
            }()

            // For "default"/"latest", query the live server first so Revert/Conflict Pull never downloads a stale cached profileLock version
            var resolvedLabel = version
            var resolvedNumber: Int?
            var resolvedExpectedHash: String?
            if version == "default" || version == "latest" {
                if let detail = try? await client.fetchSkill(namespace: namespace, slug: slug),
                   let latest = detail.latestVersion
                {
                    resolvedLabel = latest.label
                    resolvedNumber = latest.versionNumber
                    resolvedExpectedHash = latest.contentHash
                } else if let locked {
                    resolvedLabel = locked.label
                    resolvedNumber = locked.versionNumber
                    resolvedExpectedHash = locked.contentHash
                }
            } else if let locked, locked.label == version {
                resolvedNumber = locked.versionNumber
                resolvedExpectedHash = locked.contentHash
            }
            let finalVersionNumber = resolvedNumber
                ?? Int(resolvedLabel.lowercased().replacingOccurrences(of: "v", with: "").split(separator: ".").first ?? "")
                ?? prevSynced?.versionNumber
                ?? 1

            let pulled = try await client.pullSkillVersion(
                namespace: namespace,
                slug: slug,
                version: resolvedLabel,
                expectedContentHash: resolvedExpectedHash,
                targetDirOverride: targetDirOverride
            )
            let defaultAgentsDest = ((client.store.userHome as NSString).appendingPathComponent(".agents/skills") as NSString)
                .appendingPathComponent(pulled.folderName)
            let finalLocalPath: String? = {
                guard let override = targetDirOverride else { return nil }
                let normOverride = URL(fileURLWithPath: override).standardizedFileURL.path
                let normDefault = URL(fileURLWithPath: defaultAgentsDest).standardizedFileURL.path
                return normOverride == normDefault ? nil : PathUtils.toTilde(override, home: client.store.userHome)
            }()
            var state = client.loadLocalState()
            state.syncedSkills[pulled.folderName] = VaultSyncedSkillState(
                origin: "vault",
                vaultId: pulled.vaultId,
                folderName: pulled.folderName,
                versionNumber: finalVersionNumber,
                label: resolvedLabel,
                contentHash: pulled.contentHash,
                gitCommitSha: locked?.gitCommitSha ?? prevSynced?.gitCommitSha,
                sourcePack: locked?.sourcePack ?? prevSynced?.sourcePack,
                localPath: finalLocalPath
            )
            state.updatedAt = PathUtils.isoTimestamp()
            try? client.saveLocalState(state)
            localState = state
            activeConflict = nil
            invalidateHashCache()
            await onSkillsChanged?()
            onVaultStateChanged?()
            lastNotice = "Pulled \(pulled.vaultId) · \(resolvedLabel)."
            onToast?(NotchToastPayload(
                title: "Pulled from SkillVault",
                subtitle: "\(pulled.vaultId) · \(resolvedLabel)",
                symbol: "icloud.and.arrow.down.fill"
            ))
            return true
        } catch {
            lastError = error.localizedDescription
            notifyErrorToast(title: "Pull failed", message: error.localizedDescription)
            return false
        }
    }

    public func forkConflictToPersonal(_ conflict: VaultPublishConflictState) async -> Bool {
        guard let personalNs = me?.personalNamespace?.slug ?? localState.accountHandle,
              !personalNs.isEmpty
        else {
            lastError = "No personal namespace found."
            return false
        }
        guard conflict.namespace.lowercased() != personalNs.lowercased() else {
            lastError = "Already in your personal namespace (\(personalNs)). Choose Keep mine or Pull instead."
            return false
        }
        // Clone the local working copy into ~/.agents/skills/<personalNs>--<slug> so the fork has a clean folder
        let agentsDir = (client.store.userHome as NSString).appendingPathComponent(".agents/skills")
        let targetFolder = VaultNamespaceHelper.folderName(namespace: personalNs, slug: conflict.slug)
        let targetPath = (agentsDir as NSString).appendingPathComponent(targetFolder)
        let sourcePath = PathUtils.expandTilde(conflict.skill.realPath, home: client.store.userHome)
        var skillToPublish = conflict.skill
        if URL(fileURLWithPath: sourcePath).standardizedFileURL.path
            != URL(fileURLWithPath: targetPath).standardizedFileURL.path
        {
            do {
                let fm = FileManager.default
                try fm.createDirectory(atPath: agentsDir, withIntermediateDirectories: true)
                if fm.fileExists(atPath: targetPath) {
                    try fm.removeItem(atPath: targetPath)
                }
                try ShelfStore.copyDirectoryDereferencingSymlinks(from: sourcePath, to: targetPath)
                skillToPublish.slug = targetFolder
                skillToPublish.realPath = targetPath
            } catch {
                lastError = "Failed to prepare personal fork: \(error.localizedDescription)"
                return false
            }
        }
        return await publishSkill(
            skillToPublish,
            targetNamespace: personalNs,
            note: conflict.note ?? "Forked from \(conflict.namespace)/\(conflict.slug)",
            force: true,
            migrateIfLegacy: false
        )
    }

    public func skillFolderNames(forPack packVaultId: String) -> Set<String> {
        if let lock = profileLock {
            return Set(lock.skills.filter { $0.sourcePack == packVaultId }.map(\.folderName))
        }
        return Set(localState.syncedSkills.values.filter { $0.sourcePack == packVaultId }.map(\.folderName))
    }
}
