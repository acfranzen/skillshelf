import Foundation
import Security

// MARK: - Shared Local Vault State (~/.skillemetry/shelf/vault.json)

public struct VaultSubscribedPackState: Codable, Sendable, Hashable, Identifiable {
    public var id: String { vaultId }
    public var vaultId: String
    public var pinnedRelease: String
    public var latestRelease: String?
    public var updateAvailable: Bool?

    public init(
        vaultId: String,
        pinnedRelease: String,
        latestRelease: String? = nil,
        updateAvailable: Bool? = nil
    ) {
        self.vaultId = vaultId
        self.pinnedRelease = pinnedRelease
        self.latestRelease = latestRelease
        self.updateAvailable = updateAvailable
    }

    public var hasUpdate: Bool {
        updateAvailable == true
    }
}

public struct VaultSyncedSkillState: Codable, Sendable, Hashable {
    public var origin: String?
    public var vaultId: String
    public var folderName: String
    public var versionNumber: Int
    public var label: String
    public var contentHash: String
    public var gitCommitSha: String?
    public var sourcePack: String?
    public var localPath: String?

    public init(
        origin: String? = "vault",
        vaultId: String,
        folderName: String,
        versionNumber: Int,
        label: String,
        contentHash: String,
        gitCommitSha: String? = nil,
        sourcePack: String? = nil,
        localPath: String? = nil
    ) {
        self.origin = origin
        self.vaultId = vaultId
        self.folderName = folderName
        self.versionNumber = versionNumber
        self.label = label
        self.contentHash = contentHash
        self.gitCommitSha = gitCommitSha
        self.sourcePack = sourcePack
        self.localPath = localPath
    }
}

public struct VaultLocalState: Codable, Sendable, Hashable {
    public var schemaVersion: Int
    public var baseUrl: String
    public var accountHandle: String?
    public var defaultNamespace: String?
    public var activeProfile: String
    public var lockRevision: Int
    public var repoLinked: Bool
    public var githubRepo: String?
    public var subscribedPacks: [VaultSubscribedPackState]
    public var syncedSkills: [String: VaultSyncedSkillState]
    public var externalSkills: [VaultLockSkillEntry]?
    public var updatedAt: String

    public static let defaultServiceBaseUrl = "https://skillvault.tiny-field-6a0f.workers.dev"
    public static let legacyUnroutedCustomDomainUrl = "https://vault.skillemetry.ai"

    public init(
        schemaVersion: Int = 1,
        baseUrl: String = VaultLocalState.defaultServiceBaseUrl,
        accountHandle: String? = nil,
        defaultNamespace: String? = nil,
        activeProfile: String = "default",
        lockRevision: Int = 0,
        repoLinked: Bool = false,
        githubRepo: String? = nil,
        subscribedPacks: [VaultSubscribedPackState] = [],
        syncedSkills: [String: VaultSyncedSkillState] = [:],
        externalSkills: [VaultLockSkillEntry]? = nil,
        updatedAt: String = PathUtils.isoTimestamp()
    ) {
        self.schemaVersion = schemaVersion
        self.baseUrl = baseUrl
        self.accountHandle = accountHandle
        self.defaultNamespace = defaultNamespace
        self.activeProfile = activeProfile
        self.lockRevision = lockRevision
        self.repoLinked = repoLinked
        self.githubRepo = githubRepo
        self.subscribedPacks = subscribedPacks
        self.syncedSkills = syncedSkills
        self.externalSkills = externalSkills
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        let rawBase = try c.decodeIfPresent(String.self, forKey: .baseUrl)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseUrl = (rawBase?.isEmpty == false) ? rawBase! : Self.defaultServiceBaseUrl
        self.accountHandle = try c.decodeIfPresent(String.self, forKey: .accountHandle)
        self.defaultNamespace = try c.decodeIfPresent(String.self, forKey: .defaultNamespace)
        let rawProfile = try c.decodeIfPresent(String.self, forKey: .activeProfile)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.activeProfile = (rawProfile?.isEmpty == false) ? rawProfile! : "default"
        self.lockRevision = try c.decodeIfPresent(Int.self, forKey: .lockRevision) ?? 0
        self.repoLinked = try c.decodeIfPresent(Bool.self, forKey: .repoLinked) ?? false
        self.githubRepo = try c.decodeIfPresent(String.self, forKey: .githubRepo)
        self.subscribedPacks = try c.decodeIfPresent([VaultSubscribedPackState].self, forKey: .subscribedPacks) ?? []
        self.syncedSkills = try c.decodeIfPresent([String: VaultSyncedSkillState].self, forKey: .syncedSkills) ?? [:]
        self.externalSkills = try c.decodeIfPresent([VaultLockSkillEntry].self, forKey: .externalSkills)
        self.updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt) ?? PathUtils.isoTimestamp()
    }
}

public struct VaultCredentialsFile: Codable, Sendable, Hashable {
    public var baseUrl: String
    public var token: String
    public var tokenPrefix: String?
    public var handle: String?
    public var namespace: String?
    public var updatedAt: String

    public init(
        baseUrl: String,
        token: String,
        tokenPrefix: String? = nil,
        handle: String? = nil,
        namespace: String? = nil,
        updatedAt: String = PathUtils.isoTimestamp()
    ) {
        self.baseUrl = baseUrl
        self.token = token
        self.tokenPrefix = tokenPrefix
        self.handle = handle
        self.namespace = namespace
        self.updatedAt = updatedAt
    }
}

// MARK: - Keychain Token Storage

public protocol VaultTokenStore: Sendable {
    func loadToken(account: String) -> String?
    func saveToken(_ token: String, account: String) throws
    func deleteToken(account: String) throws
}

public enum VaultKeychainError: Error, LocalizedError, Sendable {
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .osStatus(let status):
            return "Keychain error (OSStatus \(status))"
        }
    }
}

public struct KeychainVaultTokenStore: VaultTokenStore, Sendable {
    public let service: String

    public init(service: String = "com.skillemetry.skillvault") {
        self.service = service
    }

    public func loadToken(account: String = "default") -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func saveToken(_ token: String, account: String = "default") throws {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw VaultKeychainError.osStatus(addStatus)
        }
    }

    public func deleteToken(account: String = "default") throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VaultKeychainError.osStatus(status)
        }
    }
}

public final class InMemoryVaultTokenStore: VaultTokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]

    public init(initialToken: String? = nil, account: String = "default") {
        if let initialToken {
            tokens[account] = initialToken
        }
    }

    public func loadToken(account: String = "default") -> String? {
        lock.withLock { tokens[account] }
    }

    public func saveToken(_ token: String, account: String = "default") throws {
        lock.withLock { tokens[account] = token }
    }

    public func deleteToken(account: String = "default") throws {
        _ = lock.withLock { tokens.removeValue(forKey: account) }
    }
}

// MARK: - API Response Models

public struct VaultConflictInfo: Codable, Sendable, Hashable {
    public var latestVersion: String?
    public var latestVersionNumber: Int?
    public var latestContentHash: String?
    public var latestGitCommitSha: String?

    public init(
        latestVersion: String? = nil,
        latestVersionNumber: Int? = nil,
        latestContentHash: String? = nil,
        latestGitCommitSha: String? = nil
    ) {
        self.latestVersion = latestVersion
        self.latestVersionNumber = latestVersionNumber
        self.latestContentHash = latestContentHash
        self.latestGitCommitSha = latestGitCommitSha
    }
}

public enum VaultClientError: Error, LocalizedError, Sendable {
    case notSignedIn
    case unauthorized
    case conflict(VaultConflictInfo, message: String)
    case duplicateContent(latestVersion: String?, message: String)
    case apiError(status: Int, code: String, message: String)
    case invalidURL(String)
    case invalidResponse
    case localSkillNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "Sign in to SkillVault in Settings first."
        case .unauthorized:
            return "SkillVault session expired or token is invalid."
        case .conflict(let info, let message):
            if let v = info.latestVersion {
                return "Version conflict: \(v) was already published remotely. \(message)"
            }
            return message
        case .duplicateContent(let latest, let message):
            return latest.map { "No changes since \($0)." } ?? message
        case .apiError(_, _, let message):
            return message
        case .invalidURL(let url):
            return "Invalid SkillVault URL: \(url)"
        case .invalidResponse:
            return "Unexpected response from SkillVault."
        case .localSkillNotFound(let path):
            return "Local skill folder not found: \(path)"
        }
    }
}

public struct VaultUserInfo: Codable, Sendable, Hashable {
    public var id: String
    public var handle: String
    public var email: String?
    public var displayName: String?
    public var avatarUrl: String?
}

public struct VaultNamespaceInfo: Codable, Sendable, Hashable {
    public var id: String
    public var slug: String
    public var kind: String
    public var storageMode: String?
    public var githubOwner: String?
    public var githubRepo: String?
    public var githubBranch: String?
    public var githubVisibility: String?
}

public struct VaultOrgMembership: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(orgId):\(teamId ?? "org")" }
    public var orgId: String
    public var slug: String
    public var name: String
    public var role: String
    public var teamId: String?
}

public struct VaultTokenMetadata: Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var prefix: String
    public var orgId: String?
    public var scopes: [String]
    public var expiresAt: String?
}

public struct VaultMeResponse: Codable, Sendable, Hashable {
    public var user: VaultUserInfo
    public var githubConnected: Bool?
    public var personalNamespace: VaultNamespaceInfo?
    public var organizations: [VaultOrgMembership]
    public var token: VaultTokenMetadata
}

public struct VaultAuthExchangeResponse: Codable, Sendable, Hashable {
    public var token: String
    public var tokenId: String
    public var tokenPrefix: String
    public var scopes: [String]
    public var namespace: String?
    public var repoLinked: Bool?
}

public struct VaultGitHubRepoCandidate: Codable, Sendable, Hashable, Identifiable {
    public var id: String { fullName }
    public var owner: String
    public var repo: String
    public var fullName: String
    public var defaultBranch: String
    public var visibility: String
    public var description: String?
    public var htmlUrl: String
    public var updatedAt: String?
    public var suggestedSkillsRepo: Bool

    public init(
        owner: String,
        repo: String,
        fullName: String,
        defaultBranch: String,
        visibility: String,
        description: String? = nil,
        htmlUrl: String,
        updatedAt: String? = nil,
        suggestedSkillsRepo: Bool = false
    ) {
        self.owner = owner
        self.repo = repo
        self.fullName = fullName
        self.defaultBranch = defaultBranch
        self.visibility = visibility
        self.description = description
        self.htmlUrl = htmlUrl
        self.updatedAt = updatedAt
        self.suggestedSkillsRepo = suggestedSkillsRepo
    }
}

public struct VaultImportedSkillBrief: Codable, Sendable, Hashable, Identifiable {
    public var id: String { vaultId }
    public var slug: String
    public var vaultId: String
    public var version: String
    public var status: String

    public init(slug: String, vaultId: String, version: String, status: String) {
        self.slug = slug
        self.vaultId = vaultId
        self.version = version
        self.status = status
    }
}

public struct VaultRepoStatusResponse: Codable, Sendable, Hashable {
    public var namespace: String
    public var storageMode: String
    public var linked: Bool
    public var created: Bool?
    public var githubOwner: String?
    public var githubRepo: String?
    public var githubBranch: String?
    public var githubVisibility: String?
    public var htmlUrl: String?
    public var importedSkills: [VaultImportedSkillBrief]?
}

public struct VaultPackShareResponse: Codable, Sendable, Hashable {
    public var id: String
    public var vaultId: String
    public var role: String
    public var inviteToken: String
    public var command: String
    public var expiresAt: String
}

public struct VaultRemoteVersion: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var versionNumber: Int
    public var label: String
    public var semver: String?
    public var contentHash: String
    public var parentHash: String?
    public var gitCommitSha: String?
    public var gitPath: String?
    public var fileCount: Int
    public var sizeBytes: Int
    public var note: String?
    public var authorUserId: String?
    public var publishedAt: String
    public var downloadUrl: String?
}

public struct VaultSkillDetailResponse: Codable, Sendable, Hashable {
    public var id: String
    public var vaultId: String
    public var folderName: String
    public var namespace: String
    public var slug: String
    public var name: String
    public var description: String
    public var visibility: String
    public var storageMode: String?
    public var defaultVersion: VaultRemoteVersion?
    public var latestVersion: VaultRemoteVersion?
    public var versions: [VaultRemoteVersion]
}

public struct VaultPublishedSkillSummary: Codable, Sendable, Hashable {
    public var id: String
    public var vaultId: String
    public var folderName: String
    public var namespace: String
    public var slug: String
    public var storageMode: String?
    public var defaultVersionId: String?
}

public struct VaultPublishResponse: Codable, Sendable, Hashable {
    public var skill: VaultPublishedSkillSummary
    public var version: VaultRemoteVersion
}

public struct VaultLockPackEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { vaultId }
    public var packId: String
    public var vaultId: String
    public var pinnedReleaseId: String
    public var pinnedRelease: String
    public var pinnedReleaseNumber: Int
    public var trackChannel: String
    public var latestRelease: String
    public var latestReleaseNumber: Int
    public var updateAvailable: Bool
    public var subscribedAt: String
}

public struct VaultExternalSkillMetadata: Codable, Sendable, Hashable {
    public var id: String
    public var sourceKind: String
    public var upstreamHost: String
    public var owner: String
    public var repo: String?
    public var skillPath: String?
    public var trackMode: String
    public var commitSha: String?
    public var committedAt: String?
    public var treeHash: String?
    public var latestCommitSha: String?
    public var latestCommittedAt: String?
    public var latestContentHash: String?
    public var updatesBehind: Int?
    public var updateAvailable: Bool
    public var lastCheckedAt: String?

    public init(
        id: String,
        sourceKind: String,
        upstreamHost: String,
        owner: String,
        repo: String? = nil,
        skillPath: String? = nil,
        trackMode: String = "auto",
        commitSha: String? = nil,
        committedAt: String? = nil,
        treeHash: String? = nil,
        latestCommitSha: String? = nil,
        latestCommittedAt: String? = nil,
        latestContentHash: String? = nil,
        updatesBehind: Int? = nil,
        updateAvailable: Bool = false,
        lastCheckedAt: String? = nil
    ) {
        self.id = id
        self.sourceKind = sourceKind
        self.upstreamHost = upstreamHost
        self.owner = owner
        self.repo = repo
        self.skillPath = skillPath
        self.trackMode = trackMode
        self.commitSha = commitSha
        self.committedAt = committedAt
        self.treeHash = treeHash
        self.latestCommitSha = latestCommitSha
        self.latestCommittedAt = latestCommittedAt
        self.latestContentHash = latestContentHash
        self.updatesBehind = updatesBehind
        self.updateAvailable = updateAvailable
        self.lastCheckedAt = lastCheckedAt
    }

    public var isAutoTrack: Bool {
        trackMode == "auto"
    }

    public var upstreamDisplayRef: String {
        if upstreamHost == "github", let repo, !repo.isEmpty {
            return "\(owner)/\(repo)"
        }
        return owner
    }
}

public struct VaultLockSkillEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { isExternal ? "ext:\(skillId)" : vaultId }
    public var origin: String?
    public var vaultId: String
    public var namespace: String
    public var slug: String
    public var folderName: String
    public var skillId: String
    public var versionId: String
    public var versionNumber: Int
    public var label: String
    public var contentHash: String
    public var gitCommitSha: String?
    public var publishedAt: String?
    public var fileCount: Int
    public var sizeBytes: Int
    public var sourcePack: String?
    public var downloadUrl: String
    public var external: VaultExternalSkillMetadata?

    public var isExternal: Bool {
        origin == "external" || external != nil
    }

    public init(
        origin: String? = nil,
        vaultId: String,
        namespace: String,
        slug: String,
        folderName: String,
        skillId: String = "",
        versionId: String = "",
        versionNumber: Int = 1,
        label: String = "v1",
        contentHash: String = "",
        gitCommitSha: String? = nil,
        publishedAt: String? = nil,
        fileCount: Int = 1,
        sizeBytes: Int = 0,
        sourcePack: String? = nil,
        downloadUrl: String = "",
        external: VaultExternalSkillMetadata? = nil
    ) {
        self.origin = origin
        self.vaultId = vaultId
        self.namespace = namespace
        self.slug = slug
        self.folderName = folderName
        self.skillId = skillId
        self.versionId = versionId
        self.versionNumber = versionNumber
        self.label = label
        self.contentHash = contentHash
        self.gitCommitSha = gitCommitSha
        self.publishedAt = publishedAt
        self.fileCount = fileCount
        self.sizeBytes = sizeBytes
        self.sourcePack = sourcePack
        self.downloadUrl = downloadUrl
        self.external = external
    }
}

public struct VaultAddExternalSkillRequest: Sendable, Hashable {
    public var sourceKind: String
    public var upstreamHost: String
    public var owner: String
    public var repo: String?
    public var skillPath: String?
    public var slug: String
    public var ref: String?
    public var trackMode: String

    public init(
        sourceKind: String,
        upstreamHost: String,
        owner: String,
        repo: String? = nil,
        skillPath: String? = nil,
        slug: String,
        ref: String? = nil,
        trackMode: String = "auto"
    ) {
        self.sourceKind = sourceKind
        self.upstreamHost = upstreamHost
        self.owner = owner
        self.repo = repo
        self.skillPath = skillPath
        self.slug = slug
        self.ref = ref
        self.trackMode = trackMode
    }
}

public struct VaultExternalSkillMutationResponse: Codable, Sendable, Hashable {
    public var externalSkill: VaultLockSkillEntry?
    public var lock: VaultProfileLockResponse
}

public struct VaultRemoveExternalSkillResponse: Codable, Sendable, Hashable {
    public var removed: String
    public var lockRevision: Int
    public var lock: VaultProfileLockResponse
}

public struct VaultProfileLockResponse: Codable, Sendable, Hashable {
    public var profile: String
    public var profileId: String
    public var lockRevision: Int
    public var updatedAt: String
    public var packs: [VaultLockPackEntry]
    public var skills: [VaultLockSkillEntry]
}

public struct VaultPackSummary: Codable, Sendable, Hashable, Identifiable {
    public struct ReleaseBrief: Codable, Sendable, Hashable {
        public var id: String
        public var versionNumber: Int
        public var label: String
        public var channel: String
        public var manifestHash: String
        public var publishedAt: String
    }

    public var id: String
    public var vaultId: String
    public var namespace: String
    public var slug: String
    public var name: String
    public var description: String
    public var visibility: String
    public var defaultRelease: ReleaseBrief?
    public var updatedAt: String
}

public struct VaultSubscribePackResponse: Codable, Sendable, Hashable {
    public var subscribedPack: String
    public var pinnedRelease: String
    public var lock: VaultProfileLockResponse
}

public struct VaultProfileUpdateResponse: Codable, Sendable, Hashable {
    public struct PackUpdate: Codable, Sendable, Hashable {
        public var vaultId: String
        public var fromRelease: String
        public var toRelease: String
    }

    public struct SkillChange: Codable, Sendable, Hashable {
        public var pack: String
        public var vaultId: String
        public var action: String
        public var fromVersion: String?
        public var toVersion: String?
    }

    public struct ExternalUpdate: Codable, Sendable, Hashable {
        public var id: String
        public var vaultId: String
        public var trackMode: String
        public var status: String
        public var fromCommitSha: String?
        public var toCommitSha: String?
        public var fromContentHash: String
        public var toContentHash: String?
        public var updatesBehind: Int?
        public var latestCommittedAt: String?
        public var error: String?
    }

    public var profile: String
    public var applied: Bool
    public var hasUpdates: Bool
    public var lockRevision: Int
    public var packUpdates: [PackUpdate]
    public var skillChanges: [SkillChange]
    public var externalUpdates: [ExternalUpdate]?
}

public struct VaultMintedTokenResponse: Codable, Sendable, Hashable {
    public var id: String
    public var token: String
    public var prefix: String
    public var name: String
    public var orgId: String?
    public var scopes: [String]
    public var expiresAt: String?
    public var createdAt: String
}

public struct VaultBundleUrlResponse: Codable, Sendable, Hashable {
    public var url: String
    public var kind: String
    public var ref: String
    public var bundleHash: String
    public var skillCount: Int
    public var ttlSeconds: Int
    public var expiresAt: String
}

// MARK: - Namespace & Disk Layout Helper (<namespace>--<slug>)

public struct VaultMigrationResult: Sendable, Hashable {
    public var oldSlug: String
    public var newFolderName: String
    public var vaultId: String
    public var newPath: String
    public var updatedSymlinks: [String]
}

public enum VaultNamespaceHelper {
    public static func parseFolderName(_ folderName: String) -> (namespace: String, slug: String)? {
        guard let range = folderName.range(of: "--") else { return nil }
        let ns = String(folderName[..<range.lowerBound]).lowercased()
        let slug = String(folderName[range.upperBound...]).lowercased()
        guard !ns.isEmpty, !slug.isEmpty, !slug.contains("--") else { return nil }
        return (ns, slug)
    }

    public static func folderName(namespace: String, slug: String) -> String {
        "\(namespace.lowercased())--\(slug.lowercased())"
    }

    public static func vaultId(namespace: String, slug: String) -> String {
        "\(namespace.lowercased())/\(slug.lowercased())"
    }

    /// Migrates a legacy un-namespaced skill in `~/.agents/skills/<slug>` to
    /// `~/.agents/skills/<namespace>--<slug>` atomically and updates all harness symlinks.
    public static func migrateLegacySkillToNamespaced(
        slug: String,
        namespace: String,
        store: ShelfStore,
        stampVaultMetadata: Bool = true
    ) throws -> VaultMigrationResult {
        let fm = FileManager.default
        let agentsDir = (store.userHome as NSString).appendingPathComponent(".agents/skills")
        guard !namespace.isEmpty,
              namespace != ".",
              namespace != "..",
              !namespace.contains("/"),
              !namespace.contains("\\"),
              !namespace.contains(".."),
              !namespace.contains("--")
        else {
            throw VaultClientError.apiError(
                status: 400,
                code: "invalid_namespace",
                message: "Cannot migrate skill using invalid namespace '\(namespace)'."
            )
        }
        guard !slug.isEmpty,
              slug != ".",
              slug != "..",
              !slug.contains("/"),
              !slug.contains("\\"),
              !slug.contains(".."),
              !slug.contains("--")
        else {
            throw VaultClientError.apiError(
                status: 400,
                code: "invalid_slug",
                message: "Cannot migrate nested or invalid skill slug '\(slug)'."
            )
        }
        let oldPath = (agentsDir as NSString).appendingPathComponent(slug)
        let targetFolder = folderName(namespace: namespace, slug: slug)
        let newPath = (agentsDir as NSString).appendingPathComponent(targetFolder)
        let vId = vaultId(namespace: namespace, slug: slug)

        guard fm.fileExists(atPath: oldPath),
              ((oldPath as NSString).deletingLastPathComponent == agentsDir)
        else {
            throw VaultClientError.localSkillNotFound(oldPath)
        }

        let oldRealBeforeMove = ShelfStore.resolveRealPath(oldPath)

        if oldPath != newPath {
            if fm.fileExists(atPath: newPath) {
                throw VaultClientError.apiError(
                    status: 409,
                    code: "target_exists",
                    message: "Namespaced folder \(targetFolder) already exists."
                )
            }
            try fm.moveItem(atPath: oldPath, toPath: newPath)
        }

        // Update SKILL.md metadata.vault_id when requested (skipped by publishSkill so disk hash stays verbatim)
        if stampVaultMetadata {
            let skillMdPath = (newPath as NSString).appendingPathComponent("SKILL.md")
            if let rawMd = try? String(contentsOfFile: skillMdPath, encoding: .utf8) {
                let updated = stampFrontmatter(rawMd, vaultId: vId, version: nil, contentHash: nil)
                if updated != rawMd {
                    try updated.write(toFile: skillMdPath, atomically: true, encoding: .utf8)
                }
            }
        }

        // Atomically re-point harness and workspace symlinks that pointed to the old un-namespaced path
        var state = store.loadState()
        let knownDirs = HarnessCatalog.knownApps(home: store.userHome)
            .filter { $0.deliveryKind == .localDir }
            .map { PathUtils.expandTilde($0.globalPath, home: store.userHome) }
        let extraDirs = HarnessCatalog.extraAppPaths(home: store.userHome).map(\.path)
        let customDirs = (state.customHarnesses ?? [])
            .map { PathUtils.expandTilde($0.globalPath, home: store.userHome) }

        // Scan watched folders directly + workspace repo subdirs (home, ~/Projects, ~/Developer, ~/Documents/Skills)
        var repoSkillDirs: [String] = []
        let repoSkillSubdirs = [
            ".claude/skills", ".agents/skills", ".cursor/skills", ".codex/skills", ".gemini/skills",
            ".grok/skills", ".openclaw/skills", ".kiro/skills", ".copilot/skills", ".hermes/skills", "skills"
        ]
        var candidateRoots: [String] = []
        for watch in state.customWatchFolders {
            let expanded = PathUtils.expandTilde(watch, home: store.userHome)
            candidateRoots.append(expanded)
            repoSkillDirs.append(expanded)
        }
        let parentScanContainers = [
            store.userHome,
            (store.userHome as NSString).appendingPathComponent("Projects"),
            (store.userHome as NSString).appendingPathComponent("Developer"),
            (store.userHome as NSString).appendingPathComponent("Documents/Skills")
        ]
        for container in parentScanContainers {
            if let entries = try? fm.contentsOfDirectory(atPath: container) {
                for entry in entries where !entry.hasPrefix(".") {
                    candidateRoots.append((container as NSString).appendingPathComponent(entry))
                }
            }
        }
        for root in Set(candidateRoots) {
            for sub in repoSkillSubdirs {
                let subPath = (root as NSString).appendingPathComponent(sub)
                if fm.fileExists(atPath: subPath) {
                    repoSkillDirs.append(subPath)
                }
            }
        }

        let appDirs = Array(Set(knownDirs + extraDirs + customDirs + repoSkillDirs))

        let oldCanonicalTargets: Set<String> = [
            URL(fileURLWithPath: oldPath).standardizedFileURL.path,
            URL(fileURLWithPath: oldRealBeforeMove).standardizedFileURL.path
        ]
        var updatedSymlinks: [String] = []

        for dir in appDirs {
            guard fm.fileExists(atPath: dir),
                  let entries = try? fm.contentsOfDirectory(atPath: dir)
            else { continue }
            let realDir = ShelfStore.resolveRealPath(dir)
            for entry in entries {
                let linkPath = (dir as NSString).appendingPathComponent(entry)
                guard let attrs = try? fm.attributesOfItem(atPath: linkPath),
                      let type = attrs[.type] as? FileAttributeType,
                      type == .typeSymbolicLink,
                      let dest = try? fm.destinationOfSymbolicLink(atPath: linkPath)
                else { continue }

                let resolvedLexical = dest.hasPrefix("/")
                    ? URL(fileURLWithPath: dest).standardizedFileURL.path
                    : URL(fileURLWithPath: dir).appendingPathComponent(dest).standardizedFileURL.path
                let resolvedRealBase = dest.hasPrefix("/")
                    ? URL(fileURLWithPath: dest).standardizedFileURL.path
                    : URL(fileURLWithPath: realDir).appendingPathComponent(dest).standardizedFileURL.path

                if oldCanonicalTargets.contains(resolvedLexical) || oldCanonicalTargets.contains(resolvedRealBase) {
                    let newLinkName = entry.lowercased() == slug.lowercased() ? targetFolder : entry
                    let newLink = (dir as NSString).appendingPathComponent(newLinkName)
                    // Never delete a real (non-symlink) directory or file at newLink
                    if newLink != linkPath,
                       !ShelfStore.isSymbolicLink(atPath: newLink),
                       fm.fileExists(atPath: newLink) {
                        continue
                    }
                    do {
                        if ShelfStore.isSymbolicLink(atPath: linkPath) {
                            try fm.removeItem(atPath: linkPath)
                        }
                        if newLink != linkPath, ShelfStore.isSymbolicLink(atPath: newLink) {
                            try fm.removeItem(atPath: newLink)
                        }
                        try fm.createSymbolicLink(atPath: newLink, withDestinationPath: newPath)
                        updatedSymlinks.append(newLink)
                    } catch {
                        // Isolate per-symlink errors so remaining links, state.json, and versions.json still migrate
                        continue
                    }
                }
            }
        }

        // Keep state.json (skillSets, disabledSkills, cloudTargetSkills) aligned with the migrated slug/realPath
        var stateChanged = false
        let oldId = PathUtils.sha1Prefix(oldRealBeforeMove, length: 16)
        let newId = PathUtils.sha1Prefix(ShelfStore.resolveRealPath(newPath), length: 16)
        if var sets = state.skillSets {
            for idx in sets.indices {
                if sets[idx].skillSlugs.contains(where: { $0.lowercased() == slug.lowercased() }) {
                    sets[idx].skillSlugs = sets[idx].skillSlugs.map {
                        $0.lowercased() == slug.lowercased() ? targetFolder : $0
                    }
                    stateChanged = true
                }
            }
            state.skillSets = sets
        }
        if !state.disabledSkills.isEmpty {
            let newPathTilde = PathUtils.toTilde(newPath, home: store.userHome)
            for idx in state.disabledSkills.indices {
                let rec = state.disabledSkills[idx]
                let origExpanded = PathUtils.expandTilde(rec.originalPath, home: store.userHome)
                let origParent = (origExpanded as NSString).deletingLastPathComponent
                let origNormalized = URL(fileURLWithPath: origExpanded).standardizedFileURL.path
                let targetMatchesOld: Bool = {
                    guard let rawTarget = rec.symlinkTarget, !rawTarget.isEmpty else { return false }
                    let expanded = PathUtils.expandTilde(rawTarget, home: store.userHome)
                    let resolvedLexical: String
                    let resolvedRealParent: String
                    if expanded.hasPrefix("/") {
                        resolvedLexical = URL(fileURLWithPath: expanded).standardizedFileURL.path
                        resolvedRealParent = resolvedLexical
                    } else {
                        resolvedLexical = URL(fileURLWithPath: origParent).appendingPathComponent(expanded).standardizedFileURL.path
                        resolvedRealParent = URL(fileURLWithPath: ShelfStore.resolveRealPath(origParent)).appendingPathComponent(expanded).standardizedFileURL.path
                    }
                    return oldCanonicalTargets.contains(resolvedLexical) || oldCanonicalTargets.contains(resolvedRealParent)
                }()
                let origMatchesOld = oldCanonicalTargets.contains(origNormalized)
                if rec.skillId == oldId || targetMatchesOld || origMatchesOld {
                    state.disabledSkills[idx].skillId = newId
                    state.disabledSkills[idx].slug = targetFolder
                    if targetMatchesOld {
                        state.disabledSkills[idx].symlinkTarget = newPath
                    }
                    if origMatchesOld {
                        state.disabledSkills[idx].originalPath = newPathTilde
                    } else if rec.isSymlink {
                        let parent = (origExpanded as NSString).deletingLastPathComponent
                        let leaf = (origExpanded as NSString).lastPathComponent
                        if leaf.lowercased() == slug.lowercased() {
                            let updatedOrig = (parent as NSString).appendingPathComponent(targetFolder)
                            state.disabledSkills[idx].originalPath = PathUtils.toTilde(updatedOrig, home: store.userHome)
                        }
                    }
                    stateChanged = true
                }
            }
        }
        if var cloudTargets = state.cloudTargetSkills {
            for (k, slugs) in cloudTargets {
                if slugs.contains(where: { $0.lowercased() == slug.lowercased() }) {
                    cloudTargets[k] = slugs.map { $0.lowercased() == slug.lowercased() ? targetFolder : $0 }
                    stateChanged = true
                }
            }
            state.cloudTargetSkills = cloudTargets
        }
        if stateChanged {
            try? store.saveState(state)
        }

        // Migrate versions.json key if present
        let versionStore = SkillVersionStore(store: store)
        var index = versionStore.loadIndex()
        let oldKey = slug.lowercased()
        let newKey = targetFolder.lowercased()
        if var hist = index.skills.removeValue(forKey: oldKey) {
            hist.slug = targetFolder
            hist.provenance.kind = .skillVault
            hist.provenance.sourceRef = vId
            index.skills[newKey] = hist
            try? versionStore.saveIndex(index)
        }

        return VaultMigrationResult(
            oldSlug: slug,
            newFolderName: targetFolder,
            vaultId: vId,
            newPath: newPath,
            updatedSymlinks: updatedSymlinks
        )
    }

    /// Updates `metadata.vault_id`, `metadata.version`, and/or `metadata.content_hash`
    /// in YAML frontmatter without disturbing existing keys or body text.
    public static func stampFrontmatter(
        _ markdown: String,
        vaultId: String?,
        version: String?,
        contentHash: String?
    ) -> String {
        var desired: [(String, String)] = []
        if let version, !version.isEmpty { desired.append(("version", version)) }
        if let vaultId, !vaultId.isEmpty { desired.append(("vault_id", vaultId)) }
        if let contentHash, !contentHash.isEmpty { desired.append(("content_hash", contentHash)) }
        guard !desired.isEmpty else { return markdown }

        let eol = markdown.contains("\r\n") ? "\r\n" : "\n"
        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        guard let split = FrontmatterParser.splitFrontmatter(normalized) else {
            let metaLines = desired.map {
                "  \($0.0): \"\(FrontmatterParser.escapeYamlDoubleQuoted($0.1))\""
            }.joined(separator: eol)
            return "---\(eol)metadata:\(eol)\(metaLines)\(eol)---\(eol)\(markdown)"
        }

        var lines = split.yamlLines

        if let metaIdx = lines.firstIndex(where: { line in
            !line.hasPrefix(" ") && !line.hasPrefix("\t") &&
            line.trimmingCharacters(in: .whitespaces).hasPrefix("metadata:")
        }) {
            if FrontmatterParser.isInlineEmptyMappingLine(lines[metaIdx], key: "metadata") {
                lines[metaIdx] = "metadata:"
            }
            var blockEnd = metaIdx + 1
            while blockEnd < lines.count {
                let line = lines[blockEnd]
                if line.trimmingCharacters(in: .whitespaces).isEmpty || line.hasPrefix(" ") || line.hasPrefix("\t") {
                    blockEnd += 1
                } else {
                    break
                }
            }
            var blockLines = Array(lines[(metaIdx + 1)..<blockEnd])
            for (key, value) in desired {
                let escaped = FrontmatterParser.escapeYamlDoubleQuoted(value)
                if let idx = blockLines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("\(key):") }) {
                    let prefixSpaces = String(blockLines[idx].prefix(while: { $0 == " " || $0 == "\t" }))
                    let indent = prefixSpaces.isEmpty ? "  " : prefixSpaces
                    blockLines[idx] = "\(indent)\(key): \"\(escaped)\""
                } else {
                    blockLines.append("  \(key): \"\(escaped)\"")
                }
            }
            lines.replaceSubrange((metaIdx + 1)..<blockEnd, with: blockLines)
        } else {
            lines.append("metadata:")
            for (key, value) in desired {
                let escaped = FrontmatterParser.escapeYamlDoubleQuoted(value)
                lines.append("  \(key): \"\(escaped)\"")
            }
        }

        let bodySuffix = split.bodyLines.isEmpty ? "" : eol + split.bodyLines.joined(separator: eol)
        return "---\(eol)\(lines.joined(separator: eol))\(eol)---\(bodySuffix)"
    }
}
