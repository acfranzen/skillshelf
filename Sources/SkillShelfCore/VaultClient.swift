import Foundation
import CryptoKit

public struct VaultPulledSkill: Sendable, Hashable {
    public var vaultId: String
    public var folderName: String
    public var destinationPath: String
    public var versionLabel: String
    public var contentHash: String
    public var backedUpDraftPath: String?
}

public struct VaultSyncReport: Sendable, Hashable {
    public var profile: String
    public var lockRevision: Int
    public var synced: [String]
    public var skipped: [String]
    public var pruned: [String]
}

/// Native macOS URLSession client for SkillVault Cloudflare Workers API.
/// Zero Node.js dependency; shares `~/.skillemetry/shelf/vault.json` & Keychain token storage.
public struct VaultClient: Sendable {
    public let store: ShelfStore
    public let tokenStore: any VaultTokenStore
    public let session: URLSession

    public init(
        store: ShelfStore = ShelfStore(),
        tokenStore: any VaultTokenStore = KeychainVaultTokenStore(),
        session: URLSession = .shared
    ) {
        self.store = store
        self.tokenStore = tokenStore
        self.session = session
    }

    // MARK: - Local State & Credentials

    public func loadLocalState() -> VaultLocalState {
        let fm = FileManager.default
        if fm.fileExists(atPath: store.vaultStatePath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: store.vaultStatePath)),
           let decoded = try? JSONDecoder().decode(VaultLocalState.self, from: data)
        {
            return decoded
        }
        // Seed baseUrl/handle from CLI credentials if present
        if let creds = loadCLICredentialsFile() {
            return VaultLocalState(
                baseUrl: creds.baseUrl,
                accountHandle: creds.handle,
                defaultNamespace: creds.namespace ?? creds.handle
            )
        }
        return VaultLocalState()
    }

    public func saveLocalState(_ state: VaultLocalState) throws {
        try store.ensureDirs()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(state)
        try ZipArchiveWriter.writeDataAtomically(data, to: store.vaultStatePath)
    }

    public func loadCLICredentialsFile() -> VaultCredentialsFile? {
        guard FileManager.default.fileExists(atPath: store.vaultCredentialsPath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: store.vaultCredentialsPath)),
              let decoded = try? JSONDecoder().decode(VaultCredentialsFile.self, from: data)
        else { return nil }
        return decoded
    }

    public func activeToken() -> String? {
        if let envToken = ProcessInfo.processInfo.environment["SKILLVAULT_TOKEN"], !envToken.isEmpty {
            return envToken
        }
        if let kc = tokenStore.loadToken(account: "default"), !kc.isEmpty {
            return kc
        }
        return loadCLICredentialsFile()?.token
    }

    public func activeBaseUrl() -> String {
        if let envUrl = ProcessInfo.processInfo.environment["SKILLVAULT_URL"], !envUrl.isEmpty {
            return envUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        let state = loadLocalState()
        let cleaned = state.baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if cleaned == VaultLocalState.legacyUnroutedCustomDomainUrl {
            if let credsUrl = loadCLICredentialsFile()?.baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
               !credsUrl.isEmpty,
               credsUrl != VaultLocalState.legacyUnroutedCustomDomainUrl
            {
                return credsUrl
            }
            return VaultLocalState.defaultServiceBaseUrl
        }
        return cleaned.isEmpty ? VaultLocalState.defaultServiceBaseUrl : cleaned
    }

    /// Returns `true` for vendor/built-in harness folders, plugin caches, or git-tracked project
    /// skill directories that SkillVault must never overwrite in place or move to quarantine.
    public static func isProtectedNonOverwritePath(_ path: String, home: String) -> Bool {
        let expanded = PathUtils.expandTilde(path, home: home)
        let lexicalPath = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let resolvedPath = ShelfStore.resolveRealPath(lexicalPath)

        let lexicalHome = URL(fileURLWithPath: home).standardizedFileURL.path
        let resolvedHome = ShelfStore.resolveRealPath(lexicalHome)

        let sharedRoots: Set<String> = [
            URL(fileURLWithPath: (lexicalHome as NSString).appendingPathComponent(".agents/skills")).standardizedFileURL.path,
            URL(fileURLWithPath: (resolvedHome as NSString).appendingPathComponent(".agents/skills")).standardizedFileURL.path,
            URL(fileURLWithPath: (lexicalHome as NSString).appendingPathComponent(".config/agents/skills")).standardizedFileURL.path,
            URL(fileURLWithPath: (resolvedHome as NSString).appendingPathComponent(".config/agents/skills")).standardizedFileURL.path
        ]
        let stopDirs: Set<String> = sharedRoots.union([lexicalHome, resolvedHome, "/"])

        let fm = FileManager.default

        func checkCandidate(_ candidate: String) -> Bool {
            if GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: candidate, storeKey: "") {
                return true
            }
            let lower = candidate.lowercased()
            if lower.contains("/plugins/") || lower.contains("/marketplaces/") {
                return true
            }
            // Start the `.git` walk at `candidate` itself so standalone git-tracked skill folders are protected too.
            var cursor = candidate
            while !cursor.isEmpty && !stopDirs.contains(cursor) {
                let gitEntry = (cursor as NSString).appendingPathComponent(".git")
                if fm.fileExists(atPath: gitEntry) || ShelfStore.isSymbolicLink(atPath: gitEntry) {
                    return true
                }
                let parent = (cursor as NSString).deletingLastPathComponent
                if parent == cursor { break }
                cursor = parent
            }
            return false
        }

        return checkCandidate(lexicalPath) || checkCandidate(resolvedPath)
    }

    public func saveToken(_ token: String, baseUrl: String? = nil) throws {
        try tokenStore.saveToken(token, account: "default")
        if let baseUrl {
            var state = loadLocalState()
            state.baseUrl = baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            state.updatedAt = PathUtils.isoTimestamp()
            try saveLocalState(state)
        }
    }

    public func signOut() throws {
        try tokenStore.deleteToken(account: "default")
        let fm = FileManager.default
        if fm.fileExists(atPath: store.vaultCredentialsPath) || ShelfStore.isSymbolicLink(atPath: store.vaultCredentialsPath) {
            try fm.removeItem(atPath: store.vaultCredentialsPath)
        }
        var state = loadLocalState()
        state.accountHandle = nil
        state.defaultNamespace = nil
        state.repoLinked = false
        state.githubRepo = nil
        state.subscribedPacks = []
        state.syncedSkills = [:]
        state.externalSkills = nil
        state.updatedAt = PathUtils.isoTimestamp()
        try saveLocalState(state)
    }

    // MARK: - Auth & Deep Link Flow

    public func browserLoginURL(
        baseUrl: String? = nil,
        state: String = UUID().uuidString
    ) -> URL? {
        let base = (baseUrl ?? activeBaseUrl()).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: "\(base)/auth/login") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "redirect_uri", value: "skillshelf://auth"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "client", value: "SkillShelf.app")
        ]
        return components.url
    }

    public func exchangeAuthCode(_ code: String, baseUrl: String? = nil) async throws -> VaultAuthExchangeResponse {
        let base = (baseUrl ?? activeBaseUrl()).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let res: VaultAuthExchangeResponse = try await requestJSON(
            method: "POST",
            path: "/auth/exchange",
            baseUrlOverride: base,
            requireAuth: false,
            body: ["code": code]
        )
        try saveToken(res.token, baseUrl: base)
        return res
    }

    public func loginStatus() async throws -> VaultMeResponse {
        let me: VaultMeResponse = try await requestJSON(method: "GET", path: "/v1/me")
        var state = loadLocalState()
        let previousHandle = state.accountHandle
        state.baseUrl = activeBaseUrl()
        state.accountHandle = me.user.handle
        if previousHandle != me.user.handle || state.defaultNamespace == nil {
            state.defaultNamespace = me.personalNamespace?.slug ?? me.user.handle
        }
        state.repoLinked = me.personalNamespace?.storageMode == "github"
        if let owner = me.personalNamespace?.githubOwner, !owner.isEmpty,
           let repo = me.personalNamespace?.githubRepo, !repo.isEmpty {
            state.githubRepo = "\(owner)/\(repo)"
        } else {
            state.githubRepo = nil
        }
        state.updatedAt = PathUtils.isoTimestamp()
        try? saveLocalState(state)
        return me
    }

    public func listGitHubRepos() async throws -> [VaultGitHubRepoCandidate] {
        struct Wrapper: Codable { let repos: [VaultGitHubRepoCandidate] }
        let res: Wrapper = try await requestJSON(method: "GET", path: "/v1/github/repos")
        return res.repos
    }

    public func linkOrCreateRepo(
        namespace: String,
        owner: String? = nil,
        repo: String = "skillvault",
        visibility: String = "private",
        create: Bool = true,
        syncOnLink: Bool? = nil
    ) async throws -> VaultRepoStatusResponse {
        var payload: [String: Any] = [
            "mode": "github",
            "repo": repo,
            "visibility": visibility,
            "create": create
        ]
        if let owner, !owner.isEmpty {
            payload["owner"] = owner
        }
        if let syncOnLink {
            payload["syncOnLink"] = syncOnLink
        }
        let res: VaultRepoStatusResponse = try await requestJSON(
            method: "POST",
            path: "/v1/namespaces/\(percentEncode(namespace))/repo",
            body: payload
        )
        var state = loadLocalState()
        state.repoLinked = res.linked
        if let o = res.githubOwner, let r = res.githubRepo {
            state.githubRepo = "\(o)/\(r)"
        }
        state.updatedAt = PathUtils.isoTimestamp()
        try? saveLocalState(state)
        return res
    }

    public func createScopedToken(
        name: String,
        scopes: [String],
        expiresInDays: Int? = nil
    ) async throws -> VaultMintedTokenResponse {
        var payload: [String: Any] = [
            "name": name,
            "scopes": scopes
        ]
        if let expiresInDays {
            payload["expiresInDays"] = expiresInDays
        }
        return try await requestJSON(method: "POST", path: "/v1/tokens", body: payload)
    }

    // MARK: - Skills & Immutable Versions

    public func fetchSkill(namespace: String, slug: String) async throws -> VaultSkillDetailResponse {
        try await requestJSON(
            method: "GET",
            path: "/v1/skills/\(percentEncode(namespace))/\(percentEncode(slug))"
        )
    }

    /// Computes canonical SHA-256 content hash matching ZipArchiveWriter & SkillVault Worker (`relPath:sha256` lines).
    public static func computeCanonicalContentHash(at dirPath: String) -> (contentHash: String, fileCount: Int) {
        let fm = FileManager.default
        var collected: [(rel: String, data: Data)] = []
        var visitedDirs: Set<String> = [ShelfStore.resolveRealPath(dirPath)]

        func walk(_ current: String, prefix: String, depth: Int) {
            guard depth <= 8 else { return }
            guard let items = try? fm.contentsOfDirectory(atPath: current) else { return }
            for name in items.sorted() {
                if HarnessCatalog.isAlwaysIgnoredEntry(name) { continue }
                let full = (current as NSString).appendingPathComponent(name)
                let rel = prefix.isEmpty ? name : "\(prefix)/\(name)"
                let resolved = ShelfStore.resolveRealPath(full)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: resolved, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if HarnessCatalog.isIgnoredDir(name) { continue }
                    guard visitedDirs.insert(resolved).inserted else { continue }
                    walk(resolved, prefix: rel, depth: depth + 1)
                } else if let data = try? Data(contentsOf: URL(fileURLWithPath: resolved)) {
                    collected.append((rel, data))
                }
            }
        }

        walk(dirPath, prefix: "", depth: 0)
        collected.sort { $0.rel < $1.rel }
        let lines = collected.map { "\($0.rel):\(PathUtils.sha256Hex($0.data))" }
        let joined = lines.joined(separator: "\n")
        return (PathUtils.sha256Hex(Data(joined.utf8)), collected.count)
    }

    public func publishVersion(
        skillDir: String,
        slug: String,
        namespace: String,
        note: String? = nil,
        semver: String? = nil,
        parentHashOverride: String? = nil,
        force: Bool = false
    ) async throws -> VaultPublishResponse {
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        guard FileManager.default.fileExists(atPath: resolvedDir) else {
            throw VaultClientError.localSkillNotFound(resolvedDir)
        }

        let cleanNs = namespace.lowercased()
        let cleanSlug = slug.lowercased()
        let vId = VaultNamespaceHelper.vaultId(namespace: cleanNs, slug: cleanSlug)
        let folderName = VaultNamespaceHelper.folderName(namespace: cleanNs, slug: cleanSlug)

        // Resolve parentHash from remote unless explicitly provided
        var parentHash = parentHashOverride
        if parentHash == nil {
            do {
                let remote = try await fetchSkill(namespace: cleanNs, slug: cleanSlug)
                if let latest = remote.latestVersion {
                    parentHash = latest.contentHash
                }
            } catch VaultClientError.apiError(status: 404, _, _) {
                parentHash = nil
            }
        }

        // Read name/description without mutating SKILL.md on disk so local hashes and built-in folders stay untouched.
        let skillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        var skillName: String?
        var skillDesc: String?
        if let rawMd = try? String(contentsOfFile: skillMdPath, encoding: .utf8) {
            let parsed = FrontmatterParser.parse(rawMd)
            skillName = parsed.data["name"]?.stringValue
            skillDesc = parsed.data["description"]?.stringValue
        }

        let (contentHash, fileCount) = Self.computeCanonicalContentHash(at: resolvedDir)
        let (zipData, _) = ZipArchiveWriter.buildZipData(
            fromSources: [(dirPath: resolvedDir, prefixDirName: nil)]
        )

        var body: [String: Any] = [
            "archiveBase64": zipData.base64EncodedString(),
            "contentHash": contentHash,
            "fileCount": max(1, fileCount),
            "force": force
        ]
        if let parentHash { body["parentHash"] = parentHash }
        if let note, !note.isEmpty { body["note"] = note }
        if let semver, !semver.isEmpty { body["semver"] = semver }
        if let skillName, !skillName.isEmpty { body["name"] = skillName }
        if let skillDesc, !skillDesc.isEmpty { body["description"] = skillDesc }

        let published: VaultPublishResponse = try await requestJSON(
            method: "POST",
            path: "/v1/skills/\(percentEncode(cleanNs))/\(percentEncode(cleanSlug))/versions",
            body: body
        )

        // Persist local immutable snapshot & update vault.json
        let versionsFolder = store.versionsDir(for: folderName)
        try? FileManager.default.createDirectory(atPath: versionsFolder, withIntermediateDirectories: true)
        let archiveFile = (versionsFolder as NSString).appendingPathComponent(
            "\(published.version.label)-\(published.version.contentHash.prefix(8)).zip"
        )
        try? ZipArchiveWriter.writeDataAtomically(zipData, to: archiveFile)

        var state = loadLocalState()
        let defaultAgentsDest = ((store.userHome as NSString).appendingPathComponent(".agents/skills") as NSString)
            .appendingPathComponent(folderName)
        let storedLocalPath: String? = URL(fileURLWithPath: resolvedDir).standardizedFileURL.path
            == URL(fileURLWithPath: defaultAgentsDest).standardizedFileURL.path
            ? nil
            : PathUtils.toTilde(resolvedDir, home: store.userHome)
        state.syncedSkills[folderName] = VaultSyncedSkillState(
            origin: "vault",
            vaultId: vId,
            folderName: folderName,
            versionNumber: published.version.versionNumber,
            label: published.version.label,
            contentHash: published.version.contentHash,
            gitCommitSha: published.version.gitCommitSha,
            localPath: storedLocalPath
        )
        state.updatedAt = PathUtils.isoTimestamp()
        try? saveLocalState(state)

        return published
    }

    public func pullSkillVersion(
        namespace: String,
        slug: String,
        version: String = "default",
        expectedContentHash: String? = nil,
        targetRootDir: String? = nil,
        targetDirOverride: String? = nil
    ) async throws -> VaultPulledSkill {
        let cleanNs = namespace.lowercased()
        let cleanSlug = slug.lowercased()
        let folderName = VaultNamespaceHelper.folderName(namespace: cleanNs, slug: cleanSlug)
        let vId = VaultNamespaceHelper.vaultId(namespace: cleanNs, slug: cleanSlug)

        let rootDir = targetRootDir ?? (store.userHome as NSString).appendingPathComponent(".agents/skills")
        let destPath: String = {
            if let override = targetDirOverride, !override.isEmpty {
                return PathUtils.expandTilde(override, home: store.userHome)
            }
            return (rootDir as NSString).appendingPathComponent(folderName)
        }()
        let destParentDir = (destPath as NSString).deletingLastPathComponent
        let path = "/v1/skills/\(percentEncode(cleanNs))/\(percentEncode(cleanSlug))/versions/\(percentEncode(version))/archive"
        let (zipData, response) = try await downloadBytes(path: path)
        let headerHash = response.value(forHTTPHeaderField: "X-SkillVault-Content-Hash")

        let fm = FileManager.default
        try fm.createDirectory(atPath: destParentDir, withIntermediateDirectories: true)

        // Back up existing working folder if it has unsaved draft changes
        let remoteHash = expectedContentHash ?? headerHash
        var backupPath: String?
        if fm.fileExists(atPath: destPath) {
            let (currentHash, _) = Self.computeCanonicalContentHash(at: destPath)
            if let remoteHash, !remoteHash.isEmpty, currentHash != remoteHash {
                let backupsRoot = store.backupsDir(for: folderName)
                try fm.createDirectory(atPath: backupsRoot, withIntermediateDirectories: true)
                let destBackup = (backupsRoot as NSString).appendingPathComponent(
                    "pre-pull-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6))"
                )
                try ShelfStore.copyDirectoryDereferencingSymlinks(from: destPath, to: destBackup)
                backupPath = destBackup
            }
        }

        // Extract verbatim without modifying extracted files so disk contentHash stays
        // byte-for-byte identical to the immutable snapshot in SkillVault.
        try extractZipAtomically(
            zipData,
            to: destPath,
            expectedContentHash: (remoteHash?.isEmpty == false) ? remoteHash : nil
        )

        let (extractedHash, _) = Self.computeCanonicalContentHash(at: destPath)
        let finalHash = extractedHash.isEmpty ? (expectedContentHash ?? headerHash ?? extractedHash) : extractedHash

        return VaultPulledSkill(
            vaultId: vId,
            folderName: folderName,
            destinationPath: destPath,
            versionLabel: version,
            contentHash: finalHash,
            backedUpDraftPath: backupPath
        )
    }

    // MARK: - Packs & Profile Lockfiles

    public func fetchProfileLock(profile: String = "default") async throws -> VaultProfileLockResponse {
        let lock: VaultProfileLockResponse = try await requestJSON(
            method: "GET",
            path: "/v1/profiles/\(percentEncode(profile))/lock"
        )
        persistLockMetadataToLocalState(lock)
        return lock
    }

    private func persistLockMetadataToLocalState(_ lock: VaultProfileLockResponse) {
        var state = loadLocalState()
        state.activeProfile = lock.profile
        state.lockRevision = lock.lockRevision
        state.subscribedPacks = lock.packs.map {
            VaultSubscribedPackState(
                vaultId: $0.vaultId,
                pinnedRelease: $0.pinnedRelease,
                latestRelease: $0.latestRelease,
                updateAvailable: $0.updateAvailable
            )
        }
        state.externalSkills = lock.skills.filter(\.isExternal)
        state.updatedAt = PathUtils.isoTimestamp()
        try? saveLocalState(state)
    }

    // MARK: - Profile External Skill Manifest

    public func addExternalSkill(
        _ request: VaultAddExternalSkillRequest,
        profile: String = "default"
    ) async throws -> VaultExternalSkillMutationResponse {
        var body: [String: Any] = [
            "sourceKind": request.sourceKind,
            "upstreamHost": request.upstreamHost,
            "owner": request.owner,
            "slug": request.slug,
            "trackMode": request.trackMode
        ]
        if let repo = request.repo, !repo.isEmpty { body["repo"] = repo }
        if let skillPath = request.skillPath, !skillPath.isEmpty { body["skillPath"] = skillPath }
        if let ref = request.ref, !ref.isEmpty { body["ref"] = ref }

        let res: VaultExternalSkillMutationResponse = try await requestJSON(
            method: "POST",
            path: "/v1/profiles/\(percentEncode(profile))/external-skills",
            body: body
        )
        persistLockMetadataToLocalState(res.lock)
        return res
    }

    public func updateExternalSkill(
        id: String,
        trackMode: String? = nil,
        applyUpdate: Bool? = nil,
        ref: String? = nil,
        profile: String = "default"
    ) async throws -> VaultExternalSkillMutationResponse {
        var body: [String: Any] = [:]
        if let trackMode, !trackMode.isEmpty { body["trackMode"] = trackMode }
        if let applyUpdate { body["applyUpdate"] = applyUpdate }
        if let ref, !ref.isEmpty { body["ref"] = ref }

        let res: VaultExternalSkillMutationResponse = try await requestJSON(
            method: "PATCH",
            path: "/v1/profiles/\(percentEncode(profile))/external-skills/\(percentEncode(id))",
            body: body
        )
        persistLockMetadataToLocalState(res.lock)
        return res
    }

    public func removeExternalSkill(
        id: String,
        profile: String = "default"
    ) async throws -> VaultRemoveExternalSkillResponse {
        let res: VaultRemoveExternalSkillResponse = try await requestJSON(
            method: "DELETE",
            path: "/v1/profiles/\(percentEncode(profile))/external-skills/\(percentEncode(id))"
        )
        persistLockMetadataToLocalState(res.lock)
        return res
    }

    public func pullExternalSkill(
        entry: VaultLockSkillEntry,
        targetRootDir: String? = nil,
        targetDirOverride: String? = nil
    ) async throws -> VaultPulledSkill {
        let rootDir = targetRootDir ?? (store.userHome as NSString).appendingPathComponent(".agents/skills")
        let destPath: String = {
            if let override = targetDirOverride, !override.isEmpty {
                return PathUtils.expandTilde(override, home: store.userHome)
            }
            return (rootDir as NSString).appendingPathComponent(entry.folderName)
        }()
        let destParentDir = (destPath as NSString).deletingLastPathComponent
        let (zipData, response) = try await downloadBytes(path: entry.downloadUrl)
        let headerHash = response.value(forHTTPHeaderField: "X-SkillVault-Content-Hash")
        let expectedHash = entry.contentHash.isEmpty ? (headerHash ?? "") : entry.contentHash

        let fm = FileManager.default
        try fm.createDirectory(atPath: destParentDir, withIntermediateDirectories: true)

        var backupPath: String?
        if fm.fileExists(atPath: destPath) {
            let (currentHash, _) = Self.computeCanonicalContentHash(at: destPath)
            if !expectedHash.isEmpty && currentHash != expectedHash {
                let backupsRoot = store.backupsDir(for: entry.folderName)
                try fm.createDirectory(atPath: backupsRoot, withIntermediateDirectories: true)
                let destBackup = (backupsRoot as NSString).appendingPathComponent(
                    "pre-pull-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6))"
                )
                try ShelfStore.copyDirectoryDereferencingSymlinks(from: destPath, to: destBackup)
                backupPath = destBackup
            }
        }

        try extractZipAtomically(
            zipData,
            to: destPath,
            expectedContentHash: expectedHash.isEmpty ? nil : expectedHash
        )

        let (extractedVaultHash, _) = Self.computeCanonicalContentHash(at: destPath)
        let finalHash = extractedVaultHash.isEmpty ? (expectedHash.isEmpty ? PathUtils.sha256Hex(zipData) : expectedHash) : extractedVaultHash

        // Record native third-party provenance using SkillScanner's exact directory fingerprint
        // so SkillVersionStore does not falsely report hasLocalEdits on newly pulled external skills.
        if let ext = entry.external {
            let scannerHash = SkillScanner.computeDirectoryFingerprint(at: destPath).contentHash
            recordExternalProvenance(folderName: entry.folderName, ext: ext, contentHash: scannerHash)
        }

        return VaultPulledSkill(
            vaultId: entry.vaultId,
            folderName: entry.folderName,
            destinationPath: destPath,
            versionLabel: entry.label,
            contentHash: finalHash,
            backedUpDraftPath: backupPath
        )
    }

    private func recordExternalProvenance(
        folderName: String,
        ext: VaultExternalSkillMetadata,
        contentHash: String
    ) {
        let now = PathUtils.isoTimestamp()
        let isSkillsSh = ext.sourceKind == "skills_sh"
        let sourceRef = ext.upstreamDisplayRef
        let skillPathMd: String? = {
            guard let p = ext.skillPath, !p.isEmpty else {
                return ext.upstreamHost == "github" ? "SKILL.md" : nil
            }
            return p.hasSuffix("/SKILL.md") || p == "SKILL.md" ? p : "\(p)/SKILL.md"
        }()

        let versionStore = SkillVersionStore(store: store)
        var index = versionStore.loadIndex()
        let key = folderName.lowercased()
        var history = index.skills[key] ?? SkillVersionHistory(slug: folderName)
        history.provenance.kind = isSkillsSh ? .skillsSh : .github
        history.provenance.sourceRef = sourceRef
        history.provenance.skillPath = skillPathMd
        history.provenance.installedHash = ext.treeHash ?? ext.commitSha
        history.provenance.installedContentHash = contentHash
        history.provenance.upstreamHash = ext.treeHash ?? ext.latestCommitSha ?? ext.commitSha
        history.provenance.upstreamVersion = (ext.treeHash ?? ext.commitSha).map { String($0.prefix(7)) }
        history.provenance.upstreamUpdatedAt = now
        history.provenance.checkedAt = ext.lastCheckedAt ?? now
        history.provenance.isForked = false
        if isSkillsSh {
            history.currentVersion = nil
            history.versions = []
        }
        index.skills[key] = history
        try? versionStore.saveIndex(index)

        // Keep ~/.agents/.skill-lock.json in sync for skills.sh entries on a second Mac,
        // preserving unknown top-level and per-skill JSON keys.
        if isSkillsSh {
            let sourceType = ext.upstreamHost == "well_known" ? "well-known" : "github"
            let sourceUrl = ext.upstreamHost == "well_known"
                ? "https://\(ext.owner)"
                : "https://github.com/\(sourceRef).git"
            SkillsShClient(store: store).upsertLockfileEntry(
                slug: folderName,
                source: sourceRef,
                sourceType: sourceType,
                sourceUrl: sourceUrl,
                skillPath: skillPathMd,
                skillFolderHash: ext.treeHash ?? ext.commitSha
            )
        }
    }

    public func listPacks(namespace: String? = nil) async throws -> [VaultPackSummary] {
        struct Wrapper: Codable { let packs: [VaultPackSummary] }
        var components = URLComponents()
        components.path = "/v1/packs"
        if let namespace {
            components.queryItems = [URLQueryItem(name: "namespace", value: namespace)]
        }
        let pathWithQuery = components.string ?? "/v1/packs"
        let res: Wrapper = try await requestJSON(method: "GET", path: pathWithQuery)
        return res.packs
    }

    public func publishPackRelease(
        namespace: String,
        slug: String,
        name: String,
        skills: [String],
        note: String? = nil
    ) async throws {
        struct Ack: Codable { let release: ReleaseInfo; struct ReleaseInfo: Codable { let label: String } }
        var body: [String: Any] = [
            "name": name,
            "skills": skills
        ]
        if let note, !note.isEmpty { body["note"] = note }
        let _: Ack = try await requestJSON(
            method: "POST",
            path: "/v1/packs/\(percentEncode(namespace))/\(percentEncode(slug))/releases",
            body: body
        )
    }

    public func sharePack(
        namespace: String,
        slug: String,
        role: String = "subscriber",
        maxUses: Int? = nil,
        expiresInDays: Int = 14
    ) async throws -> VaultPackShareResponse {
        var body: [String: Any] = [
            "role": role,
            "expiresInDays": expiresInDays
        ]
        if let maxUses { body["maxUses"] = maxUses }
        return try await requestJSON(
            method: "POST",
            path: "/v1/packs/\(percentEncode(namespace))/\(percentEncode(slug))/invites",
            body: body
        )
    }

    public func subscribePack(
        pack: String? = nil,
        inviteToken: String? = nil,
        profile: String = "default",
        pinned: Bool = false
    ) async throws -> VaultSubscribePackResponse {
        var payload: [String: Any] = [
            "trackChannel": pinned ? "pinned" : "default"
        ]
        if let pack, !pack.isEmpty { payload["pack"] = pack }
        if let inviteToken, !inviteToken.isEmpty { payload["inviteToken"] = inviteToken }
        let res: VaultSubscribePackResponse = try await requestJSON(
            method: "POST",
            path: "/v1/profiles/\(percentEncode(profile))/packs",
            body: payload
        )
        var state = loadLocalState()
        state.lockRevision = res.lock.lockRevision
        state.subscribedPacks = res.lock.packs.map {
            VaultSubscribedPackState(
                vaultId: $0.vaultId,
                pinnedRelease: $0.pinnedRelease,
                latestRelease: $0.latestRelease,
                updateAvailable: $0.updateAvailable
            )
        }
        state.updatedAt = PathUtils.isoTimestamp()
        try? saveLocalState(state)
        return res
    }

    public func unsubscribePack(
        namespace: String,
        slug: String,
        profile: String = "default"
    ) async throws {
        struct UnsubRes: Codable { let lockRevision: Int }
        let res: UnsubRes = try await requestJSON(
            method: "DELETE",
            path: "/v1/profiles/\(percentEncode(profile))/packs/\(percentEncode(namespace))/\(percentEncode(slug))"
        )
        let targetVaultId = VaultNamespaceHelper.vaultId(namespace: namespace, slug: slug)
        var state = loadLocalState()
        state.lockRevision = res.lockRevision
        state.subscribedPacks.removeAll { $0.vaultId == targetVaultId }
        state.updatedAt = PathUtils.isoTimestamp()
        try? saveLocalState(state)
    }

    public func checkPackUpdates(
        profile: String = "default",
        pack: String? = nil,
        apply: Bool = false,
        includeExternal: Bool = true,
        externalSkillId: String? = nil
    ) async throws -> VaultProfileUpdateResponse {
        var body: [String: Any] = [
            "apply": apply,
            "includeExternal": includeExternal
        ]
        if let pack, !pack.isEmpty { body["pack"] = pack }
        if let externalSkillId, !externalSkillId.isEmpty { body["externalSkillId"] = externalSkillId }
        return try await requestJSON(
            method: "POST",
            path: "/v1/profiles/\(percentEncode(profile))/update",
            body: body
        )
    }

    public func syncProfileLock(
        profile: String = "default",
        mirror: Bool = false,
        targetRootDir: String? = nil
    ) async throws -> VaultSyncReport {
        let lock = try await fetchProfileLock(profile: profile)
        let rootDir = targetRootDir ?? (store.userHome as NSString).appendingPathComponent(".agents/skills")
        var state = loadLocalState()
        var synced: [String] = []
        var skipped: [String] = []
        var pruned: [String] = []
        var desiredFolders = Set<String>()
        var nextSynced: [String: VaultSyncedSkillState] = mirror ? [:] : state.syncedSkills

        for skill in lock.skills {
            desiredFolders.insert(skill.folderName)
            let prev = state.syncedSkills[skill.folderName]
            let defaultDestPath = (rootDir as NSString).appendingPathComponent(skill.folderName)
            let resolvedOverridePath: String? = {
                guard targetRootDir == nil, let prevLocal = prev?.localPath, !prevLocal.isEmpty else {
                    return nil
                }
                let expanded = PathUtils.expandTilde(prevLocal, home: store.userHome)
                guard FileManager.default.fileExists(atPath: expanded),
                      !Self.isProtectedNonOverwritePath(expanded, home: store.userHome)
                else {
                    return nil
                }
                return expanded == defaultDestPath ? nil : expanded
            }()
            let destPath = resolvedOverridePath ?? defaultDestPath
            let localExists = FileManager.default.fileExists(atPath: destPath)
            let localMatchesHash: Bool = {
                guard localExists else { return false }
                let diskHash = Self.computeCanonicalContentHash(at: destPath).contentHash
                if diskHash == skill.contentHash { return true }
                if !skill.isExternal && prev?.contentHash == skill.contentHash && diskHash == prev?.contentHash {
                    return true
                }
                return false
            }()

            let overrideDir = resolvedOverridePath

            if localMatchesHash {
                skipped.append("\(skill.vaultId)@\(skill.label)")
            } else if skill.isExternal {
                _ = try await pullExternalSkill(entry: skill, targetRootDir: rootDir, targetDirOverride: overrideDir)
                synced.append("\(skill.vaultId)@\(skill.label)")
            } else {
                _ = try await pullSkillVersion(
                    namespace: skill.namespace,
                    slug: skill.slug,
                    version: skill.label,
                    expectedContentHash: skill.contentHash,
                    targetRootDir: rootDir,
                    targetDirOverride: overrideDir
                )
                synced.append("\(skill.vaultId)@\(skill.label)")
            }
            nextSynced[skill.folderName] = VaultSyncedSkillState(
                origin: skill.isExternal ? "external" : "vault",
                vaultId: skill.vaultId,
                folderName: skill.folderName,
                versionNumber: skill.versionNumber,
                label: skill.label,
                contentHash: skill.contentHash,
                gitCommitSha: skill.gitCommitSha,
                sourcePack: skill.sourcePack,
                localPath: overrideDir != nil ? prev?.localPath : nil
            )
        }

        if mirror {
            let fm = FileManager.default
            for (existingFolder, prevState) in state.syncedSkills where !desiredFolders.contains(existingFolder) {
                guard !existingFolder.isEmpty,
                      existingFolder != ".",
                      existingFolder != "..",
                      !existingFolder.contains("/"),
                      !existingFolder.contains("\\")
                else { continue }
                let targetPath: String = {
                    if targetRootDir == nil, let prevLocal = prevState.localPath, !prevLocal.isEmpty {
                        let expanded = PathUtils.expandTilde(prevLocal, home: store.userHome)
                        if !Self.isProtectedNonOverwritePath(expanded, home: store.userHome) {
                            return expanded
                        }
                    }
                    return (rootDir as NSString).appendingPathComponent(existingFolder)
                }()
                guard !Self.isProtectedNonOverwritePath(targetPath, home: store.userHome) else { continue }
                guard fm.fileExists(atPath: targetPath) || ShelfStore.isSymbolicLink(atPath: targetPath) else { continue }
                if (try? fm.removeItem(atPath: targetPath)) != nil {
                    pruned.append(existingFolder)
                }
            }
        }

        state.activeProfile = lock.profile
        state.lockRevision = lock.lockRevision
        state.subscribedPacks = lock.packs.map {
            VaultSubscribedPackState(
                vaultId: $0.vaultId,
                pinnedRelease: $0.pinnedRelease,
                latestRelease: $0.latestRelease,
                updateAvailable: $0.updateAvailable
            )
        }
        state.externalSkills = lock.skills.filter(\.isExternal)
        state.syncedSkills = nextSynced
        state.updatedAt = PathUtils.isoTimestamp()
        try? saveLocalState(state)

        return VaultSyncReport(
            profile: lock.profile,
            lockRevision: lock.lockRevision,
            synced: synced,
            skipped: skipped,
            pruned: pruned
        )
    }

    public func createBundleUrl(
        profile: String = "default",
        ttlSeconds: Int = 900
    ) async throws -> VaultBundleUrlResponse {
        try await requestJSON(
            method: "POST",
            path: "/v1/bundles",
            body: ["profile": profile, "ttlSeconds": ttlSeconds]
        )
    }

    // MARK: - Private HTTP & Archive Helpers

    private static let rfc3986Unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private func percentEncode(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: Self.rfc3986Unreserved) ?? segment
    }

    private static func effectivePort(for url: URL) -> Int? {
        if let port = url.port { return port }
        switch url.scheme?.lowercased() {
        case "https": return 443
        case "http": return 80
        default: return nil
        }
    }

    /// Resolves `path` against `base`, enforces HTTPS when `base` is HTTPS (allowing localhost/127.0.0.1 for tests),
    /// and reports whether the resolved URL matches `base`'s origin (`scheme`, `host`, `port`) for Bearer auth.
    private func resolveValidatedURL(
        path: String,
        baseUrlOverride: String? = nil
    ) throws -> (url: URL, shouldAttachAuth: Bool) {
        let base = (baseUrlOverride ?? activeBaseUrl()).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isAbsolute = path.lowercased().hasPrefix("http://") || path.lowercased().hasPrefix("https://")
        let fullString = isAbsolute ? path : "\(base)\(path)"
        guard let url = URL(string: fullString),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(),
              !host.isEmpty
        else {
            throw VaultClientError.invalidURL(fullString)
        }

        let baseURL = URL(string: base)
        let baseScheme = baseURL?.scheme?.lowercased()
        let baseHost = baseURL?.host?.lowercased()
        let isLoopback = host == "localhost" || host == "127.0.0.1" || host == "::1"

        if baseScheme == "https" && scheme != "https" && !isLoopback {
            throw VaultClientError.invalidURL(fullString)
        }

        let matchesOrigin: Bool = {
            guard let baseURL, let baseScheme, let baseHost else { return false }
            return scheme == baseScheme
                && host == baseHost
                && Self.effectivePort(for: url) == Self.effectivePort(for: baseURL)
        }()

        return (url, matchesOrigin)
    }

    private func requestJSON<T: Decodable>(
        method: String,
        path: String,
        baseUrlOverride: String? = nil,
        requireAuth: Bool = true,
        body: [String: Any]? = nil
    ) async throws -> T {
        let (url, shouldAttachAuth) = try resolveValidatedURL(path: path, baseUrlOverride: baseUrlOverride)

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if requireAuth && shouldAttachAuth {
            guard let token = activeToken(), !token.isEmpty else {
                throw VaultClientError.notSignedIn
            }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, rawResponse) = try await session.data(for: req)
        guard let http = rawResponse as? HTTPURLResponse else {
            throw VaultClientError.invalidResponse
        }

        if (200..<300).contains(http.statusCode) {
            return try JSONDecoder().decode(T.self, from: data)
        }

        throw parseAPIError(status: http.statusCode, data: data)
    }

    private func downloadBytes(path: String) async throws -> (Data, HTTPURLResponse) {
        let (url, shouldAttachAuth) = try resolveValidatedURL(path: path)

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if shouldAttachAuth {
            guard let token = activeToken(), !token.isEmpty else {
                throw VaultClientError.notSignedIn
            }
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("application/zip", forHTTPHeaderField: "Accept")

        let (data, rawResponse) = try await session.data(for: req)
        guard let http = rawResponse as? HTTPURLResponse else {
            throw VaultClientError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw parseAPIError(status: http.statusCode, data: data)
        }
        return (data, http)
    }

    private func parseAPIError(status: Int, data: Data) -> VaultClientError {
        struct ErrorEnvelope: Decodable {
            struct Inner: Decodable {
                let code: String?
                let message: String?
                let details: VaultConflictInfo?
            }
            let error: Inner?
        }

        let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
        let code = envelope?.error?.code ?? "http_\(status)"
        let message = envelope?.error?.message ?? "SkillVault request failed (HTTP \(status))"

        if status == 401 {
            return .unauthorized
        }
        if status == 409 && code == "conflict" {
            return .conflict(envelope?.error?.details ?? VaultConflictInfo(), message: message)
        }
        if status == 409 && code == "duplicate_content" {
            return .duplicateContent(latestVersion: envelope?.error?.details?.latestVersion, message: message)
        }
        return .apiError(status: status, code: code, message: message)
    }

    private func extractZipAtomically(
        _ zipData: Data,
        to destPath: String,
        expectedContentHash: String? = nil
    ) throws {
        try ZipArchiveWriter.validateZipEntries(zipData)

        let fm = FileManager.default
        let parent = (destPath as NSString).deletingLastPathComponent
        try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)

        let tmpRoot = (parent as NSString).appendingPathComponent(".sv-extract-\(UUID().uuidString)")
        let tmpZip = "\(tmpRoot).zip"
        try fm.createDirectory(atPath: tmpRoot, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(atPath: tmpZip)
            try? fm.removeItem(atPath: tmpRoot)
        }

        try zipData.write(to: URL(fileURLWithPath: tmpZip))
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        proc.arguments = ["-xk", tmpZip, tmpRoot]
        try proc.run()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw VaultClientError.apiError(
                status: 500,
                code: "extract_failed",
                message: "Failed to extract skill archive (exit \(proc.terminationStatus))"
            )
        }

        // Remove __MACOSX metadata if present
        let macosx = (tmpRoot as NSString).appendingPathComponent("__MACOSX")
        if fm.fileExists(atPath: macosx) {
            try? fm.removeItem(atPath: macosx)
        }

        // Defense in depth: reject if any symlink somehow materialized in the extracted directory
        if ZipArchiveWriter.containsSymlink(in: tmpRoot) {
            throw VaultClientError.apiError(
                status: 422,
                code: "unsafe_archive",
                message: "Extracted skill archive contains disallowed symbolic links."
            )
        }

        // Verify canonical content hash before swapping the live folder
        if let expectedContentHash, !expectedContentHash.isEmpty {
            let (extractedHash, _) = Self.computeCanonicalContentHash(at: tmpRoot)
            guard extractedHash == expectedContentHash else {
                throw VaultClientError.apiError(
                    status: 422,
                    code: "hash_mismatch",
                    message: "Extracted skill archive content hash (\(extractedHash)) did not match expected hash (\(expectedContentHash))."
                )
            }
        }

        if fm.fileExists(atPath: destPath) {
            _ = try fm.replaceItemAt(
                URL(fileURLWithPath: destPath),
                withItemAt: URL(fileURLWithPath: tmpRoot)
            )
        } else {
            // Remove any broken symlink at destPath before moving extracted folder into place
            if (try? fm.attributesOfItem(atPath: destPath)) != nil {
                try? fm.removeItem(atPath: destPath)
            }
            try fm.moveItem(atPath: tmpRoot, toPath: destPath)
        }
    }
}
