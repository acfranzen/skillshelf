import Foundation

public enum SkillAppKind: String, Codable, Sendable, CaseIterable {
    case link
    case copy
    case broken
}

public enum HarnessDeliveryKind: String, Codable, Sendable, CaseIterable {
    case localDir = "local-dir"
    case localManifest = "local-manifest"
    case cloudExport = "cloud-export"
}

public enum SyncReconcileMode: String, Codable, Sendable, CaseIterable {
    case additive
    case mirror
}

public enum StoreCategory: String, Codable, Sendable, CaseIterable {
    case shared
    case app
    case plugin
    case project
}

public struct SkillAppEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(app):\(path)" }
    public var app: String
    public var path: String
    public var kind: SkillAppKind
    public var enabled: Bool
    public var drifted: Bool?
    public var targetPath: String?
    public var surfaces: [String]?

    public init(
        app: String,
        path: String,
        kind: SkillAppKind,
        enabled: Bool,
        drifted: Bool? = nil,
        targetPath: String? = nil,
        surfaces: [String]? = nil
    ) {
        self.app = app
        self.path = path
        self.kind = kind
        self.enabled = enabled
        self.drifted = drifted
        self.targetPath = targetPath
        self.surfaces = surfaces
    }
}

public struct SkillStore: Codable, Sendable, Hashable {
    public var key: String
    public var label: String
    public var path: String
    public var category: StoreCategory?
    public var appKey: String?

    public init(
        key: String,
        label: String,
        path: String,
        category: StoreCategory? = nil,
        appKey: String? = nil
    ) {
        self.key = key
        self.label = label
        self.path = path
        self.category = category
        self.appKey = appKey
    }
}

public enum JSONValue: Codable, Sendable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? container.decode(Double.self) {
            self = .number(n)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            self = .null
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .number(let n): try container.encode(n)
        case .bool(let b): try container.encode(b)
        case .array(let a): try container.encode(a)
        case .object(let o): try container.encode(o)
        case .null: try container.encodeNil()
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

public struct Skill: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var slug: String
    public var description: String
    public var prompt: String
    public var realPath: String
    public var store: SkillStore
    public var updatedAt: String
    public var fileCount: Int
    public var sizeBytes: Int
    public var apps: [SkillAppEntry]
    public var frontmatter: [String: JSONValue]?
    public var invalid: Bool?
    public var error: String?

    public init(
        id: String,
        name: String,
        slug: String,
        description: String,
        prompt: String,
        realPath: String,
        store: SkillStore,
        updatedAt: String,
        fileCount: Int,
        sizeBytes: Int,
        apps: [SkillAppEntry],
        frontmatter: [String: JSONValue]? = nil,
        invalid: Bool? = nil,
        error: String? = nil
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.description = description
        self.prompt = prompt
        self.realPath = realPath
        self.store = store
        self.updatedAt = updatedAt
        self.fileCount = fileCount
        self.sizeBytes = sizeBytes
        self.apps = apps
        self.frontmatter = frontmatter
        self.invalid = invalid
        self.error = error
    }

    public var hasAttention: Bool {
        if invalid == true { return true }
        return apps.contains { $0.kind == .broken || $0.kind == .copy || $0.drifted == true }
    }

    public var activeHarnessCount: Int {
        apps.filter { $0.enabled && $0.kind != .broken }.count
    }

    public var declaredVersion: String? {
        FrontmatterParser.extractVersion(from: frontmatter)
    }
}

public struct AppDefinition: Codable, Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var globalPath: String
    public var projectRelativePath: String?
    public var iconName: String?
    public var deliveryKind: HarnessDeliveryKind?

    public init(
        key: String,
        label: String,
        globalPath: String,
        projectRelativePath: String? = nil,
        iconName: String? = nil,
        deliveryKind: HarnessDeliveryKind? = .localDir
    ) {
        self.key = key
        self.label = label
        self.globalPath = globalPath
        self.projectRelativePath = projectRelativePath
        self.iconName = iconName
        self.deliveryKind = deliveryKind
    }
}

public struct DetectedApp: Codable, Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var path: String
    public var count: Int
    public var activeCount: Int
    public var exists: Bool
    public var deliveryKind: HarnessDeliveryKind?

    public init(
        key: String,
        label: String,
        path: String,
        count: Int,
        activeCount: Int,
        exists: Bool,
        deliveryKind: HarnessDeliveryKind? = .localDir
    ) {
        self.key = key
        self.label = label
        self.path = path
        self.count = count
        self.activeCount = activeCount
        self.exists = exists
        self.deliveryKind = deliveryKind
    }
}

public struct DetectedStore: Codable, Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var path: String
    public var count: Int
    public var category: StoreCategory?
    public var appKey: String?

    public init(
        key: String,
        label: String,
        path: String,
        count: Int,
        category: StoreCategory? = nil,
        appKey: String? = nil
    ) {
        self.key = key
        self.label = label
        self.path = path
        self.count = count
        self.category = category
        self.appKey = appKey
    }
}

public struct ShelfSummary: Codable, Sendable, Hashable {
    public var totalSkills: Int
    public var totalPlaces: Int
    public var totalApps: Int
    public var totalStores: Int
    public var worthALookCount: Int

    public init(
        totalSkills: Int,
        totalPlaces: Int,
        totalApps: Int,
        totalStores: Int,
        worthALookCount: Int
    ) {
        self.totalSkills = totalSkills
        self.totalPlaces = totalPlaces
        self.totalApps = totalApps
        self.totalStores = totalStores
        self.worthALookCount = worthALookCount
    }
}

public struct ScanResult: Codable, Sendable, Hashable {
    public var skills: [Skill]
    public var apps: [DetectedApp]
    public var stores: [DetectedStore]
    public var summary: ShelfSummary
    public var scannedAt: String
    public var watchedFolders: [String]

    public init(
        skills: [Skill],
        apps: [DetectedApp],
        stores: [DetectedStore],
        summary: ShelfSummary,
        scannedAt: String,
        watchedFolders: [String]
    ) {
        self.skills = skills
        self.apps = apps
        self.stores = stores
        self.summary = summary
        self.scannedAt = scannedAt
        self.watchedFolders = watchedFolders
    }

    public static var empty: ScanResult {
        ScanResult(
            skills: [],
            apps: [],
            stores: [],
            summary: ShelfSummary(totalSkills: 0, totalPlaces: 0, totalApps: 0, totalStores: 0, worthALookCount: 0),
            scannedAt: ISO8601DateFormatter().string(from: Date()),
            watchedFolders: []
        )
    }
}

public struct CustomHarness: Codable, Sendable, Hashable, Identifiable {
    public var id: String { key }
    public var key: String
    public var label: String
    public var globalPath: String
    public var enabled: Bool?
    public var deliveryKind: HarnessDeliveryKind?

    public init(
        key: String,
        label: String,
        globalPath: String,
        enabled: Bool? = true,
        deliveryKind: HarnessDeliveryKind? = .localDir
    ) {
        self.key = key
        self.label = label
        self.globalPath = globalPath
        self.enabled = enabled
        self.deliveryKind = deliveryKind
    }
}

public struct SkillSet: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var description: String?
    public var skillSlugs: [String]
    public var targetHarnesses: [String]
    public var mode: SyncReconcileMode
    public var updatedAt: String
    public var lastSyncedAt: String?
    public var exportDir: String?
    public var exportZip: String?
    public var exportScript: String?

    public init(
        id: String,
        name: String,
        description: String? = nil,
        skillSlugs: [String],
        targetHarnesses: [String],
        mode: SyncReconcileMode = .additive,
        updatedAt: String,
        lastSyncedAt: String? = nil,
        exportDir: String? = nil,
        exportZip: String? = nil,
        exportScript: String? = nil
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.skillSlugs = skillSlugs
        self.targetHarnesses = targetHarnesses
        self.mode = mode
        self.updatedAt = updatedAt
        self.lastSyncedAt = lastSyncedAt
        self.exportDir = exportDir
        self.exportZip = exportZip
        self.exportScript = exportScript
    }
}

public struct SyncSettings: Codable, Sendable, Hashable {
    public var autoSyncWatcher: Bool
    public var notificationsEnabled: Bool?
    public var defaultMode: SyncReconcileMode
    public var canonicalVaultPath: String
    public var remoteOrigin: String?
    public var lastSyncedAt: String?

    public init(
        autoSyncWatcher: Bool = false,
        notificationsEnabled: Bool? = nil,
        defaultMode: SyncReconcileMode = .additive,
        canonicalVaultPath: String = "~/.agents/skills",
        remoteOrigin: String? = nil,
        lastSyncedAt: String? = nil
    ) {
        self.autoSyncWatcher = autoSyncWatcher
        self.notificationsEnabled = notificationsEnabled
        self.defaultMode = defaultMode
        self.canonicalVaultPath = canonicalVaultPath
        self.remoteOrigin = remoteOrigin
        self.lastSyncedAt = lastSyncedAt
    }
}

public struct DisabledSkillRecord: Codable, Sendable, Hashable {
    public var skillId: String
    public var app: String
    public var slug: String
    public var originalPath: String
    public var quarantinePath: String
    public var isSymlink: Bool
    public var symlinkTarget: String?
    public var disabledAt: String

    public init(
        skillId: String,
        app: String,
        slug: String,
        originalPath: String,
        quarantinePath: String,
        isSymlink: Bool,
        symlinkTarget: String? = nil,
        disabledAt: String
    ) {
        self.skillId = skillId
        self.app = app
        self.slug = slug
        self.originalPath = originalPath
        self.quarantinePath = quarantinePath
        self.isSymlink = isSymlink
        self.symlinkTarget = symlinkTarget
        self.disabledAt = disabledAt
    }
}

public struct ShelfStateFile: Codable, Sendable, Hashable {
    public var disabledSkills: [DisabledSkillRecord]
    public var customWatchFolders: [String]
    public var customHarnesses: [CustomHarness]?
    public var dismissedIssues: [String]?
    public var skillSets: [SkillSet]?
    public var syncSettings: SyncSettings?
    public var cloudTargetSkills: [String: [String]]?
    public var lastScanAt: String?

    public init(
        disabledSkills: [DisabledSkillRecord] = [],
        customWatchFolders: [String] = [],
        customHarnesses: [CustomHarness]? = [],
        dismissedIssues: [String]? = [],
        skillSets: [SkillSet]? = [],
        syncSettings: SyncSettings? = SyncSettings(),
        cloudTargetSkills: [String: [String]]? = [:],
        lastScanAt: String? = nil
    ) {
        self.disabledSkills = disabledSkills
        self.customWatchFolders = customWatchFolders
        self.customHarnesses = customHarnesses
        self.dismissedIssues = dismissedIssues
        self.skillSets = skillSets
        self.syncSettings = syncSettings
        self.cloudTargetSkills = cloudTargetSkills
        self.lastScanAt = lastScanAt
    }
}

public struct VaultManifestSkillEntry: Codable, Sendable, Hashable {
    public var slug: String
    public var name: String
    public var description: String
    public var contentHash: String
    public var fileCount: Int
    public var updatedAt: String

    public init(
        slug: String,
        name: String,
        description: String,
        contentHash: String,
        fileCount: Int,
        updatedAt: String
    ) {
        self.slug = slug
        self.name = name
        self.description = description
        self.contentHash = contentHash
        self.fileCount = fileCount
        self.updatedAt = updatedAt
    }
}

public struct VaultManifest: Codable, Sendable, Hashable {
    public var schemaVersion: Int
    public var updatedAt: String
    public var canonicalVaultPath: String
    public var remoteOrigin: String?
    public var skills: [VaultManifestSkillEntry]
    public var sets: [SkillSet]

    public init(
        schemaVersion: Int = 1,
        updatedAt: String,
        canonicalVaultPath: String,
        remoteOrigin: String? = nil,
        skills: [VaultManifestSkillEntry],
        sets: [SkillSet]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.canonicalVaultPath = canonicalVaultPath
        self.remoteOrigin = remoteOrigin
        self.skills = skills
        self.sets = sets
    }
}

public struct SyncExportArtifact: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var label: String
    public var kind: String // "set" | "harness"
    public var skillCount: Int
    public var folderPath: String
    public var zipPath: String
    public var scriptPath: String?
    public var individualZipsDir: String?

    public init(
        id: String,
        label: String,
        kind: String,
        skillCount: Int,
        folderPath: String,
        zipPath: String,
        scriptPath: String? = nil,
        individualZipsDir: String? = nil
    ) {
        self.id = id
        self.label = label
        self.kind = kind
        self.skillCount = skillCount
        self.folderPath = folderPath
        self.zipPath = zipPath
        self.scriptPath = scriptPath
        self.individualZipsDir = individualZipsDir
    }
}

public struct SyncEntryRef: Codable, Sendable, Hashable {
    public var slug: String
    public var harness: String
    public var path: String

    public init(slug: String, harness: String, path: String) {
        self.slug = slug
        self.harness = harness
        self.path = path
    }
}

public struct SyncReport: Codable, Sendable, Hashable {
    public var syncedAt: String
    public var vaultPath: String
    public var consolidatedCount: Int
    public var backedUpPaths: [String]
    public var linkedEntries: [SyncEntryRef]
    public var disabledEntries: [SyncEntryRef]
    public var exports: [SyncExportArtifact]
    public var manifestPath: String
    public var warnings: [String]

    public init(
        syncedAt: String,
        vaultPath: String,
        consolidatedCount: Int,
        backedUpPaths: [String],
        linkedEntries: [SyncEntryRef],
        disabledEntries: [SyncEntryRef],
        exports: [SyncExportArtifact],
        manifestPath: String,
        warnings: [String]
    ) {
        self.syncedAt = syncedAt
        self.vaultPath = vaultPath
        self.consolidatedCount = consolidatedCount
        self.backedUpPaths = backedUpPaths
        self.linkedEntries = linkedEntries
        self.disabledEntries = disabledEntries
        self.exports = exports
        self.manifestPath = manifestPath
        self.warnings = warnings
    }
}

public enum SkillIssueType: String, Codable, Sendable {
    case broken
    case drift
    case duplicate
}

public enum SkillIssueSeverity: String, Codable, Sendable {
    case error
    case warning
    case info
}

public struct SkillIssueLocation: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(app):\(path)" }
    public var app: String
    public var appLabel: String
    public var path: String
    public var kind: String // "copy" | "symlink" | "broken" | "store"
    public var size: String?
    public var sizeBytes: Int?
    public var updatedAt: String?
    public var diffSnippet: String?
    public var detail: String?

    public init(
        app: String,
        appLabel: String,
        path: String,
        kind: String,
        size: String? = nil,
        sizeBytes: Int? = nil,
        updatedAt: String? = nil,
        diffSnippet: String? = nil,
        detail: String? = nil
    ) {
        self.app = app
        self.appLabel = appLabel
        self.path = path
        self.kind = kind
        self.size = size
        self.sizeBytes = sizeBytes
        self.updatedAt = updatedAt
        self.diffSnippet = diffSnippet
        self.detail = detail
    }
}

public struct SkillIssue: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var slug: String
    public var type: SkillIssueType
    public var typeLabel: String
    public var severity: SkillIssueSeverity
    public var summary: String
    public var detail: String
    public var recommendation: String
    public var locations: [SkillIssueLocation]
    public var canRepair: Bool?
    public var canConsolidate: Bool?
    public var canLink: Bool?
    public var canRemove: Bool?

    public init(
        id: String,
        name: String,
        slug: String,
        type: SkillIssueType,
        typeLabel: String,
        severity: SkillIssueSeverity,
        summary: String,
        detail: String,
        recommendation: String,
        locations: [SkillIssueLocation],
        canRepair: Bool? = nil,
        canConsolidate: Bool? = nil,
        canLink: Bool? = nil,
        canRemove: Bool? = nil
    ) {
        self.id = id
        self.name = name
        self.slug = slug
        self.type = type
        self.typeLabel = typeLabel
        self.severity = severity
        self.summary = summary
        self.detail = detail
        self.recommendation = recommendation
        self.locations = locations
        self.canRepair = canRepair
        self.canConsolidate = canConsolidate
        self.canLink = canLink
        self.canRemove = canRemove
    }
}

public enum DiffLineKind: String, Codable, Sendable {
    case add
    case delete
    case normal
}

public struct DiffLine: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(lineA ?? -1):\(lineB ?? -1):\(type.rawValue):\(content.hashValue)" }
    public var type: DiffLineKind
    public var content: String
    public var lineA: Int?
    public var lineB: Int?

    public init(type: DiffLineKind, content: String, lineA: Int? = nil, lineB: Int? = nil) {
        self.type = type
        self.content = content
        self.lineA = lineA
        self.lineB = lineB
    }
}

public struct SkillDiffResult: Codable, Sendable, Hashable {
    public var fileA: String
    public var fileB: String
    public var lines: [DiffLine]
    public var unified: String
    public var additions: Int
    public var deletions: Int

    public init(
        fileA: String,
        fileB: String,
        lines: [DiffLine],
        unified: String,
        additions: Int,
        deletions: Int
    ) {
        self.fileA = fileA
        self.fileB = fileB
        self.lines = lines
        self.unified = unified
        self.additions = additions
        self.deletions = deletions
    }
}

public struct ShelfPack: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var label: String
    public var description: String
    public var skills: [Skill]
    public var harnesses: [String]

    public init(
        id: String,
        name: String,
        label: String,
        description: String,
        skills: [Skill],
        harnesses: [String]
    ) {
        self.id = id
        self.name = name
        self.label = label
        self.description = description
        self.skills = skills
        self.harnesses = harnesses
    }
}

public enum PackGallerySegment: Sendable, Hashable, Identifiable {
    case collapsedGrid([ShelfPack])
    case expandedPack(ShelfPack)

    public var id: String {
        switch self {
        case .collapsedGrid(let packs):
            return "collapsed:" + packs.map(\.id).joined(separator: "|")
        case .expandedPack(let pack):
            return "expanded:" + pack.id
        }
    }
}

public extension ShelfPack {
    /// Splits plugin packs into consecutive collapsed-card grids interrupted by
    /// each expanded pack so opening a pack pushes subsequent packs below its
    /// open skill cards instead of detaching expanded trays at the bottom.
    static func gallerySegments(
        for packs: [ShelfPack],
        expandedPackKeys: Set<String>
    ) -> [PackGallerySegment] {
        var segments: [PackGallerySegment] = []
        var collapsedRun: [ShelfPack] = []

        func flushCollapsedRun() {
            guard !collapsedRun.isEmpty else { return }
            segments.append(.collapsedGrid(collapsedRun))
            collapsedRun.removeAll(keepingCapacity: true)
        }

        for pack in packs {
            if expandedPackKeys.contains(pack.id) {
                flushCollapsedRun()
                segments.append(.expandedPack(pack))
            } else {
                collapsedRun.append(pack)
            }
        }
        flushCollapsedRun()
        return segments
    }
}
