import Foundation
import AppKit
import Observation
import os
import ServiceManagement
import SkillShelfCore

public enum SidebarSelection: Hashable {
    case all
    case vaultCloud
    case unsavedLocal
    case community
    case builtInAndPlugins
    case attention
    case discover
    case set(String)
    case vaultPack(String)
    case app(String, subStoreKey: String? = nil)
    case repo(String, harnessKey: String? = nil)
    case store(String)
}

public enum SkillOriginTier: Equatable {
    case skillVault(VaultSkillCloudStatus)
    case trackedExternal(
        iconKey: String,
        sourceRef: String?,
        isCloudProfile: Bool,
        updateAvailable: Bool,
        externalEntryId: String?,
        externalVaultId: String?
    )
    case unsavedLocal

    public var isManaged: Bool {
        switch self {
        case .skillVault, .trackedExternal: return true
        case .unsavedLocal: return false
        }
    }
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case library, sources, skillSets, harnesses, locations

    var id: Self { self }

    var title: String {
        switch self {
        case .library: "Library"
        case .sources: "Sources"
        case .skillSets: "Skill Sets"
        case .harnesses: "Harnesses"
        case .locations: "Folders"
        }
    }
}

private enum SidebarDefaultsKey {
    static let sectionOrder = "skillshelf.sidebar.sectionOrder"
    static let collapsedSections = "skillshelf.sidebar.collapsedSections"
    static let hiddenHarnesses = "skillshelf.sidebar.hiddenHarnesses"
    static let sortOrder = "skillshelf.library.sortOrder"
}

public enum SkillSortOrder: String, CaseIterable, Identifiable {
    case mostUsed = "Most Used (30d)"
    case mostUsedAllTime = "Most Used (All Time)"
    case recentlyUsed = "Recently Used"
    case nameAsc = "Name (A–Z)"
    case nameDesc = "Name (Z–A)"
    case updated = "Recently Updated"
    case oldest = "Oldest Updated"
    case activeFirst = "Active First"
    case mostHarnesses = "Most Harnesses"

    public var id: String { rawValue }

    public var isUsageSort: Bool {
        switch self {
        case .mostUsed, .mostUsedAllTime, .recentlyUsed:
            return true
        default:
            return false
        }
    }
}

public enum BrowserLayoutMode: String, CaseIterable, Identifiable {
    case cards = "Cards"
    case list = "List"

    public var id: String { rawValue }
}

public struct NotchToastPayload: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var symbol: String
    public var isWarning: Bool
    public var isLoading: Bool
    /// Optional determinate progress (`0.0...1.0`). When `isLoading == true` and `progress == nil`,
    /// renders a smooth indeterminate sliding bar.
    public var progress: Double?

    public init(
        title: String,
        subtitle: String,
        symbol: String,
        isWarning: Bool = false,
        isLoading: Bool = false,
        progress: Double? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.isWarning = isWarning
        self.isLoading = isLoading
        self.progress = progress
    }
}

public enum MenuActivityKind: String, Sendable {
    case issue
    case newSkill
    case sync
    case scan
}

public struct MenuActivityItem: Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var kind: MenuActivityKind
    public var title: String
    public var subtitle: String
    public var timestamp: Date
    public var skillSlug: String?

    public init(
        kind: MenuActivityKind,
        title: String,
        subtitle: String,
        timestamp: Date = Date(),
        skillSlug: String? = nil
    ) {
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.timestamp = timestamp
        self.skillSlug = skillSlug
    }
}

public enum SystemNotificationAction: Equatable, Sendable {
    case openFlaggedTriage
    case quickLookSkill(slug: String)
}

public struct SystemNotificationPayload: Equatable, Sendable {
    public var identifier: String
    public var title: String
    public var body: String
    public var action: SystemNotificationAction

    public init(identifier: String, title: String, body: String, action: SystemNotificationAction) {
        self.identifier = identifier
        self.title = title
        self.body = body
        self.action = action
    }
}

public struct ConfirmationOperationRow: Identifiable, Hashable {
    public var id: String { "\(badge):\(path)" }
    public var label: String
    public var badge: String
    public var path: String
}

public struct PendingConfirmation: Identifiable {
    public enum Kind {
        case disableApp(skill: Skill, appKey: String)
        case disableSkill(skill: Skill)
        case disablePack(pack: ShelfPack)
        case deleteSkill(skill: Skill)
    }

    public var id = UUID()
    public var kind: Kind
    public var title: String
    public var headerBadge: String
    public var description: String
    public var confirmButtonTitle: String
    public var isDestructiveDelete: Bool
    public var operations: [ConfirmationOperationRow]
}

public struct DiffInspectorContext: Identifiable {
    public let id = UUID()
    public var skillName: String
    public var slug: String
    public var appKeyA: String
    public var appLabelA: String
    public var pathA: String
    public var appKeyB: String
    public var appLabelB: String
    public var pathB: String
    public var diff: SkillDiffResult? = nil
    public var splitRows: [SideBySideDiffRow] = []
}

struct SkillSearchFields: Sendable {
    let name: String
    let slug: String
    let description: String
    let store: String
    let harnesses: [String]

    init(_ skill: Skill) {
        name = skill.name.lowercased()
        slug = skill.slug.lowercased()
        description = skill.description.lowercased()
        store = skill.store.label.lowercased()
        harnesses = skill.apps.map { $0.app.lowercased() }
    }

    func matches(_ query: String, includeStore: Bool, includeHarnesses: Bool) -> Bool {
        name.contains(query) || slug.contains(query) || description.contains(query) ||
            (includeStore && store.contains(query)) ||
            (includeHarnesses && harnesses.contains { $0.contains(query) })
    }
}

@MainActor
@Observable
public final class AppModel {
    public let store: ShelfStore
    public let vault: VaultAppState
    public let scanner: SkillScanner
    public let triage: SkillTriage
    public let syncEngine: ShelfSyncEngine
    public let versionStore: SkillVersionStore
    public let skillsShClient: SkillsShClient
    public let gitHubMatcher: GitHubSkillMatcher
    public let usageStore: UsageStore
    public let usageScanner: UsageLogScanner

    // Local usage stats (backed by ~/.skillemetry/usage.sqlite)
    public var usageTimeRange: UsageTimeRange = .allTime {
        didSet {
            if usageTimeRange != oldValue {
                reloadUsageSummaries()
            }
        }
    }
    public private(set) var usageSummaries: [String: SkillUsageSummary] = [:]
    public private(set) var usageSummaries30d: [String: SkillUsageSummary] = [:]
    public private(set) var usageSummariesAllTime: [String: SkillUsageSummary] = [:]
    public private(set) var usageIndexStatus: UsageIndexStatus
    public private(set) var isIndexingUsage: Bool = false
    public private(set) var usageIndexProgress: UsageIndexProgress? = nil
    @ObservationIgnored private var usageIndexTask: Task<Void, Never>?
    @ObservationIgnored private var usagePeriodicTask: Task<Void, Never>?

    public var scanResult: ScanResult = .empty
    public var state: ShelfStateFile = ShelfStateFile() {
        didSet { stateRevision += 1 }
    }
    public var issues: [SkillIssue] = []
    public var versionRevision: Int = 0
    public var isCheckingSkillsShUpdates: Bool = false
    public var isUpdatingSkillsShSlug: String? = nil
    public var gitHubSuggestions: [String: GitHubRepoCandidate] = [:]
    public var loadingGitHubMatchSlugs: Set<String> = []
    public var linkingGitHubSlug: String? = nil
    public var isScanningGitHubMatches: Bool = false
    @ObservationIgnored private var checkedGitHubMatchSlugs: Set<String> = []
    @ObservationIgnored private var gitHubScanTask: Task<Void, Never>?
    @ObservationIgnored private var hasStartedGitHubBackgroundScan: Bool = false
    private var hasCheckedSkillsShOnStartup: Bool = false
    public private(set) var versionOperationSlug: String?
    public private(set) var versionOperationTitle: String?
    @ObservationIgnored private var versionTask: Task<Void, Never>?
    @ObservationIgnored private var versionWorker: Task<[String: SkillVersionSummary]?, Never>?
    @ObservationIgnored private var versionFingerprints: [String: DirectoryFingerprint] = [:]
    @ObservationIgnored private var generationOfVersionCatalog = 0
    @ObservationIgnored private var needsFullVersionRefresh = false
    @ObservationIgnored private var needsVersionBaselines = false
    @ObservationIgnored private var changedVersionSlugs: Set<String> = []

    public var isScanning: Bool = false
    public var isSyncing: Bool = false
    public private(set) var syncProgress: String?
    public private(set) var pendingMutation: String?
    public private(set) var pendingSkillSlugs: Set<String> = []
    private var confirmedAppChanges: [String: [String: SkillAppEntry]] = [:]
    @ObservationIgnored private var libraryRevision = 0
    @ObservationIgnored private var isWritingSkillFiles = false
    private var didCompleteFirstScan = false
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var pendingScanReason: ScanReason?
    @ObservationIgnored private var stateRevision = 0
    @ObservationIgnored private var scanRevision = 0
    @ObservationIgnored private var syncProgressID: UUID?

    private struct OriginTierCache {
        var scanRevision: Int = -1
        var versionRevision: Int = -1
        var vaultRevision: Int = -1
        var tiersBySkillId: [String: SkillOriginTier] = [:]
        var counts: (vault: Int, tracked: Int, unsavedLocal: Int, builtIn: Int) = (0, 0, 0, 0)
    }

    private struct ToolbarVaultSummaryCache {
        var scanRevision: Int = -1
        var vaultRevision: Int = -1
        var summary: (total: Int, updates: Int, pushes: Int) = (0, 0, 0)
    }

    @ObservationIgnored private var originTierCache = OriginTierCache()
    @ObservationIgnored private var toolbarVaultSummaryCache = ToolbarVaultSummaryCache()
    public var lastScanDurationMs: Int = 0
    public var statusBanner: String?
    public var lastSyncSummary: String?

    // Native NavigationSplitView selection state
    private let sidebarDefaults: UserDefaults
    private(set) var sidebarSectionOrder: [SidebarSection]
    private var collapsedSidebarSections: Set<SidebarSection>
    private var hiddenSidebarHarnessKeys: Set<String>

    public var sidebarSelection: SidebarSelection = .all {
        didSet {
            if sidebarSelection != oldValue {
                if sidebarSelection == .discover {
                    ensureDiscoverLoaded()
                } else {
                    rebuildFilteredContent()
                    ensureValidSelection()
                }
            }
        }
    }
    public var selectedSkillId: String?
    public var selectedIssueId: String?
    public var browserLayoutMode: BrowserLayoutMode = .cards
    public var isInspectorPresented: Bool = false
    public var expandedPackKeys: Set<String> = []
    public var searchText: String = "" {
        didSet {
            if searchText != oldValue {
                rebuildFilteredContent()
            }
        }
    }
    public var sortOrder: SkillSortOrder = .mostUsed {
        didSet {
            guard sortOrder != oldValue else { return }
            sidebarDefaults.set(sortOrder.rawValue, forKey: SidebarDefaultsKey.sortOrder)
            if sidebarSelection != .attention && sidebarSelection != .discover {
                let s30 = usageSummaries30d
                let sAll = usageSummariesAllTime
                flatCollapsedSkills = Self.sortCollapsed(flatCollapsedSkills, by: sortOrder, usage30d: s30, usageAllTime: sAll)
                if filteredGroupsReuseFlat {
                    groupedBrowserContent.standalone = flatCollapsedSkills
                } else {
                    groupedBrowserContent.standalone = Self.sortCollapsed(groupedBrowserContent.standalone, by: sortOrder, usage30d: s30, usageAllTime: sAll)
                }
            }
            menuSelectedIndex = 0
            launcherSelectedIndex = 0
            rebuildQuickSearchOrder()
        }
    }

    // skills.sh Marketplace Discover state
    public var discoverQuery: String = ""
    public var discoverActiveTopic: String? = nil
    public var discoverResults: [SkillsShCatalogSkill] = []
    public var selectedDiscoverSkillId: String? = nil
    public var isSearchingDiscover: Bool = false
    public var discoverError: String? = nil
    public var discoverPreviews: [String: SkillsShSkillPreview] = [:]
    public var discoverPreviewErrors: [String: String] = [:]
    public var loadingDiscoverPreviewId: String? = nil
    public var installingDiscoverSkillIds: Set<String> = []
    public var discoverSelectedHarnesses: Set<String> = []
    @ObservationIgnored private var discoverSearchTask: Task<Void, Never>?
    @ObservationIgnored private var discoverPreviewTask: Task<Void, Never>?
    @ObservationIgnored private var didLoadInitialDiscover = false
    @ObservationIgnored private var didInitDiscoverHarnesses = false

    // Precomputed scan & filter caches for O(1) view rendering
    typealias SkillEntry = (skill: Skill, locationCount: Int)
    typealias BrowserGroups = (packs: [ShelfPack], standalone: [CollapsedSkillItem])

    struct ScanCaches: Sendable {
        var uniqueSkillCount = 0
        var detectedRepos: [DetectedRepo] = []
        var hierarchicalStores: [HierarchicalStoreNode] = []
        var primaryHarnesses: [DetectedApp] = []
        var breakdowns: [String: [AppStoreBreakdownNode]] = [:]
        var deduplicated: [SkillEntry] = []
        var skillsById: [String: Skill] = [:]
        var searchFieldsById: [String: SkillSearchFields] = [:]
        var repoInfoBySkillId: [String: SkillRepoInfo] = [:]
        var cardSummaries: [String: String] = [:]
        var variantsBySlug: [String: [Skill]] = [:]
        var unfilteredFlat: [CollapsedSkillItem] = []
        var unfilteredGroups: BrowserGroups = ([], [])
    }

    private var scanCaches = ScanCaches()
    public var uniqueSkillCount: Int { scanCaches.uniqueSkillCount }
    public var detectedRepos: [DetectedRepo] { scanCaches.detectedRepos }
    public var hierarchicalStores: [HierarchicalStoreNode] { scanCaches.hierarchicalStores }
    public var primaryHarnesses: [DetectedApp] { scanCaches.primaryHarnesses }
    public var deduplicatedSkillsBySlug: [(skill: Skill, locationCount: Int)] { scanCaches.deduplicated }
    public private(set) var filteredRawSkills: [Skill] = []
    public private(set) var groupedBrowserContent: (packs: [ShelfPack], standalone: [CollapsedSkillItem]) = ([], [])
    public private(set) var flatCollapsedSkills: [CollapsedSkillItem] = []
    @ObservationIgnored private var filteredGroupsReuseFlat = true
    private var cachedVersionSummaries: [String: SkillVersionSummary] = [:]

    // Multi-Select Skill Set Batch Mode
    public var isSelectingSkills: Bool = false
    public var selectedSkillSlugs: Set<String> = []

    // Provenance Promotion Cache
    public var promotedRepoSlugs: Set<String> = []

    // Sheets & Dialogs
    public var activeDiffContext: DiffInspectorContext?
    public private(set) var exportProgress: String?
    public private(set) var isPreparingExport = false
    public private(set) var revealingSkillZipID: String?
    public var pendingConfirmation: PendingConfirmation?
    public var showingSkillSetSheet: Bool = false
    public var editingSkillSet: SkillSet?
    public var initialSlugsForNewSet: [String] = []
    public var showingAddHarnessSheet: Bool = false
    public var showingCommandK: Bool = false
    public var showingWatchFoldersSheet: Bool = false

    // Menu Bar Popover, Quick Look, Activity Feed & Spotlight Quick Launcher
    public var menuSearchText: String = "" {
        didSet {
            if menuSearchText != oldValue {
                menuSelectedIndex = 0
                rebuildMenuSearch()
            }
        }
    }
    public var menuSelectedIndex: Int = 0
    public var menuFocusToken: Int = 0
    public var menuQuickLookSkillId: String? {
        didSet {
            if (menuQuickLookSkillId != nil) != (oldValue != nil) {
                onMenuLayoutChanged?()
            }
        }
    }
    public var isMenuPinned: Bool = false {
        didSet {
            if isMenuPinned != oldValue {
                onMenuLayoutChanged?()
            }
        }
    }
    public var isMenuFeedExpanded: Bool = false
    public var recentActivities: [MenuActivityItem] = []

    public var launcherQuery: String = "" {
        didSet {
            if launcherQuery != oldValue {
                launcherFilteredSkills = searchEntries(launcherQuery, limit: 40)
            }
        }
    }
    public var launcherFocusToken: Int = 0
    public var launcherSelectedIndex: Int = 0
    public private(set) var menuFilteredSkills: [Skill] = []
    public private(set) var launcherFilteredSkills: [(skill: Skill, locationCount: Int)] = []
    public var commandKQuickLookSkillId: String? = nil
    var commandKQuery = "" {
        didSet {
            if commandKQuery != oldValue {
                commandKMatches = searchEntries(commandKQuery)
            }
        }
    }
    var skillSetFilter = "" {
        didSet {
            if skillSetFilter != oldValue {
                rebuildSkillSetSearch()
            }
        }
    }
    private(set) var commandKMatches: [SkillEntry] = []
    private(set) var skillSetMatches: [Skill] = []
    @ObservationIgnored private var sortedQuickEntries: [SkillEntry] = []

    // Launch at Login
    public var launchAtLogin: Bool = false

    // Coordinator hooks
    public var onToast: ((NotchToastPayload) -> Void)?
    public var onSystemNotification: ((SystemNotificationPayload) -> Void)?
    public var onMenuLayoutChanged: (() -> Void)?
    public var onStatusBadgeChanged: ((Int, Int) -> Void)?
    public var onOpenLibraryRequested: (() -> Void)?

    private var watcher: FSEventsWatcher?

    public init(
        store: ShelfStore = ShelfStore(),
        sidebarDefaults: UserDefaults = .standard,
        vaultClient: VaultClient? = nil
    ) {
        self.store = store
        self.vault = VaultAppState(store: store, client: vaultClient)
        self.scanner = SkillScanner(store: store)
        self.triage = SkillTriage(store: store)
        self.syncEngine = ShelfSyncEngine(store: store)
        self.versionStore = SkillVersionStore(store: store)
        self.skillsShClient = SkillsShClient(store: store)
        self.gitHubMatcher = GitHubSkillMatcher(store: store)
        let uStore = UsageStore(store: store)
        self.usageStore = uStore
        self.usageScanner = UsageLogScanner(shelfStore: store, usageStore: uStore)
        self.usageIndexStatus = UsageIndexStatus(databasePath: uStore.databasePath)
        self.sidebarDefaults = sidebarDefaults

        var savedOrder = (sidebarDefaults.stringArray(forKey: SidebarDefaultsKey.sectionOrder) ?? [])
            .compactMap(SidebarSection.init(rawValue:))
        // When upgrading an existing saved order that predates `.sources`, place `.sources` right after `.library`.
        if !savedOrder.isEmpty, !savedOrder.contains(.sources), let libIdx = savedOrder.firstIndex(of: .library) {
            savedOrder.insert(.sources, at: libIdx + 1)
        }
        var orderedSections = Set<SidebarSection>()
        self.sidebarSectionOrder = (savedOrder + SidebarSection.allCases).filter { orderedSections.insert($0).inserted }
        self.collapsedSidebarSections = Set((sidebarDefaults.stringArray(forKey: SidebarDefaultsKey.collapsedSections) ?? [])
            .compactMap(SidebarSection.init(rawValue:)))
        self.hiddenSidebarHarnessKeys = Set(sidebarDefaults.stringArray(forKey: SidebarDefaultsKey.hiddenHarnesses) ?? [])
        if let savedSort = sidebarDefaults.string(forKey: SidebarDefaultsKey.sortOrder),
           let parsedSort = SkillSortOrder(rawValue: savedSort) {
            self.sortOrder = parsedSort
        }

        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
        self.vault.onSkillsChanged = { [weak self] in
            await self?.refreshScan(reason: .mutation)
        }
        self.vault.onVaultStateChanged = { [weak self] in
            guard let self else { return }
            switch self.sidebarSelection {
            case .vaultCloud:
                if !self.vault.isSignedIn && self.originTierCounts.vault == 0 {
                    self.sidebarSelection = .all
                }
            case .vaultPack(let packId):
                if !self.vault.subscribedPacks.contains(where: { $0.vaultId == packId }) {
                    self.sidebarSelection = .all
                }
            default:
                break
            }
            self.rebuildFilteredContent()
        }
        self.vault.onSkillMigrated = { [weak self] oldId, newId in
            guard let self else { return }
            if self.selectedSkillId == oldId {
                self.selectedSkillId = newId
            }
        }
        self.vault.onToast = { [weak self] payload in
            self?.onToast?(payload)
        }
        reloadUsageSummaries()
    }

    func isSidebarSectionExpanded(_ section: SidebarSection) -> Bool {
        !collapsedSidebarSections.contains(section)
    }

    func setSidebarSection(_ section: SidebarSection, expanded: Bool) {
        guard isSidebarSectionExpanded(section) != expanded else { return }
        if expanded {
            collapsedSidebarSections.remove(section)
        } else {
            collapsedSidebarSections.insert(section)
        }
        sidebarDefaults.set(collapsedSidebarSections.map(\.rawValue).sorted(), forKey: SidebarDefaultsKey.collapsedSections)
    }

    func moveSidebarSection(_ section: SidebarSection, to index: Int) {
        var order = sidebarSectionOrder
        guard order.indices.contains(index), let source = order.firstIndex(of: section), source != index else { return }
        order.remove(at: source)
        order.insert(section, at: index)
        sidebarSectionOrder = order
        sidebarDefaults.set(order.map(\.rawValue), forKey: SidebarDefaultsKey.sectionOrder)
    }

    var sidebarHarnesses: [DetectedApp] {
        primaryHarnesses.filter { !hiddenSidebarHarnessKeys.contains($0.key) }
    }

    var hiddenSidebarHarnesses: [DetectedApp] {
        primaryHarnesses.filter { hiddenSidebarHarnessKeys.contains($0.key) }
    }

    func hideSidebarHarness(_ key: String) {
        guard hiddenSidebarHarnessKeys.insert(key).inserted else { return }
        sidebarDefaults.set(hiddenSidebarHarnessKeys.sorted(), forKey: SidebarDefaultsKey.hiddenHarnesses)
        if case .app(let selectedKey, _) = sidebarSelection, selectedKey == key {
            sidebarSelection = .all
        }
    }

    func showSidebarHarness(_ key: String) {
        if hiddenSidebarHarnessKeys.remove(key) != nil {
            sidebarDefaults.set(hiddenSidebarHarnessKeys.sorted(), forKey: SidebarDefaultsKey.hiddenHarnesses)
        }
        setSidebarSection(.harnesses, expanded: true)
    }

    @discardableResult
    public func start(launchArguments: [String] = CommandLine.arguments) -> Task<Void, Never> {
        setupWatcher()
        startPeriodicUsageRefresh()
        return Task {
            await refreshScan(reason: .startup)
            applyLaunchArguments(launchArguments)
            refreshUsageIndex(reindex: false)
        }
    }

    public func usageSummary(for skill: Skill) -> SkillUsageSummary? {
        usageSummaries[skill.slug.lowercased()]
    }

    public func usageCount(for skill: Skill) -> Int {
        usageSummaries[skill.slug.lowercased()]?.totalCount ?? 0
    }

    public func usageCount(for skill: Skill, in harnessKey: String) -> Int {
        usageSummaries[skill.slug.lowercased()]?.count(forHarness: harnessKey) ?? 0
    }

    public func usageSurfaceBreakdown(for skill: Skill, in harnessKey: String) -> [(label: String, count: Int)] {
        guard let counts = usageSummaries[skill.slug.lowercased()]?.surfaceCounts(forHarness: harnessKey),
              !counts.isEmpty
        else { return [] }
        let order = ["desktop", "cli", "cowork"]
        return counts
            .filter { $0.value > 0 }
            .sorted { lhs, rhs in
                let il = order.firstIndex(of: lhs.key) ?? 99
                let ir = order.firstIndex(of: rhs.key) ?? 99
                if il != ir { return il < ir }
                return lhs.value > rhs.value
            }
            .map { (label: SkillInvocationRecord.surfaceLabel(for: $0.key), count: $0.value) }
    }

    public func libraryUsageBadgeCount(for skill: Skill) -> Int {
        let slug = skill.slug.lowercased()
        if sortOrder == .mostUsedAllTime {
            return usageSummariesAllTime[slug]?.totalCount ?? 0
        }
        return usageSummaries30d[slug]?.totalCount ?? 0
    }

    public func libraryUsageLastUsedAt(for skill: Skill) -> String? {
        usageSummariesAllTime[skill.slug.lowercased()]?.lastUsedAt
    }

    public func dailyUsage(
        for skill: Skill,
        days: Int = 14,
        harness: String? = nil
    ) -> [UsageDailyBucket] {
        (try? usageStore.dailyCounts(for: skill.slug, days: days, harness: harness)) ?? []
    }

    public func usageBuckets(
        for skill: Skill,
        range: UsageTimeRange? = nil,
        harness: String? = nil,
        maxBuckets: Int = 35
    ) -> [UsageDailyBucket] {
        let effectiveRange = range ?? usageTimeRange
        return (try? usageStore.usageBuckets(
            for: skill.slug,
            range: effectiveRange,
            harness: harness,
            maxBuckets: maxBuckets
        )) ?? []
    }

    public func recentUsageInvocations(
        for skill: Skill,
        harness: String? = nil,
        limit: Int = 8
    ) -> [SkillInvocationRecord] {
        let cutoff = usageTimeRange.cutoffISO()
        return (try? usageStore.recentInvocations(for: skill.slug, harness: harness, sinceISO: cutoff, limit: limit)) ?? []
    }

    public func reloadUsageSummaries() {
        let now = Date()
        let cutoff30 = UsageTimeRange.last30Days.cutoffISO(now: now)
        if let loaded30 = try? usageStore.summaries(sinceISO: cutoff30) {
            usageSummaries30d = loaded30
        }
        if let loadedAll = try? usageStore.summaries(sinceISO: nil) {
            usageSummariesAllTime = loadedAll
        }
        switch usageTimeRange {
        case .last30Days:
            usageSummaries = usageSummaries30d
        case .allTime:
            usageSummaries = usageSummariesAllTime
        case .last7Days:
            if let loaded7 = try? usageStore.summaries(sinceISO: UsageTimeRange.last7Days.cutoffISO(now: now)) {
                usageSummaries = loaded7
            }
        }
        if let status = try? usageStore.indexStatus() {
            usageIndexStatus = status
        }
        if sortOrder.isUsageSort {
            if sidebarSelection != .attention && sidebarSelection != .discover {
                let s30 = usageSummaries30d
                let sAll = usageSummariesAllTime
                flatCollapsedSkills = Self.sortCollapsed(flatCollapsedSkills, by: sortOrder, usage30d: s30, usageAllTime: sAll)
                if filteredGroupsReuseFlat {
                    groupedBrowserContent.standalone = flatCollapsedSkills
                } else {
                    groupedBrowserContent.standalone = Self.sortCollapsed(groupedBrowserContent.standalone, by: sortOrder, usage30d: s30, usageAllTime: sAll)
                }
            }
            rebuildQuickSearchOrder()
        }
    }

    public func refreshUsageIndex(reindex: Bool = false) {
        if isIndexingUsage {
            guard reindex else { return }
            usageIndexTask?.cancel()
        }
        let scanner = usageScanner
        let skills = scanResult.skills
        isIndexingUsage = true
        usageIndexProgress = nil

        usageIndexTask = Task { [weak self] in
            let lastLiveReload = OSAllocatedUnfairLock<Date>(initialState: Date.distantPast)
            let progressHandler: @Sendable (UsageIndexProgress) -> Void = { [weak self] progress in
                let shouldReloadSummaries: Bool = lastLiveReload.withLock { last in
                    let now = Date()
                    if now.timeIntervalSince(last) >= 2.0 {
                        last = now
                        return true
                    }
                    return false
                }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.usageIndexProgress = progress
                    if shouldReloadSummaries && progress.newInvocationsFound > 0 {
                        self.reloadUsageSummaries()
                    }
                }
            }
            let worker = Task.detached(priority: .utility) {
                try await scanner.indexAll(skills: skills, reindex: reindex, onProgress: progressHandler)
            }

            _ = try? await worker.value
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isIndexingUsage = false
                self.usageIndexProgress = nil
                self.reloadUsageSummaries()
            }
        }
    }

    private func startPeriodicUsageRefresh() {
        usagePeriodicTask?.cancel()
        usagePeriodicTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { break }
                await MainActor.run { [weak self] in
                    guard let self, !self.isIndexingUsage else { return }
                    self.refreshUsageIndex(reindex: false)
                }
            }
        }
    }

    private func applyLaunchArguments(_ args: [String]) {
        if let tabArg = args.first(where: { $0.hasPrefix("--tab=") }) {
            let value = String(tabArg.dropFirst("--tab=".count))
            if value == "flagged" || value == "attention" {
                sidebarSelection = .attention
            } else if value == "cards" {
                browserLayoutMode = .cards
            } else if value == "list" {
                browserLayoutMode = .list
            }
        }
        if let searchArg = args.first(where: { $0.hasPrefix("--search=") }) {
            searchText = String(searchArg.dropFirst("--search=".count))
        }
        if let inspectArg = args.first(where: { $0.hasPrefix("--inspect=") }) {
            let slug = String(inspectArg.dropFirst("--inspect=".count)).lowercased()
            if let matched = scanResult.skills.first(where: { $0.slug.lowercased() == slug || $0.name.lowercased().contains(slug) }) {
                selectedSkillId = matched.id
                isInspectorPresented = true
            }
        }
        if let modalArg = args.first(where: { $0.hasPrefix("--modal=") }) {
            let value = String(modalArg.dropFirst("--modal=".count))
            switch value {
            case "set":
                editingSkillSet = (state.skillSets ?? []).first
                showingSkillSetSheet = true
            case "harness":
                showingAddHarnessSheet = true
            case "commandk":
                showingCommandK = true
            case "watch":
                showingWatchFoldersSheet = true
            case "diff":
                if let drift = issues.first(where: { $0.type == .drift && $0.locations.count >= 2 }) {
                    showDiff(for: drift)
                }
            default:
                break
            }
        }
    }

    public enum ScanReason {
        case startup
        case manual
        case fsEvents
        case mutation
    }

    private func setupWatcher() {
        let watcher = FSEventsWatcher { [weak self] changedPaths in
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.handleFileSystemEvents(changedPaths)
            }
        }
        self.watcher = watcher
    }

    private func handleFileSystemEvents(_ paths: [String]) async {
        vault.invalidateHashCache()
        guard !isSyncing, !isWritingSkillFiles, !isScanning else { return }
        let prevIssueIds = Set(issues.map(\.id))
        let prevSlugs = Set(scanResult.skills.map { $0.slug.lowercased() })

        var autoSyncLinkedCount: Int?
        if state.syncSettings?.autoSyncWatcher == true, !(state.skillSets ?? []).isEmpty, canMutateLibrary {
            if let report = try? await performSync(options: SyncRunOptions(), showProgress: false) {
                autoSyncLinkedCount = report.linkedEntries.count
            } else {
                await refreshScan(reason: .fsEvents)
            }
        } else {
            await refreshScan(reason: .fsEvents)
        }

        let currentSlugs = Set(scanResult.skills.map { $0.slug.lowercased() })
        let addedSlugs = currentSlugs.subtracting(prevSlugs)
        let removedCount = prevSlugs.subtracting(currentSlugs).count

        let addedSkills: [Skill] = deduplicatedSkillsBySlug
            .map(\.skill)
            .filter { addedSlugs.contains($0.slug.lowercased()) }

        let newFlaggedIssues = issues.filter {
            !prevIssueIds.contains($0.id) && ($0.type == .drift || $0.type == .broken)
        }

        if let linked = autoSyncLinkedCount {
            recordActivity(
                MenuActivityItem(
                    kind: .sync,
                    title: "Auto-Synced Skill Sets",
                    subtitle: "\(linked) linked · \(uniqueSkillCount) skills"
                )
            )
        }

        if !addedSkills.isEmpty {
            let first = addedSkills[0]
            let title = addedSkills.count == 1
                ? "New Skill: \(first.name)"
                : "\(addedSkills.count) New Skills Detected"
            let subtitle = addedSkills.count == 1
                ? "Found in \(first.store.label)"
                : addedSkills.prefix(3).map(\.name).joined(separator: ", ")

            recordActivity(
                MenuActivityItem(
                    kind: .newSkill,
                    title: title,
                    subtitle: subtitle,
                    skillSlug: first.slug
                )
            )

            if notificationsEnabled {
                onSystemNotification?(
                    SystemNotificationPayload(
                        identifier: "new-skill-\(first.slug)-\(Int(Date().timeIntervalSince1970))",
                        title: title,
                        body: addedSkills.count == 1
                            ? "\(subtitle). Click to Quick Look and enable across harnesses."
                            : "\(subtitle). Click to review in SkillShelf.",
                        action: .quickLookSkill(slug: first.slug)
                    )
                )
            }
        }

        if !newFlaggedIssues.isEmpty {
            let first = newFlaggedIssues[0]
            let title = newFlaggedIssues.count == 1
                ? "\(first.typeLabel): \(first.name)"
                : "\(newFlaggedIssues.count) Skills Flagged"
            let subtitle = newFlaggedIssues.count == 1
                ? first.summary
                : newFlaggedIssues.prefix(2).map { "\($0.name) (\($0.typeLabel))" }.joined(separator: " · ")

            recordActivity(
                MenuActivityItem(
                    kind: .issue,
                    title: title,
                    subtitle: subtitle,
                    skillSlug: first.slug
                )
            )

            if notificationsEnabled {
                onSystemNotification?(
                    SystemNotificationPayload(
                        identifier: "flagged-\(first.id)-\(Int(Date().timeIntervalSince1970))",
                        title: title,
                        body: "\(subtitle) Click to open Flagged Triage.",
                        action: .openFlaggedTriage
                    )
                )
            }
        } else if removedCount > 0 {
            recordActivity(
                MenuActivityItem(
                    kind: .scan,
                    title: removedCount == 1 ? "1 Skill Removed" : "\(removedCount) Skills Removed",
                    subtitle: "\(uniqueSkillCount) skills remaining"
                )
            )
        }
    }

    public func recordActivity(_ item: MenuActivityItem) {
        recentActivities.insert(item, at: 0)
        if recentActivities.count > 20 {
            recentActivities.removeLast(recentActivities.count - 20)
        }
    }

    public func clearRecentActivities() {
        recentActivities.removeAll()
    }

    public var isFindingSkills: Bool { !didCompleteFirstScan && scanResult.skills.isEmpty }

    public func refreshScan(reason: ScanReason = .manual) async {
        await queueScan(reason: reason)?.value
    }

    @discardableResult
    private func queueScan(reason: ScanReason) -> Task<Void, Never>? {
        if isSyncing || isWritingSkillFiles {
            if pendingScanReason != .manual { pendingScanReason = reason }
            return nil
        }
        if let scanTask {
            if reason != .manual, pendingScanReason != .manual { pendingScanReason = reason }
            return scanTask
        }
        let initialReason = pendingScanReason == .manual ? .manual : reason
        pendingScanReason = nil
        isScanning = true
        let task = Task {
            if !isWritingSkillFiles {
                await performScan(reason: initialReason)
            } else if pendingScanReason == nil || initialReason == .manual {
                pendingScanReason = initialReason
            }
            while !isWritingSkillFiles, let nextReason = pendingScanReason {
                pendingScanReason = nil
                await performScan(reason: nextReason)
            }
            isScanning = false
            scanTask = nil
        }
        scanTask = task
        return task
    }

    private func performScan(reason: ScanReason) async {
        let start = ContinuousClock.now
        let shelfStore = store
        let revision = stateRevision
        let scanLibraryRevision = libraryRevision
        if reason == .startup && !didCompleteFirstScan {
            let cached = await Task.detached(priority: .userInitiated) {
                shelfStore.loadCachedScan()
            }.value
            if let cached {
                await publishCatalog(cached, stateRevision: revision, libraryRevision: scanLibraryRevision, isFresh: false)
            }
        }
        guard libraryRevision == scanLibraryRevision else { return }
        let freshRevision = stateRevision
        let scanned = await scanner.scanMachineSkillsWithFingerprints()
        guard await publishCatalog(scanned.result, stateRevision: freshRevision, libraryRevision: scanLibraryRevision) else { return }
        didCompleteFirstScan = true
        scheduleVersionSummaries(fingerprints: scanned.fingerprintsByRealPath, ensureBaselines: true)
        watcher?.watch(paths: scanned.result.watchedFolders, home: store.userHome)
        let elapsed = ContinuousClock.now - start
        let ms = Int(Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0) + Int(elapsed.components.seconds * 1000)
        lastScanDurationMs = max(ms, 1)

        if reason == .manual {
            onToast?(
                NotchToastPayload(
                    title: "Scanned \(uniqueSkillCount) Skills",
                    subtitle: "\(scanned.result.summary.totalApps) harnesses in \(lastScanDurationMs)ms",
                    symbol: "bolt.horizontal.circle.fill"
                )
            )
        }
    }

    @discardableResult
    private func publishCatalog(
        _ result: ScanResult,
        stateRevision revision: Int,
        libraryRevision scanLibraryRevision: Int,
        isFresh: Bool = true
    ) async -> Bool {
        // A scan that overlapped a write may contain a mix of old and new files.
        guard libraryRevision == scanLibraryRevision else { return false }
        let shelfStore = store
        let skillTriage = triage
        let (freshState, freshIssues, caches) = await Task.detached(priority: .userInitiated) {
            let state = shelfStore.loadState()
            return (
                state,
                skillTriage.detectIssues(in: result, state: state),
                Self.buildScanCaches(for: result, home: shelfStore.userHome)
            )
        }.value
        guard libraryRevision == scanLibraryRevision else { return false }
        let stateChanged = stateRevision != revision
        if !stateChanged { state = freshState }
        self.scanResult = result
        if isFresh { confirmedAppChanges.removeAll() }
        self.issues = stateChanged ? triage.detectIssues(in: result, state: state) : freshIssues
        applyScanCaches(caches)
        ensureValidSelection()
        onStatusBadgeChanged?(uniqueSkillCount, issues.count)
        return true
    }

    nonisolated static func buildScanCaches(for scanResult: ScanResult, home: String) -> ScanCaches {
        var caches = ScanCaches()
        caches.uniqueSkillCount = ShelfHierarchyAnalyzer.uniqueSkillCount(in: scanResult.skills)
        caches.detectedRepos = ShelfHierarchyAnalyzer.detectRepos(in: scanResult, home: home)
        caches.hierarchicalStores = ShelfHierarchyAnalyzer.computeHierarchicalStores(from: scanResult)

        let priority = [
            "claude", "codex", "cursor", "gemini",
            "grok", "grok-bot", "dot", "muse",
            "copilot", "windsurf", "openclaw", "kiro", "hermes", "opencode", "continue", "aider"
        ]
        caches.primaryHarnesses = scanResult.apps.sorted { a, b in
            let ia = priority.firstIndex(of: a.key) ?? 99
            let ib = priority.firstIndex(of: b.key) ?? 99
            if ia != ib { return ia < ib }
            return a.label < b.label
        }

        for app in scanResult.apps {
            caches.breakdowns[app.key] = ShelfHierarchyAnalyzer.computeAppStoreBreakdown(appKey: app.key, scanResult: scanResult)
        }

        var map: [String: [Skill]] = [:]
        for sk in scanResult.skills {
            map[sk.slug.lowercased(), default: []].append(sk)
            caches.cardSummaries[sk.id] = makeConciseSummary(sk.description)
            if caches.skillsById[sk.id] == nil {
                caches.skillsById[sk.id] = sk
                caches.searchFieldsById[sk.id] = SkillSearchFields(sk)
                caches.repoInfoBySkillId[sk.id] = ShelfHierarchyAnalyzer.skillRepoInfo(for: sk, apps: scanResult.apps, home: home)
            }
        }

        var variantsBySlug: [String: [Skill]] = [:]
        variantsBySlug.reserveCapacity(map.count)
        caches.deduplicated = map.compactMap { slugKey, group -> SkillEntry? in
            let sorted = group.sorted { a, b in
                let ra = ShelfHierarchyAnalyzer.rankSkillCopy(a)
                let rb = ShelfHierarchyAnalyzer.rankSkillCopy(b)
                if ra != rb { return ra < rb }
                return a.updatedAt > b.updatedAt
            }
            variantsBySlug[slugKey] = sorted
            guard let winner = sorted.first else { return nil }
            return (winner, sorted.count)
        }.sorted { $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
        caches.variantsBySlug = variantsBySlug
        let flat = ShelfHierarchyAnalyzer.collapseStandaloneSkills(scanResult.skills, apps: scanResult.apps, home: home)
        caches.unfilteredFlat = sortCollapsed(flat, by: .nameAsc)
        caches.unfilteredGroups = browserGroups(
            for: scanResult.skills,
            flat: caches.unfilteredFlat,
            apps: scanResult.apps,
            home: home,
            order: .nameAsc
        )
        return caches
    }

    func applyScanCaches(_ caches: ScanCaches) {
        vault.invalidateHashCache()
        scanRevision &+= 1
        scanCaches = caches
        rebuildQuickSearchOrder()
        rebuildSkillSetSearch()
        rebuildFilteredContent()
    }

    private func rebuildFilteredContent() {
        guard sidebarSelection != .attention && sidebarSelection != .discover else { return }
        let query = Self.normalizedQuery(searchText)
        let s30 = usageSummaries30d
        let sAll = usageSummariesAllTime
        if sidebarSelection == .all && query.isEmpty {
            filteredRawSkills = scanResult.skills
            flatCollapsedSkills = sortOrder == .nameAsc
                ? scanCaches.unfilteredFlat
                : Self.sortCollapsed(scanCaches.unfilteredFlat, by: sortOrder, usage30d: s30, usageAllTime: sAll)
            let groups = scanCaches.unfilteredGroups
            filteredGroupsReuseFlat = groups.packs.isEmpty && flatCollapsedSkills.count == filteredRawSkills.count
            groupedBrowserContent = (
                groups.packs,
                filteredGroupsReuseFlat ? flatCollapsedSkills :
                    (sortOrder == .nameAsc ? groups.standalone : Self.sortCollapsed(groups.standalone, by: sortOrder, usage30d: s30, usageAllTime: sAll))
            )
            return
        }

        let raw = computeFilteredRawSkills(query: query)
        let flat = ShelfHierarchyAnalyzer.collapseStandaloneSkills(raw, apps: scanResult.apps, home: store.userHome)
        let sorted = Self.sortCollapsed(flat, by: sortOrder, usage30d: s30, usageAllTime: sAll)
        filteredRawSkills = raw
        flatCollapsedSkills = sorted
        if query.isEmpty {
            groupedBrowserContent = Self.browserGroups(
                for: raw,
                flat: sorted,
                apps: scanResult.apps,
                home: store.userHome,
                order: sortOrder,
                usage30d: s30,
                usageAllTime: sAll
            )
            filteredGroupsReuseFlat = groupedBrowserContent.packs.isEmpty && sorted.count == raw.count
        } else {
            groupedBrowserContent = ([], sorted)
            filteredGroupsReuseFlat = true
        }
    }

    nonisolated private static func browserGroups(
        for raw: [Skill],
        flat: [CollapsedSkillItem],
        apps: [DetectedApp],
        home: String,
        order: SkillSortOrder,
        usage30d: [String: SkillUsageSummary] = [:],
        usageAllTime: [String: SkillUsageSummary] = [:]
    ) -> BrowserGroups {
        let grouped = HarnessCatalog.groupSkillsIntoPacks(raw)
        if grouped.packs.isEmpty && flat.count == raw.count {
            return ([], flat)
        }
        // When copies straddle packs or have equal rank and update dates, regrouping can change the winner.
        let standalone = ShelfHierarchyAnalyzer.collapseStandaloneSkills(grouped.standalone, apps: apps, home: home)
        return (grouped.packs, sortCollapsed(standalone, by: order, usage30d: usage30d, usageAllTime: usageAllTime))
    }

    public func cardSummary(for skill: Skill) -> String {
        if let cached = scanCaches.cardSummaries[skill.id] {
            return cached
        }
        return Self.makeConciseSummary(skill.description)
    }

    nonisolated private static func makeConciseSummary(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "No description provided in SKILL.md." }

        // Strip trailing prompt-trigger boilerplate ("Use when...", "Use this skill when...", "Triggers include...", "Trigger on...")
        let cutMarkers = [
            ". Use when ",
            ". Use this skill ",
            ". Use for ",
            ". Triggers include",
            ". Trigger on ",
            ". Trigger immediately",
            ". Activate this skill",
            ". Also trigger",
            " — Use when "
        ]
        var cleaned = trimmed
        for marker in cutMarkers {
            if let range = cleaned.range(of: marker, options: .caseInsensitive) {
                let prefix = String(cleaned[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if prefix.count >= 24 {
                    cleaned = prefix.hasSuffix(".") ? prefix : (prefix + ".")
                    break
                }
            }
        }
        // If the description starts directly with "Use this skill when the user wants to ", trim that lead-in
        let prefixesToStrip = [
            "Use this skill whenever the user wants to ",
            "Use this skill when the user wants to ",
            "Use this skill when ",
            "Use when the user wants to ",
            "Use when the user asks to "
        ]
        for p in prefixesToStrip {
            if cleaned.lowercased().hasPrefix(p.lowercased()) {
                let rest = String(cleaned.dropFirst(p.count))
                if let first = rest.first {
                    cleaned = String(first).uppercased() + rest.dropFirst()
                }
                break
            }
        }
        return cleaned
    }

    private func ensureValidSelection() {
        if sidebarSelection == .attention {
            let validBundleIds = Set(gitHubRepoBundles.map(\.id))
            let validIssueIds = Set(issues.map(\.id))
            if let current = selectedIssueId,
               validBundleIds.contains(current) || validIssueIds.contains(current) {
                return
            }
            selectedIssueId = gitHubRepoBundles.first?.id ?? issues.first?.id
        } else {
            if let currentId = selectedSkillId, scanCaches.skillsById[currentId] != nil {
                return
            }
            selectedSkillId = flatCollapsedSkills.first?.skill.id ?? scanResult.skills.first?.id
        }
    }

    // MARK: - Derived Views & Breakdowns

    public var selectedSkill: Skill? {
        if let id = selectedSkillId, let exact = scanCaches.skillsById[id] {
            return exact
        }
        if sidebarSelection == .attention {
            return scanResult.skills.first
        }
        return flatCollapsedSkills.first?.skill ?? scanResult.skills.first
    }

    public var selectedIssue: SkillIssue? {
        if let id = selectedIssueId {
            if id.hasPrefix("github-repo:") { return nil }
            if let exact = issues.first(where: { $0.id == id }) {
                return exact
            }
        }
        if selectedGitHubRepoBundle != nil { return nil }
        return issues.first
    }

    public struct GitHubRepoBundleSkill: Identifiable, Hashable, Sendable {
        public var id: String { skill.slug.lowercased() }
        public let skill: Skill
        public let candidate: GitHubRepoCandidate
        public var fileUrl: URL? { candidate.skillFileUrl }
    }

    public struct GitHubRepoBundle: Identifiable, Hashable, Sendable {
        public var id: String { "github-repo:\(repo.lowercased())" }
        public let repo: String
        public let items: [GitHubRepoBundleSkill]
        public let topConfidence: Int
        public let reason: String

        public var repoUrl: URL? {
            URL(string: "https://github.com/\(repo)")
        }

        public var hasNewerUpstream: Bool {
            items.contains { !$0.candidate.exactMatch }
        }
    }

    public var gitHubRepoBundles: [GitHubRepoBundle] {
        guard !gitHubSuggestions.isEmpty else { return [] }
        let bestBySlug = SkillVersionStore.bestSkillsBySlug(from: scanResult.skills)
        var grouped: [String: (displayRepo: String, items: [GitHubRepoBundleSkill])] = [:]

        for (slugKey, candidate) in gitHubSuggestions {
            guard let skill = bestBySlug[slugKey], skill.invalid != true else { continue }
            if let summary = cachedVersionSummaries[slugKey] {
                if summary.isUpstreamTracked { continue }
                if let dismissed = summary.provenance.dismissedSourceRefs,
                   dismissed.contains(where: { $0.caseInsensitiveCompare(candidate.repo) == .orderedSame }) {
                    continue
                }
            }
            let repoKey = candidate.repo.lowercased()
            let entry = GitHubRepoBundleSkill(skill: skill, candidate: candidate)
            if var existing = grouped[repoKey] {
                existing.items.append(entry)
                grouped[repoKey] = existing
            } else {
                grouped[repoKey] = (displayRepo: candidate.repo, items: [entry])
            }
        }

        return grouped.values.compactMap { group in
            let sortedItems = group.items.sorted { lhs, rhs in
                if lhs.candidate.confidence != rhs.candidate.confidence {
                    return lhs.candidate.confidence > rhs.candidate.confidence
                }
                return lhs.skill.name.localizedCaseInsensitiveCompare(rhs.skill.name) == .orderedAscending
            }
            guard let lead = sortedItems.first else { return nil }
            return GitHubRepoBundle(
                repo: group.displayRepo,
                items: sortedItems,
                topConfidence: lead.candidate.confidence,
                reason: lead.candidate.reason
            )
        }
        .sorted { lhs, rhs in
            if (lhs.items.count > 1) != (rhs.items.count > 1) {
                return lhs.items.count > 1
            }
            if lhs.topConfidence != rhs.topConfidence {
                return lhs.topConfidence > rhs.topConfidence
            }
            return lhs.repo.localizedCaseInsensitiveCompare(rhs.repo) == .orderedAscending
        }
    }

    public var selectedGitHubRepoBundle: GitHubRepoBundle? {
        let bundles = gitHubRepoBundles
        guard !bundles.isEmpty else { return nil }
        if let id = selectedIssueId {
            if let exact = bundles.first(where: { $0.id == id }) {
                return exact
            }
            if issues.contains(where: { $0.id == id }) {
                return nil
            }
        }
        return bundles.first
    }

    public var flaggedBadgeCount: Int {
        issues.count + gitHubRepoBundles.count
    }

    public func openFlaggedGitHubBundle(forRepo repo: String) {
        isInspectorPresented = false
        selectedIssueId = "github-repo:\(repo.lowercased())"
        sidebarSelection = .attention
    }

    public func appStoreBreakdown(for appKey: String) -> [AppStoreBreakdownNode] {
        scanCaches.breakdowns[appKey] ?? []
    }

    public var activeSkillSet: SkillSet? {
        if case .set(let setId) = sidebarSelection {
            return (state.skillSets ?? []).first { $0.id == setId }
        }
        return nil
    }

    public var rescanActionTitle: String {
        isScanning ? (isFindingSkills ? "Finding skills…" : "Refreshing skills…") : "Rescan"
    }

    public var rescanActionHelp: String {
        if lastScanDurationMs > 0 {
            return "Scan local skill folders to refresh the list without changing any files (⌘R · last scan \(lastScanDurationMs)ms)"
        }
        return "Scan local skill folders to refresh the list without changing any files (⌘R)"
    }

    public var syncActionTitle: String {
        if isSyncing {
            return "Syncing…"
        }
        if let set = activeSkillSet {
            return "Sync \(set.name)"
        }
        if !(state.skillSets ?? []).isEmpty {
            return "Sync Sets"
        }
        return "Sync Sets…"
    }

    public var syncActionHelp: String {
        if let set = activeSkillSet {
            return "Copy '\(set.name)' skills to ~/.agents/skills and link them to its target apps (⌥⌘S)"
        }
        if !(state.skillSets ?? []).isEmpty {
            return "Copy your Skill Sets to ~/.agents/skills and link them across target apps (⌥⌘S)"
        }
        return "Create a Skill Set to keep selected skills linked across apps"
    }

    public var inspectActionHelp: String {
        if let skill = selectedSkill {
            return "Open '\(skill.name)' instructions and app switches (⌥⌘I)"
        }
        return "Select a skill to view its instructions and app switches (⌥⌘I)"
    }

    public var activeCloudHarness: DetectedApp? {
        if case .app(let appKey, _) = sidebarSelection,
           let app = scanResult.apps.first(where: { $0.key == appKey }),
           app.deliveryKind == .cloudExport || HarnessCatalog.cloudExportHarnessKeys.contains(appKey) {
            return app
        }
        return nil
    }

    private func computeFilteredRawSkills(query: String) -> [Skill] {
        var list = scanResult.skills
        let repos = detectedRepos

        switch sidebarSelection {
        case .attention, .discover:
            return []

        case .set(let setId):
            if let set = (state.skillSets ?? []).first(where: { $0.id == setId }) {
                let slugs = Set(set.skillSlugs)
                list = list.filter { slugs.contains($0.slug) }
            }

        case .vaultCloud:
            let folders = vault.allProfileFolderNames
            let extSlugs = Set(vault.externalProfileSkills.map { $0.slug.lowercased() })
            list = list.filter { skill in
                if vault.skillCloudStatus(for: skill) != .localUnsynced { return true }
                let lower = skill.slug.lowercased()
                if folders.contains(lower) || extSlugs.contains(lower) { return true }
                if let parsed = VaultNamespaceHelper.parseFolderName(lower) {
                    return folders.contains(VaultNamespaceHelper.folderName(namespace: parsed.namespace, slug: parsed.slug))
                }
                return false
            }

        case .unsavedLocal:
            list = list.filter { isUnsavedLocalSkill($0) }

        case .community:
            list = list.filter { skill in
                if case .trackedExternal = originTier(for: skill) { return true }
                return false
            }

        case .builtInAndPlugins:
            let customSlugs = Set(list.filter { isUnsavedLocalSkill($0) }.map { $0.slug.lowercased() })
            list = list.filter { skill in
                guard originTier(for: skill) == .unsavedLocal else { return false }
                guard !isUnsavedLocalSkill(skill) else { return false }
                return !customSlugs.contains(skill.slug.lowercased())
            }

        case .vaultPack(let packVaultId):
            let folders = vault.skillFolderNames(forPack: packVaultId)
            list = list.filter { folders.contains($0.slug) || folders.contains($0.slug.lowercased()) }

        case .app(let appKey, let subStoreKey):
            list = list.filter { sk in sk.apps.contains { $0.app == appKey } }
            if let sub = subStoreKey {
                list = filterBySubStore(list, subStoreKey: sub)
            }

        case .repo(let repoId, let harnessKey):
            if let matchedRepo = repos.first(where: { $0.id == repoId || $0.key == repoId }) {
                list = list.filter { sk in
                    let info = scanCaches.repoInfoBySkillId[sk.id]
                    guard info?.id == matchedRepo.id || matchedRepo.storeKeys.contains(sk.store.key) else {
                        return false
                    }
                    if let hKey = harnessKey {
                        return info?.harnesses.contains { $0.harnessKey == hKey } == true
                    }
                    return true
                }
            }

        case .store(let storeKey):
            list = filterBySubStore(list, subStoreKey: storeKey)

        case .all:
            break
        }

        if !query.isEmpty {
            list = list.filter { skill in
                scanCaches.searchFieldsById[skill.id]?.matches(query, includeStore: true, includeHarnesses: true) == true
            }
        }

        return list
    }

    private func filterBySubStore(_ list: [Skill], subStoreKey: String) -> [Skill] {
        if subStoreKey.hasSuffix("-home") {
            let homeApp = String(subStoreKey.dropLast("-home".count))
            return list.filter {
                $0.store.key == subStoreKey || ($0.store.category == .plugin && $0.store.appKey == homeApp)
            }
        }
        if subStoreKey == "shared" {
            return list.filter { $0.store.key == "shared" || $0.store.category == .shared }
        }
        if subStoreKey == "projects" {
            return list.filter { $0.store.category == .project }
        }
        return list.filter { $0.store.key == subStoreKey }
    }

    nonisolated private static func sortCollapsed(
        _ items: [CollapsedSkillItem],
        by sortOrder: SkillSortOrder,
        usage30d: [String: SkillUsageSummary] = [:],
        usageAllTime: [String: SkillUsageSummary] = [:]
    ) -> [CollapsedSkillItem] {
        items.sorted { a, b in
            switch sortOrder {
            case .nameAsc:
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedAscending
            case .nameDesc:
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedDescending
            case .mostUsed:
                let countA = usage30d[a.skill.slug.lowercased()]?.totalCount ?? 0
                let countB = usage30d[b.skill.slug.lowercased()]?.totalCount ?? 0
                if countA != countB { return countA > countB }
                let lastA = usage30d[a.skill.slug.lowercased()]?.lastUsedAt ?? ""
                let lastB = usage30d[b.skill.slug.lowercased()]?.lastUsedAt ?? ""
                if lastA != lastB { return lastA > lastB }
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedAscending
            case .mostUsedAllTime:
                let countA = usageAllTime[a.skill.slug.lowercased()]?.totalCount ?? 0
                let countB = usageAllTime[b.skill.slug.lowercased()]?.totalCount ?? 0
                if countA != countB { return countA > countB }
                let lastA = usageAllTime[a.skill.slug.lowercased()]?.lastUsedAt ?? ""
                let lastB = usageAllTime[b.skill.slug.lowercased()]?.lastUsedAt ?? ""
                if lastA != lastB { return lastA > lastB }
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedAscending
            case .recentlyUsed:
                let lastA = usageAllTime[a.skill.slug.lowercased()]?.lastUsedAt ?? ""
                let lastB = usageAllTime[b.skill.slug.lowercased()]?.lastUsedAt ?? ""
                if lastA != lastB { return lastA > lastB }
                let countA = usage30d[a.skill.slug.lowercased()]?.totalCount ?? 0
                let countB = usage30d[b.skill.slug.lowercased()]?.totalCount ?? 0
                if countA != countB { return countA > countB }
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedAscending
            case .updated:
                return a.skill.updatedAt > b.skill.updatedAt
            case .oldest:
                return a.skill.updatedAt < b.skill.updatedAt
            case .activeFirst:
                let onA = !a.mergedHarnesses.isEmpty
                let onB = !b.mergedHarnesses.isEmpty
                if onA != onB { return onA && !onB }
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedAscending
            case .mostHarnesses:
                if a.mergedHarnesses.count != b.mergedHarnesses.count {
                    return a.mergedHarnesses.count > b.mergedHarnesses.count
                }
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedAscending
            }
        }
    }

    public var navigationHeadline: (title: String, subtitle: String) {
        switch sidebarSelection {
        case .set(let setId):
            if let set = (state.skillSets ?? []).first(where: { $0.id == setId }) {
                let modeLabel = set.mode == .mirror ? "Exact Mirror" : "Additive"
                return (set.name, "\(set.skillSlugs.count) skills · \(set.targetHarnesses.count) harnesses · \(modeLabel)")
            }
            return ("Skill Set", "")

        case .vaultCloud:
            let repoTitle = vault.localState.githubRepo ?? vault.activeDefaultNamespace
            let localCount = flatCollapsedSkills.count
            let totalCount = max(localCount, vault.allProfileSkills.count)
            let subtitle = totalCount > localCount
                ? "\(localCount) on this Mac · \(totalCount - localCount) in cloud"
                : "\(localCount) synced via SkillVault"
            return (repoTitle.isEmpty ? "SkillVault" : repoTitle, subtitle)

        case .unsavedLocal:
            let count = unsavedLocalSkillCount
            return ("Custom", "\(count) local skill\(count == 1 ? "" : "s") on this Mac")

        case .community:
            let count = originTierCounts.tracked
            return ("Community", "\(count) skill\(count == 1 ? "" : "s") from skills.sh and GitHub")

        case .builtInAndPlugins:
            let count = originTierCounts.builtIn
            return ("Built-in & Plugins", "\(count) app, plugin, and project skill\(count == 1 ? "" : "s")")

        case .vaultPack(let packVaultId):
            if let pack = vault.subscribedPacks.first(where: { $0.vaultId == packVaultId }) {
                let updateNote = pack.hasUpdate ? " · Update \(pack.latestRelease ?? "") available" : ""
                return (pack.vaultId, "SkillVault Pack · \(pack.pinnedRelease)\(updateNote)")
            }
            return (packVaultId, "SkillVault Pack")

        case .app(let appKey, let subStoreKey):
            let appLabel = HarnessCatalog.appLabel(for: appKey)
            let count = flatCollapsedSkills.count
            if let sub = subStoreKey {
                let subLabel = sub == "shared" ? "Shared (~/.agents)" : (scanResult.stores.first { $0.key == sub }?.label ?? sub)
                return ("\(appLabel) — \(subLabel)", "\(count) skills")
            }
            let activeCount = scanResult.apps.first { $0.key == appKey }?.activeCount ?? count
            return (appLabel, "\(activeCount) active skills")

        case .repo(let repoId, let harnessKey):
            if let repo = detectedRepos.first(where: { $0.id == repoId || $0.key == repoId }) {
                if let hKey = harnessKey {
                    return ("\(repo.name) — \(HarnessCatalog.appLabel(for: hKey))", repo.path)
                }
                return (repo.name, "\(repo.skillCount) workspace skills · \(repo.path)")
            }
            return ("Repository", "")

        case .store(let storeKey):
            if storeKey == "shared" {
                return ("Shared (~/.agents)", "~/.agents/skills")
            }
            let node = hierarchicalStores.first { $0.key == storeKey }
            return (node?.label ?? storeKey, node?.path ?? "")

        case .attention:
            let repoCount = gitHubRepoBundles.count
            let issueCount = issues.count
            if repoCount > 0 && issueCount > 0 {
                return (
                    "Flagged",
                    "\(repoCount) GitHub repo\(repoCount == 1 ? "" : "s") · \(issueCount) copy issue\(issueCount == 1 ? "" : "s")"
                )
            } else if repoCount > 0 {
                return ("Flagged", "\(repoCount) GitHub repo\(repoCount == 1 ? "" : "s")")
            }
            return ("Flagged", "\(issueCount) issue\(issueCount == 1 ? "" : "s")")

        case .discover:
            let trimmed = discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if isSearchingDiscover && discoverResults.isEmpty {
                return ("Discover", "Searching skills.sh…")
            }
            if !trimmed.isEmpty {
                return ("Discover", "skills.sh · \(discoverResults.count) result\(discoverResults.count == 1 ? "" : "s") for “\(trimmed)”")
            }
            return ("Discover", "skills.sh · \(discoverResults.count) popular skills")

        case .all:
            return ("All Skills", "\(uniqueSkillCount) skill\(uniqueSkillCount == 1 ? "" : "s")")
        }
    }

    private func computeOriginTierUncached(for skill: Skill) -> SkillOriginTier {
        let vaultStatus = vault.skillCloudStatus(for: skill)
        if vaultStatus != .localUnsynced {
            return .skillVault(vaultStatus)
        }

        let lower = skill.slug.lowercased()
        let summary = cachedVersionSummary(for: skill)
        let extEntry = vault.fastExternalProfileEntry(matchingSlug: lower)
        if summary?.isUpstreamTracked == true || extEntry != nil {
            let iconKey: String = {
                if let summary, summary.isUpstreamTracked, let key = summary.provenance.iconAppKey {
                    return key
                }
                if let ext = extEntry?.external {
                    return ext.sourceKind == "skills_sh" ? "skills.sh" : "github"
                }
                return "skills.sh"
            }()
            let sourceRef: String? = {
                if let ref = summary?.provenance.sourceRef, !ref.isEmpty {
                    return ref
                }
                return extEntry?.external?.upstreamDisplayRef
            }()
            return .trackedExternal(
                iconKey: iconKey,
                sourceRef: sourceRef,
                isCloudProfile: extEntry != nil,
                updateAvailable: extEntry?.external?.updateAvailable == true,
                externalEntryId: extEntry?.external?.id,
                externalVaultId: extEntry?.vaultId
            )
        }

        return .unsavedLocal
    }

    private func ensureOriginTierCache() -> OriginTierCache {
        let currentVaultRev = vault.vaultStateRevision
        let currentVersionRev = versionRevision
        if originTierCache.scanRevision == scanRevision,
           originTierCache.versionRevision == currentVersionRev,
           originTierCache.vaultRevision == currentVaultRev
        {
            return originTierCache
        }

        var tiersById: [String: SkillOriginTier] = [:]
        tiersById.reserveCapacity(scanResult.skills.count)
        for skill in scanResult.skills {
            tiersById[skill.id] = computeOriginTierUncached(for: skill)
        }

        var vaultCount = 0
        var trackedCount = 0
        var unsavedCount = 0
        var builtInCount = 0

        let grouped: [String: [Skill]] = scanCaches.variantsBySlug.isEmpty
            ? Dictionary(grouping: scanResult.skills, by: { $0.slug.lowercased() }).mapValues {
                $0.sorted { ShelfHierarchyAnalyzer.rankSkillCopy($0) < ShelfHierarchyAnalyzer.rankSkillCopy($1) }
            }
            : scanCaches.variantsBySlug

        for (_, ranked) in grouped {
            guard let primary = ranked.first else { continue }
            let tier = tiersById[primary.id] ?? computeOriginTierUncached(for: primary)
            switch tier {
            case .skillVault:
                vaultCount += 1
            case .trackedExternal:
                trackedCount += 1
            case .unsavedLocal:
                if ranked.contains(where: { isUnsavedLocalSkill($0, precomputedTier: tiersById[$0.id]) }) {
                    unsavedCount += 1
                } else {
                    builtInCount += 1
                }
            }
        }

        let next = OriginTierCache(
            scanRevision: scanRevision,
            versionRevision: currentVersionRev,
            vaultRevision: currentVaultRev,
            tiersBySkillId: tiersById,
            counts: (vaultCount, trackedCount, unsavedCount, builtInCount)
        )
        originTierCache = next
        return next
    }

    public func originTier(for skill: Skill) -> SkillOriginTier {
        let cache = ensureOriginTierCache()
        if let hit = cache.tiersBySkillId[skill.id] {
            return hit
        }
        return computeOriginTierUncached(for: skill)
    }

    public func cachedToolbarVaultSummary(
        compute: () -> (total: Int, updates: Int, pushes: Int)
    ) -> (total: Int, updates: Int, pushes: Int) {
        let currentVaultRev = vault.vaultStateRevision
        if toolbarVaultSummaryCache.scanRevision == scanRevision,
           toolbarVaultSummaryCache.vaultRevision == currentVaultRev
        {
            return toolbarVaultSummaryCache.summary
        }
        let fresh = compute()
        toolbarVaultSummaryCache = ToolbarVaultSummaryCache(
            scanRevision: scanRevision,
            vaultRevision: currentVaultRev,
            summary: fresh
        )
        return fresh
    }

    /// Human-readable origin label shown under the title for default harness built-ins and plugins
    /// (for example `"Cursor Built-in"`, `"Antigravity Built-in"`, or `"Cloudflare Plugin"`).
    public func builtInOrPluginSubtitle(for skill: Skill) -> String? {
        let lowerPath = skill.realPath.lowercased()
        let lowerKey = skill.store.key.lowercased()

        if GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: skill.realPath, storeKey: skill.store.key) {
            if lowerPath.contains("/skills-cursor/") || skill.store.appKey == "cursor" {
                return "Cursor Built-in"
            }
            if lowerPath.contains("/antigravity/") || skill.store.appKey == "antigravity" {
                return "Antigravity Built-in"
            }
            if lowerPath.contains("/.codex/") || skill.store.appKey == "codex" {
                return "Codex Built-in"
            }
            if let appKey = skill.store.appKey {
                return "\(HarnessCatalog.appLabel(for: appKey)) Built-in"
            }
            return "Built-in"
        }

        if skill.store.category == .plugin
            || lowerPath.contains("/plugins/")
            || lowerPath.contains("/superpowers/skills/")
            || lowerKey.hasPrefix("plugin:")
        {
            let rawLabel = skill.store.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawLabel.isEmpty {
                if rawLabel.localizedCaseInsensitiveContains("plugin") {
                    return rawLabel
                }
                return "\(rawLabel) Plugin"
            }
            return "Plugin"
        }

        return nil
    }

    /// True for any valid local card not yet synced to SkillVault or tracked upstream,
    /// so every unmanaged card exposes a one-click `+ Add to Vault` corner action.
    public func canAddLocalSkillToVault(_ skill: Skill) -> Bool {
        guard skill.invalid != true else { return false }
        guard originTier(for: skill) == .unsavedLocal else { return false }
        return true
    }

    /// True for unmanaged local skill folders that are neither SkillVault-synced, upstream-tracked,
    /// built-in harness/plugin skills, nor project-scoped repo skills.
    public func isUnsavedLocalSkill(_ skill: Skill) -> Bool {
        isUnsavedLocalSkill(skill, precomputedTier: nil)
    }

    private func isUnsavedLocalSkill(_ skill: Skill, precomputedTier: SkillOriginTier?) -> Bool {
        guard skill.invalid != true else { return false }
        let tier = precomputedTier ?? originTier(for: skill)
        guard tier == .unsavedLocal else { return false }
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
        return true
    }

    /// Unified human-readable origin label used consistently across Cards, List, Inspector,
    /// Menu Bar, Quick Launcher, Diff, Flagged Locations, and Delete modals.
    public func displayOriginLabel(for skill: Skill) -> String {
        switch originTier(for: skill) {
        case .skillVault(let status):
            let vaultRepo: String = {
                switch status {
                case .synced(let ns, _, _), .localDraft(let ns, _, _), .updateAvailable(let ns, _, _, _):
                    return vault.displayRepoOrNamespace(for: ns)
                case .localUnsynced:
                    return "SkillVault"
                }
            }()
            if let origin = builtInOrPluginSubtitle(for: skill) {
                return "\(vaultRepo) · \(origin)"
            }
            return vaultRepo
        case .trackedExternal(_, let sourceRef, _, _, _, _):
            if let sourceRef, !sourceRef.isEmpty {
                return sourceRef
            }
            return cachedVersionSummary(for: skill)?.provenance.displaySourceName ?? "Tracked"
        case .unsavedLocal:
            if let origin = builtInOrPluginSubtitle(for: skill) {
                return origin
            }
            if skill.store.key == "shared" || skill.store.category == .shared {
                return "Local folder"
            }
            return skill.store.label
        }
    }

    public var originTierCounts: (vault: Int, tracked: Int, unsavedLocal: Int, builtIn: Int) {
        ensureOriginTierCache().counts
    }

    public var unsavedLocalSkillCount: Int {
        originTierCounts.unsavedLocal
    }

    public func variants(for skill: Skill) -> [Skill] {
        let key = skill.slug.lowercased()
        if let cached = scanCaches.variantsBySlug[key] {
            return cached
        }
        return scanResult.skills
            .filter { $0.slug.lowercased() == key }
            .sorted { a, b in
                let ra = ShelfHierarchyAnalyzer.rankSkillCopy(a)
                let rb = ShelfHierarchyAnalyzer.rankSkillCopy(b)
                if ra != rb { return ra < rb }
                return a.updatedAt > b.updatedAt
            }
    }

    nonisolated private static func normalizedQuery(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func searchEntries(
        _ query: String,
        limit: Int? = nil,
        includeStore: Bool = true,
        includeHarnesses: Bool = true,
        useSortOrder: Bool = true
    ) -> [SkillEntry] {
        let base = useSortOrder ? sortedQuickEntries : scanCaches.deduplicated
        let normalized = Self.normalizedQuery(query)
        guard !normalized.isEmpty else {
            return limit.map { Array(base.prefix($0)) } ?? base
        }
        return base.filter { entry in
            scanCaches.searchFieldsById[entry.skill.id]?.matches(
                normalized,
                includeStore: includeStore,
                includeHarnesses: includeHarnesses
            ) == true
        }
    }

    private func rebuildQuickSearchOrder() {
        let orderedFlat = sortOrder == .nameAsc
            ? scanCaches.unfilteredFlat
            : Self.sortCollapsed(
                scanCaches.unfilteredFlat,
                by: sortOrder,
                usage30d: usageSummaries30d,
                usageAllTime: usageSummariesAllTime
            )
        sortedQuickEntries = orderedFlat.map { ($0.skill, $0.variants.count) }
        rebuildMenuSearch()
        launcherFilteredSkills = searchEntries(launcherQuery, limit: 40)
        commandKMatches = searchEntries(commandKQuery)
    }

    private func rebuildMenuSearch() {
        menuFilteredSkills = searchEntries(menuSearchText, limit: 40, includeHarnesses: false).map(\.skill)
    }

    private func rebuildSkillSetSearch() {
        skillSetMatches = searchEntries(skillSetFilter, includeStore: false, includeHarnesses: false, useSortOrder: false).map(\.skill)
    }

    // MARK: - Actions

    public func skillAppEntries(for skill: Skill) -> [SkillAppEntry] {
        let entries = scanCaches.skillsById[skill.id]?.apps ?? skill.apps
        guard var changes = confirmedAppChanges[skill.id] else { return entries }
        return entries.map { changes.removeValue(forKey: $0.app) ?? $0 }
            + changes.values.sorted { $0.app < $1.app }
    }

    public func isSkillEnabled(_ skill: Skill, in appKey: String) -> Bool {
        if let entry = confirmedAppChanges[skill.id]?[appKey] {
            return entry.enabled && entry.kind != .broken
        }
        let entries = scanCaches.skillsById[skill.id]?.apps ?? skill.apps
        return entries.contains { $0.app == appKey && $0.enabled && $0.kind != .broken }
    }

    public func isSkillMasterEnabled(_ skill: Skill) -> Bool {
        skillAppEntries(for: skill).contains { $0.enabled && $0.kind != .broken }
    }

    public func isPackMasterEnabled(_ pack: ShelfPack) -> Bool {
        pack.skills.contains { isSkillMasterEnabled($0) }
    }

    private func effectiveSkill(_ skill: Skill) -> Skill {
        var current = scanCaches.skillsById[skill.id] ?? skill
        current.apps = skillAppEntries(for: current)
        return current
    }

    public func requestToggleSkillApp(_ skill: Skill, appKey: String, requireConfirmationOnDisable: Bool = false) {
        guard canMutateLibrary else { return }
        let currentlyEnabled = isSkillEnabled(skill, in: appKey)
        if currentlyEnabled && requireConfirmationOnDisable {
            let appLabel = HarnessCatalog.appLabel(for: appKey)
            let targetPath = skillAppEntries(for: skill).first(where: { $0.app == appKey })?.path ?? "~/.\(appKey)/skills/\(skill.slug)"
            pendingConfirmation = PendingConfirmation(
                kind: .disableApp(skill: skill, appKey: appKey),
                title: "Disable in \(appLabel)?",
                headerBadge: appLabel,
                description: "This unlinks \"\(skill.name)\" from \(appLabel) on disk.",
                confirmButtonTitle: "Disable",
                isDestructiveDelete: false,
                operations: [ConfirmationOperationRow(label: appLabel, badge: "UNLINK", path: targetPath)]
            )
        } else {
            executeToggleSkillApp(skill, appKey: appKey, enabled: !currentlyEnabled)
        }
    }

    public var canMutateLibrary: Bool {
        pendingMutation == nil && !isWritingLibrarySettings && !isSyncing && !isPreparingExport && isUpdatingSkillsShSlug == nil && versionOperationSlug == nil
    }

    public func isSkillMutationPending(_ skill: Skill) -> Bool {
        pendingSkillSlugs.contains(skill.slug.lowercased())
    }

    @discardableResult
    private func runLibraryMutation(
        slugs: [String],
        message: String,
        completion: NotchToastPayload? = nil,
        onSuccess: (() -> Void)? = nil,
        onFailure: ((String) -> Void)? = nil,
        waitsForCatalog: Bool = true,
        work: @escaping @Sendable () -> ToggleSkillResult
    ) -> Bool {
        guard canMutateLibrary else { return false }
        libraryRevision += 1
        isWritingSkillFiles = true
        pendingSkillSlugs = Set(slugs.map { $0.lowercased() })
        pendingMutation = message
        Task {
            await pauseVersionWorkForLibraryWrite()
            watcher?.suppressNextEvents(for: 2.0)
            let result = await Task.detached(priority: .userInitiated, operation: work).value
            for (skillId, entries) in result.appChanges {
                for entry in entries {
                    confirmedAppChanges[skillId, default: [:]][entry.app] = entry
                }
            }
            let error = result.error ?? (result.success ? nil : "Could not update the library.")
            statusBanner = error
            isWritingSkillFiles = false

            // A failed batch may have committed some of its changes.
            // Queue reconciliation before calling out to UI code that could start another write.
            let reconciliation = queueScan(reason: .mutation)
            if waitsForCatalog { await reconciliation?.value }
            pendingSkillSlugs.removeAll()
            pendingMutation = nil
            if waitsForCatalog { startVersionWorkIfNeeded() }

            if let error {
                onFailure?(error)
                onToast?(NotchToastPayload(title: "Library Change", subtitle: error, symbol: "exclamationmark.triangle.fill", isWarning: true))
            } else {
                onSuccess?()
                if let completion { onToast?(completion) }
            }
        }
        return true
    }

    public func executeToggleSkillApp(_ skill: Skill, appKey: String, enabled: Bool) {
        toggleSkillLocations([skill], apps: [appKey], label: skill.name, destination: HarnessCatalog.appLabel(for: appKey), enabled: enabled)
    }

    public func requestToggleUniversalHarnesses(_ skill: Skill, enabled: Bool) {
        let targetKeys = primaryHarnesses.map(\.key).filter { HarnessCatalog.nativeSharedAgentsApps.contains($0) }
        guard !targetKeys.isEmpty else {
            statusBanner = "No universal harnesses installed."
            return
        }
        toggleSkillLocations([skill], apps: targetKeys, label: skill.name, destination: "Universal Harnesses", enabled: enabled)
    }

    private func toggleSkillLocations(
        _ skills: [Skill],
        apps: [String],
        label: String,
        destination: String,
        enabled: Bool
    ) {
        let currentSkills = skills.map(effectiveSkill)
        runLibraryMutation(
            slugs: skills.map(\.slug),
            message: "\(enabled ? "Enabling" : "Disabling") \(label)…",
            completion: NotchToastPayload(title: label, subtitle: "\(enabled ? "Enabled" : "Disabled") in \(destination)", symbol: enabled ? "checkmark.circle.fill" : "minus.circle.fill"),
            waitsForCatalog: false
        ) { [store, scanResult] in
            var changes: [String: [SkillAppEntry]] = [:]
            var lastError: String?
            for skill in currentSkills {
                for app in apps {
                    let result = store.toggleSkillApp(skill: skill, app: app, enabled: enabled, scanResult: scanResult)
                    changes[skill.id, default: []].append(contentsOf: result.appChanges[skill.id] ?? [])
                    if !result.success { lastError = result.error ?? "Could not update \(label)." }
                }
            }
            return ToggleSkillResult(success: lastError == nil, error: lastError, appChanges: changes)
        }
    }

    public func requestToggleSkillMaster(_ skill: Skill, requireConfirmationOnDisable: Bool = false) {
        guard canMutateLibrary else { return }
        let anyOn = isSkillMasterEnabled(skill)
        if anyOn && requireConfirmationOnDisable {
            let activeEntries = skillAppEntries(for: skill).filter { $0.enabled && $0.kind != .broken }
            let ops = activeEntries.map {
                ConfirmationOperationRow(label: HarnessCatalog.appLabel(for: $0.app), badge: "UNLINK", path: $0.path)
            }
            pendingConfirmation = PendingConfirmation(
                kind: .disableSkill(skill: skill),
                title: "Disable \(skill.name)?",
                headerBadge: "\(activeEntries.count) harnesses",
                description: "Unlinks \"\(skill.name)\" across active harnesses.",
                confirmButtonTitle: "Disable",
                isDestructiveDelete: false,
                operations: ops
            )
        } else {
            executeToggleSkillMaster(skill, enabled: !anyOn)
        }
    }

    public func executeToggleSkillMaster(_ skill: Skill, enabled: Bool) {
        let current = effectiveSkill(skill)
        runLibraryMutation(
            slugs: [skill.slug],
            message: "\(enabled ? "Enabling" : "Disabling") \(skill.name)…",
            completion: NotchToastPayload(title: skill.name, subtitle: enabled ? "Enabled" : "Disabled", symbol: enabled ? "checkmark.circle.fill" : "minus.circle.fill"),
            waitsForCatalog: false
        ) { [store, scanResult] in
            store.toggleSkillMaster(skill: current, enabled: enabled, scanResult: scanResult)
        }
    }

    public func requestTogglePack(_ pack: ShelfPack) {
        executeTogglePack(pack, enabled: !isPackMasterEnabled(pack))
    }

    public func executeTogglePack(_ pack: ShelfPack, enabled: Bool) {
        var current = pack
        current.skills = pack.skills.map(effectiveSkill)
        let effectivePack = current
        runLibraryMutation(
            slugs: pack.skills.map(\.slug),
            message: "\(enabled ? "Enabling" : "Disabling") \(pack.label)…",
            completion: NotchToastPayload(title: pack.label, subtitle: enabled ? "Enabled" : "Disabled", symbol: "shippingbox.fill"),
            waitsForCatalog: false
        ) { [store, scanResult] in
            store.togglePack(pack: effectivePack, enabled: enabled, scanResult: scanResult)
        }
    }

    public func requestDeleteSkill(_ skill: Skill) {
        guard canMutateLibrary else { return }
        var ops: [ConfirmationOperationRow] = [
            ConfirmationOperationRow(
                label: displayOriginLabel(for: skill),
                badge: "DELETE",
                path: PathUtils.toTilde(skill.realPath, home: store.userHome)
            )
        ]
        for entry in skillAppEntries(for: skill) {
            ops.append(ConfirmationOperationRow(label: HarnessCatalog.appLabel(for: entry.app), badge: "UNLINK", path: entry.path))
        }
        pendingConfirmation = PendingConfirmation(
            kind: .deleteSkill(skill: skill),
            title: "Delete \"\(skill.name)\" from Disk?",
            headerBadge: "PERMANENT",
            description: "Permanently deletes the skill directory and removes shortcuts across all harnesses. This cannot be undone.",
            confirmButtonTitle: "Delete Skill",
            isDestructiveDelete: true,
            operations: ops
        )
    }

    public func confirmPendingOperation() {
        guard canMutateLibrary, let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        switch pending.kind {
        case .disableApp(let skill, let appKey):
            executeToggleSkillApp(skill, appKey: appKey, enabled: false)
        case .disableSkill(let skill):
            executeToggleSkillMaster(skill, enabled: false)
        case .disablePack(let pack):
            executeTogglePack(pack, enabled: false)
        case .deleteSkill(let skill):
            let current = effectiveSkill(skill)
            if selectedSkillId == skill.id || selectedSkillId == current.id {
                isInspectorPresented = false
            }
            let deletedCanonicalPath = URL(
                fileURLWithPath: PathUtils.expandTilde(current.realPath, home: store.userHome)
            ).standardizedFileURL.path
            let agentsRoot = (store.userHome as NSString).appendingPathComponent(".agents/skills")
            runLibraryMutation(
                slugs: [skill.slug],
                message: "Deleting \(skill.name)…",
                completion: NotchToastPayload(title: "Deleted Skill", subtitle: skill.name, symbol: "trash.fill", isWarning: true),
                onSuccess: { [weak self] in
                    guard let self else { return }
                    // Remove only the syncedSkills entry bound to the deleted path (never unrelated duplicate copies)
                    var vState = self.vault.client.loadLocalState()
                    let beforeCount = vState.syncedSkills.count
                    vState.syncedSkills = vState.syncedSkills.filter { _, entry in
                        let entryCanonicalPath: String = {
                            if let saved = entry.localPath, !saved.isEmpty {
                                return URL(fileURLWithPath: PathUtils.expandTilde(saved, home: self.store.userHome))
                                    .standardizedFileURL.path
                            }
                            return URL(fileURLWithPath: (agentsRoot as NSString).appendingPathComponent(entry.folderName))
                                .standardizedFileURL.path
                        }()
                        return entryCanonicalPath != deletedCanonicalPath
                    }
                    if vState.syncedSkills.count != beforeCount {
                        vState.updatedAt = PathUtils.isoTimestamp()
                        try? self.vault.client.saveLocalState(vState)
                        self.vault.localState = vState
                    }
                }
            ) { [triage] in
                let result = triage.deleteSkillFromDisk(skillId: current.id, realPath: current.realPath, appPaths: current.apps.map(\.path))
                return ToggleSkillResult(success: result.success, error: result.error)
            }
        }
    }

    public func syncNow(setId: String? = nil) {
        guard canMutateLibrary, !isFindingSkills else { return }
        let effectiveSetId = setId ?? activeSkillSet?.id
        if effectiveSetId == nil && (state.skillSets ?? []).isEmpty {
            editingSkillSet = nil
            initialSlugsForNewSet = Array(selectedSkillSlugs)
            onOpenLibraryRequested?()
            showingSkillSetSheet = true
            return
        }
        Task {
            do {
                guard let report = try await performSync(options: SyncRunOptions(setId: effectiveSetId), showProgress: true) else { return }
                let summary = ShelfSyncEngine.formatSyncSummary(report)
                recordActivity(MenuActivityItem(
                    kind: .sync,
                    title: effectiveSetId != nil ? "Skill Set Synced" : "Skill Sets Synced",
                    subtitle: summary
                ))
                onToast?(NotchToastPayload(
                    title: effectiveSetId != nil ? "Skill Set Synced" : "Vault Synced",
                    subtitle: summary,
                    symbol: "checkmark.seal.fill"
                ))
            } catch {
                statusBanner = error.localizedDescription
                onToast?(NotchToastPayload(title: "Sync Failed", subtitle: error.localizedDescription, symbol: "exclamationmark.triangle.fill", isWarning: true))
                await refreshScan(reason: .mutation)
            }
        }
    }

    private func performSync(options: SyncRunOptions, showProgress: Bool) async throws -> SyncReport? {
        guard canMutateLibrary else { return nil }
        isSyncing = true
        let progressID = UUID()
        syncProgressID = progressID
        if showProgress { showSyncPhase(.scanningSources) }
        defer {
            isSyncing = false
            syncProgressID = nil
            syncProgress = nil
            startVersionWorkIfNeeded()
            if let reason = pendingScanReason {
                Task { await refreshScan(reason: reason) }
            }
        }

        await scanTask?.value
        await pauseVersionWorkForLibraryWrite()
        watcher?.suppressNextEvents(for: 2.2)
        let revision = stateRevision
        let outcome = try await syncEngine.runSync(options: options) { [weak self] phase in
            guard showProgress else { return }
            Task { @MainActor [weak self] in
                guard let self, syncProgressID == progressID else { return }
                showSyncPhase(phase)
            }
        }
        syncProgressID = nil
        watcher?.suppressNextEvents(for: 2.2)
        if showProgress { showSyncPhase(.refreshingLibrary) }
        await publishCatalog(outcome.result, stateRevision: revision, libraryRevision: libraryRevision)
        didCompleteFirstScan = true
        watcher?.watch(paths: outcome.result.watchedFolders, home: store.userHome)
        scheduleVersionSummaries(fingerprints: outcome.fingerprintsByRealPath, ensureBaselines: true)
        lastSyncSummary = ShelfSyncEngine.formatSyncSummary(outcome.report)
        return outcome.report
    }

    private func showSyncPhase(_ phase: ShelfSyncPhase) {
        guard syncProgress != phase.label else { return }
        syncProgress = phase.label
        onToast?(NotchToastPayload(
            title: "Syncing Skill Sets…",
            subtitle: phase.label,
            symbol: "arrow.triangle.2.circlepath",
            isLoading: true
        ))
    }

    public func promoteToGlobal(_ skill: Skill) {
        let others = variants(for: skill).filter { $0.id != skill.id }
        let paths = others.flatMap { [$0.realPath] + $0.apps.map(\.path) }
        runTriageMutation(
            slug: skill.slug,
            message: "Promoting \(skill.name)…",
            completion: NotchToastPayload(title: "Promoted to Global", subtitle: "~/.agents/skills/\(skill.slug)", symbol: "globe"),
            onSuccess: { self.promotedRepoSlugs.insert(skill.slug.lowercased()) }
        ) { [triage] in
            triage.consolidateToShared(slug: skill.slug, sourcePath: skill.realPath, duplicatePaths: paths)
        }
    }

    @discardableResult
    private func runTriageMutation(
        slug: String,
        message: String,
        completion: NotchToastPayload? = nil,
        onSuccess: (() -> Void)? = nil,
        work: @escaping @Sendable () -> TriageActionResult
    ) -> Bool {
        runLibraryMutation(slugs: [slug], message: message, completion: completion, onSuccess: onSuccess) {
            let result = work()
            return ToggleSkillResult(success: result.success, error: result.error)
        }
    }

    private func reportMissingShortcut(for issue: SkillIssue) -> Bool {
        let message = "No broken shortcut path found for \(issue.name)."
        statusBanner = message
        onToast?(NotchToastPayload(title: issue.name, subtitle: message, symbol: "exclamationmark.triangle.fill", isWarning: true))
        return false
    }

    @discardableResult
    public func removeBrokenIssue(_ issue: SkillIssue) -> Bool {
        let broken = issue.locations.filter { $0.kind == "broken" }
        let targets = broken.isEmpty ? Array(issue.locations.prefix(1)) : broken
        guard !targets.isEmpty else { return reportMissingShortcut(for: issue) }
        return runTriageMutation(
            slug: issue.slug,
            message: "Removing broken shortcuts…",
            completion: NotchToastPayload(title: "Removed Broken Link", subtitle: issue.name, symbol: "trash.fill")
        ) { [triage] in
            var removedAny = false
            var lastError: String?
            for target in targets {
                let result = triage.removeBrokenSkill(targetPath: target.path)
                removedAny = removedAny || result.success
                if !result.success { lastError = result.error ?? "Could not remove a broken shortcut." }
            }
            return TriageActionResult(success: removedAny, error: lastError)
        }
    }

    func applyCopyReview(_ plan: SkillConsolidationPlan, slug: String) -> Bool {
        runTriageMutation(
            slug: slug,
            message: "Linking copies of \(slug)…",
            completion: NotchToastPayload(title: "Shared Copy Updated", subtitle: slug, symbol: "checkmark.circle.fill")
        ) { [triage] in
            triage.consolidateToShared(plan)
        }
    }

    func applyShortcutRepair(path: String, target: String, slug: String) -> Bool {
        runTriageMutation(
            slug: slug,
            message: "Repairing shortcut…",
            completion: NotchToastPayload(title: "Repaired Shortcut", subtitle: slug, symbol: "checkmark.circle.fill")
        ) { [triage] in
            let expanded = PathUtils.expandTilde(path, home: triage.store.userHome)
            guard ShelfStore.isSymbolicLink(atPath: expanded), !FileManager.default.fileExists(atPath: expanded) else {
                return TriageActionResult(success: false, error: "This shortcut has changed. Review it again before repairing.")
            }
            return triage.repairBrokenSymlink(brokenPath: path, canonicalTarget: target)
        }
    }

    public func dismissIssue(_ issue: SkillIssue) {
        updateDismissedIssues(dismissing: issue.id)
    }

    public func resetDismissedIssues() {
        updateDismissedIssues(dismissing: nil)
    }

    private func updateDismissedIssues(dismissing issueId: String?) {
        performStateEdit({ [triage] in
            try triage.updateDismissedIssues(dismissing: issueId)
        }, onSuccess: { updated in
            self.state = updated
            self.issues = self.triage.detectIssues(in: self.scanResult, state: updated)
            self.ensureValidSelection()
            self.onStatusBadgeChanged?(self.uniqueSkillCount, self.issues.count)
        })
    }

    private var isWritingLibrarySettings = false

    private func performStateEdit<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value,
        onSuccess: @escaping (Value) -> Void,
        onFailure: ((String) -> Void)? = nil,
        onFinish: (() -> Void)? = nil
    ) {
        guard canMutateLibrary else { return }
        isWritingLibrarySettings = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result(catching: work) }.value
            isWritingLibrarySettings = false
            switch result {
            case .success(let value):
                statusBanner = nil
                onSuccess(value)
            case .failure(let error):
                let message = error.localizedDescription
                statusBanner = message
                onFailure?(message)
                onToast?(NotchToastPayload(title: "Could Not Save Changes", subtitle: message, symbol: "exclamationmark.triangle.fill", isWarning: true))
            }
            onFinish?()
            startVersionWorkIfNeeded()
        }
    }

    @discardableResult
    public func showDiff(for issue: SkillIssue) -> Task<Void, Never>? {
        guard issue.locations.count >= 2 else { return nil }
        let locA = issue.locations[0]
        let locB = issue.locations[1]
        return loadDiff(DiffInspectorContext(
            skillName: issue.name,
            slug: issue.slug,
            appKeyA: locA.app,
            appLabelA: locA.appLabel,
            pathA: locA.path,
            appKeyB: locB.app,
            appLabelB: locB.appLabel,
            pathB: locB.path
        ))
    }

    func compareSkillCopies(_ a: Skill, _ b: Skill) async -> DiffInspectorContext {
        await computedDiff(DiffInspectorContext(
            skillName: a.name,
            slug: a.slug,
            appKeyA: a.store.appKey ?? a.store.key,
            appLabelA: displayOriginLabel(for: a),
            pathA: PathUtils.toTilde(a.realPath, home: store.userHome),
            appKeyB: b.store.appKey ?? b.store.key,
            appLabelB: displayOriginLabel(for: b),
            pathB: PathUtils.toTilde(b.realPath, home: store.userHome)
        ))
    }

    private func computedDiff(_ context: DiffInspectorContext) async -> DiffInspectorContext {
        let triage = self.triage
        let (pathA, pathB) = (context.pathA, context.pathB)
        let (diff, rows) = await Task.detached(priority: .userInitiated) {
            let diff = triage.computeDiff(fileA: pathA, fileB: pathB)
            return (diff, ShelfHierarchyAnalyzer.buildSideBySideRows(from: diff.lines))
        }.value
        var result = context
        result.diff = diff
        result.splitRows = rows
        return result
    }

    @discardableResult
    private func loadDiff(_ context: DiffInspectorContext) -> Task<Void, Never> {
        activeDiffContext = context
        return Task {
            let resolved = await computedDiff(context)
            if activeDiffContext?.id == context.id { activeDiffContext = resolved }
        }
    }

    private var pendingNotificationsEnabled: Bool?
    private var pendingAutoSyncWatcher: Bool?

    public var notificationsEnabled: Bool {
        pendingNotificationsEnabled ?? state.syncSettings?.notificationsEnabled ?? true
    }

    public var autoSyncWatcherEnabled: Bool {
        pendingAutoSyncWatcher ?? state.syncSettings?.autoSyncWatcher ?? false
    }

    public func setNotificationsEnabled(_ enabled: Bool) {
        guard canMutateLibrary else { return }
        pendingNotificationsEnabled = enabled
        performStateEdit({ [syncEngine, store] in
            _ = try syncEngine.updateSyncSettings(notificationsEnabled: enabled)
            return store.loadState()
        }, onSuccess: { self.state = $0 }, onFinish: { self.pendingNotificationsEnabled = nil })
    }

    public var menuQuickLookSkill: Skill? {
        guard let qid = menuQuickLookSkillId else { return nil }
        return scanCaches.skillsById[qid]
    }

    public func openMenuQuickLook(forSlug slug: String) {
        let lower = slug.lowercased()
        if let match = scanCaches.variantsBySlug[lower]?.first {
            menuSearchText = ""
            if let idx = menuFilteredSkills.firstIndex(where: { $0.id == match.id }) {
                menuSelectedIndex = idx
            }
            menuQuickLookSkillId = match.id
        }
    }

    public func setAutoSyncWatcher(_ enabled: Bool) {
        guard canMutateLibrary else { return }
        pendingAutoSyncWatcher = enabled
        performStateEdit({ [syncEngine, store] in
            _ = try syncEngine.updateSyncSettings(autoSyncWatcher: enabled)
            return store.loadState()
        }, onSuccess: { self.state = $0 }, onFinish: { self.pendingAutoSyncWatcher = nil })
    }

    public private(set) var isChangingLaunchAtLogin = false

    public func setLaunchAtLogin(_ enabled: Bool) {
        guard !isChangingLaunchAtLogin else { return }
        isChangingLaunchAtLogin = true
        launchAtLogin = enabled
        Task {
            let outcome = await Task.detached(priority: .userInitiated) {
                var problem: String?
                do {
                    if enabled {
                        try SMAppService.mainApp.register()
                    } else {
                        try SMAppService.mainApp.unregister()
                    }
                } catch {
                    problem = error.localizedDescription
                }
                return (SMAppService.mainApp.status == .enabled, problem)
            }.value
            launchAtLogin = outcome.0
            isChangingLaunchAtLogin = false
            if let problem = outcome.1 {
                statusBanner = problem
                onToast?(NotchToastPayload(title: "Could Not Change Launch at Login", subtitle: problem, symbol: "exclamationmark.triangle.fill", isWarning: true))
            }
        }
    }

    func presentNewSkillSet() {
        editingSkillSet = nil
        initialSlugsForNewSet = Array(selectedSkillSlugs)
        showingSkillSetSheet = true
    }

    public func saveSkillSet(
        id: String?,
        name: String,
        description: String,
        skillSlugs: [String],
        targetHarnesses: [String],
        mode: SyncReconcileMode,
        onSuccess: (() -> Void)? = nil,
        onFailure: ((String) -> Void)? = nil
    ) {
        performStateEdit({ [syncEngine] in
            try syncEngine.upsertSkillSet(
                id: id,
                name: name,
                description: description,
                skillSlugs: skillSlugs,
                targetHarnesses: targetHarnesses,
                mode: mode
            )
        }, onSuccess: { saved in
            self.state = saved.state
            self.isSelectingSkills = false
            self.selectedSkillSlugs.removeAll()
            self.setSidebarSection(.skillSets, expanded: true)
            self.sidebarSelection = .set(saved.set.id)
            onSuccess?()
            self.syncNow(setId: saved.set.id)
        }, onFailure: onFailure)
    }

    public func deleteSkillSet(_ set: SkillSet, onSuccess: (() -> Void)? = nil, onFailure: ((String) -> Void)? = nil) {
        performStateEdit({ [syncEngine, store] in
            _ = try syncEngine.deleteSkillSet(idOrName: set.id)
            return store.loadState()
        }, onSuccess: { updated in
            self.state = updated
            if case .set(let selectedId) = self.sidebarSelection, selectedId == set.id {
                self.sidebarSelection = .all
            }
            onSuccess?()
        }, onFailure: onFailure)
    }

    public func addOrUpdateHarness(
        key: String,
        label: String,
        globalPath: String,
        deliveryKind: HarnessDeliveryKind,
        createFolder: Bool,
        onSuccess: (() -> Void)? = nil,
        onFailure: ((String) -> Void)? = nil
    ) {
        let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        runCatalogEdit("Adding \(label)…", onSuccess: {
            let harnessKey = cleanKey.isEmpty ? "custom-harness" : cleanKey
            self.showSidebarHarness(harnessKey)
            self.sidebarSelection = .app(harnessKey)
            onSuccess?()
        }, onFailure: onFailure) { [store] in
            _ = try store.upsertCustomHarness(
                key: key,
                label: label,
                globalPath: globalPath,
                deliveryKind: deliveryKind,
                createFolder: createFolder
            )
        }
    }

    public func removeCustomHarness(key: String) {
        runCatalogEdit("Removing harness…", onSuccess: {
            if case .app(let selectedKey, _) = self.sidebarSelection, selectedKey == key {
                self.sidebarSelection = .all
            }
        }) { [store] in
            try store.removeCustomHarness(key: key)
        }
    }

    public func addWatchFolder(_ folder: String, onSuccess: (() -> Void)? = nil, onFailure: ((String) -> Void)? = nil) {
        runCatalogEdit("Scanning folder…", onSuccess: {
            self.setSidebarSection(.locations, expanded: true)
            onSuccess?()
        }, onFailure: onFailure) { [store] in
            try store.addWatchFolder(folder)
        }
    }

    public func removeWatchFolder(_ folder: String, onFailure: ((String) -> Void)? = nil) {
        runCatalogEdit("Removing watched folder…", onFailure: onFailure) { [store] in
            try store.removeWatchFolder(folder)
        }
    }

    private func runCatalogEdit(
        _ message: String,
        onSuccess: (() -> Void)? = nil,
        onFailure: ((String) -> Void)? = nil,
        work: @escaping @Sendable () throws -> Void
    ) {
        runLibraryMutation(slugs: [], message: message, onSuccess: onSuccess, onFailure: onFailure) {
            do {
                try work()
                return ToggleSkillResult(success: true)
            } catch {
                return ToggleSkillResult(success: false, error: error.localizedDescription)
            }
        }
    }

    public func saveExportZipViaDialog(sourceZipTildePath: String, suggestedFilename: String) {
        guard let destination = chooseExportDestination(named: suggestedFilename) else { return }
        let source = PathUtils.expandTilde(sourceZipTildePath, home: store.userHome)
        performExport("Saving ZIP…", destination: destination, successTitle: "Saved Export Archive") { _, _ in
            guard FileManager.default.fileExists(atPath: source) else {
                throw CocoaError(.fileNoSuchFile, userInfo: [
                    NSLocalizedDescriptionKey: "Run Sync first to generate \(suggestedFilename)."
                ])
            }
            return source
        }
    }

    public func copyToPasteboard(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        onToast?(NotchToastPayload(title: "Copied \(label)", subtitle: String(text.prefix(48)), symbol: "doc.on.doc.fill"))
    }

    public func isPackEnabled(_ pack: ShelfPack, in appKey: String) -> Bool {
        pack.skills.contains { sk in isSkillEnabled(sk, in: appKey) }
    }

    public func requestTogglePackApp(_ pack: ShelfPack, appKey: String) {
        toggleSkillLocations(
            pack.skills,
            apps: [appKey],
            label: pack.label,
            destination: HarnessCatalog.appLabel(for: appKey),
            enabled: !isPackEnabled(pack, in: appKey)
        )
    }

    public func revealSkillZip(_ skill: Skill) {
        guard canMutateLibrary else { return }
        revealingSkillZipID = skill.id
        let engine = syncEngine
        performExport("Preparing ZIP…") { _, scan in
            let current = scan.skills.first { $0.id == skill.id } ?? skill
            return try engine.exportSingleSkillZip(skill: current)
        }
    }

    public func saveSetInstallerViaDialog(_ set: SkillSet) {
        let existing = set.exportScript.map { PathUtils.expandTilde($0, home: store.userHome) }
        let filename = existing.map { URL(fileURLWithPath: $0).lastPathComponent }
            ?? installerFilename(for: set.id)
        guard let destination = chooseExportDestination(named: filename) else { return }
        let engine = syncEngine
        performExport("Preparing installer…", destination: destination, successTitle: "Saved Export Script") { state, scan in
            if let existing, FileManager.default.fileExists(atPath: existing) {
                return existing
            }
            return try engine.exportSlugsPackInstaller(
                id: set.id, label: set.name, slugs: set.skillSlugs, state: state, scanResult: scan, bucket: "sets"
            )
        }
    }

    public func saveHarnessInstallerViaDialog(_ harnessKey: String) {
        guard let destination = chooseExportDestination(named: installerFilename(for: harnessKey)) else { return }
        let label = HarnessCatalog.appLabel(for: harnessKey)
        let engine = syncEngine
        performExport("Preparing installer…", destination: destination, successTitle: "Saved Export Script") { state, scan in
            let slugs = state.cloudTargetSkills?[harnessKey]
                ?? scan.skills
                    .filter { skill in skill.apps.contains { $0.app == harnessKey && $0.enabled && $0.kind != .broken } }
                    .map(\.slug)
            guard !slugs.isEmpty else {
                throw CocoaError(.fileNoSuchFile, userInfo: [
                    NSLocalizedDescriptionKey: "Enable or sync at least one skill in \(label) first."
                ])
            }
            return try engine.exportSlugsPackInstaller(
                id: harnessKey, label: label, slugs: slugs, state: state, scanResult: scan, bucket: "targets"
            )
        }
    }

    public func savePackInstallerViaDialog(_ pack: ShelfPack) {
        guard let destination = chooseExportDestination(named: installerFilename(for: pack.id)) else { return }
        let engine = syncEngine
        performExport("Preparing installer…", destination: destination, successTitle: "Saved Export Script") { _, scan in
            let currentByID = Dictionary(scan.skills.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let skills = pack.skills.map { currentByID[$0.id] ?? $0 }
            return try engine.exportSkillsPackInstaller(id: pack.id, label: pack.label, skills: skills)
        }
    }

    private func installerFilename(for id: String) -> String {
        "\(ShelfSyncEngine.slugifySetId(id))-installer.py"
    }

    private func chooseExportDestination(named filename: String) -> URL? {
        guard canMutateLibrary else { return nil }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = filename
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private func performExport(
        _ progress: String,
        destination: URL? = nil,
        successTitle: String = "",
        prepare: @escaping @Sendable (ShelfStateFile, ScanResult) throws -> String
    ) {
        guard canMutateLibrary else { return }
        isPreparingExport = true
        Task {
            let showProgress = Task {
                guard (try? await Task.sleep(for: .milliseconds(175))) != nil,
                      !Task.isCancelled else { return }
                exportProgress = progress
            }
            defer {
                showProgress.cancel()
                exportProgress = nil
                revealingSkillZipID = nil
                isPreparingExport = false
                startVersionWorkIfNeeded()
            }

            do {
                await scanTask?.value
                let (state, scan) = (state, scanResult)
                let source = try await Task.detached(priority: .userInitiated) {
                    let source = URL(fileURLWithPath: try prepare(state, scan)).standardizedFileURL
                    if let destination, destination.standardizedFileURL != source {
                        try Self.copyExport(source, to: destination)
                    }
                    return source
                }.value
                if let destination {
                    onToast?(NotchToastPayload(
                        title: successTitle, subtitle: destination.lastPathComponent, symbol: "arrow.down.circle.fill"
                    ))
                } else {
                    store.revealInFinder(source.path)
                }
            } catch {
                statusBanner = error.localizedDescription
                onToast?(NotchToastPayload(
                    title: destination == nil ? "Export Failed" : "Save Failed",
                    subtitle: error.localizedDescription, symbol: "exclamationmark.triangle.fill"
                ))
            }
        }
    }

    private nonisolated static func copyExport(_ source: URL, to destination: URL) throws {
        let files = FileManager.default
        if files.fileExists(atPath: destination.path) {
            let temp = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            defer { try? files.removeItem(at: temp) }
            try files.copyItem(at: source, to: temp)
            _ = try files.replaceItemAt(destination, withItemAt: temp, options: .usingNewMetadataOnly)
        } else {
            try files.copyItem(at: source, to: destination)
        }
    }

    /// Fast O(1) lookup for card rendering (avoids disk hashing during scroll).
    public func cachedVersionSummary(for skill: Skill) -> SkillVersionSummary? {
        _ = versionRevision
        return cachedVersionSummaries[skill.slug.lowercased()]
    }

    /// Pure O(1) read-only lookup for Inspector views — never blocks the Main Thread with disk I/O.
    public func versionSummary(for skill: Skill) -> SkillVersionSummary {
        _ = versionRevision
        if let cached = cachedVersionSummaries[skill.slug.lowercased()] {
            return cached
        }
        return SkillVersionSummary(
            slug: skill.slug,
            state: .clean,
            currentVersion: nil,
            latestVersion: nil,
            declaredVersion: skill.declaredVersion,
            workingHash: "",
            history: [],
            provenance: SkillProvenance(kind: .local)
        )
    }

    private func scheduleVersionSummaries(
        fingerprints: [String: DirectoryFingerprint]? = nil,
        ensureBaselines: Bool = false,
        changedSlugs: Set<String> = []
    ) {
        if let fingerprints {
            versionFingerprints = fingerprints
            generationOfVersionCatalog += 1
            needsFullVersionRefresh = true
        }
        needsVersionBaselines = needsVersionBaselines || ensureBaselines
        changedVersionSlugs.formUnion(changedSlugs)
        startVersionWorkIfNeeded()
    }

    private var canProcessVersionSummaries: Bool { canMutateLibrary && !isCheckingSkillsShUpdates }

    public var canEditSkillVersions: Bool { canMutateLibrary && !isCheckingSkillsShUpdates }

    private func pauseVersionWorkForLibraryWrite() async {
        versionWorker?.cancel()
        await versionTask?.value
    }

    private func startVersionWorkIfNeeded() {
        guard versionTask == nil, canProcessVersionSummaries,
              needsFullVersionRefresh || !changedVersionSlugs.isEmpty else { return }
        versionTask = Task {
            while canProcessVersionSummaries && (needsFullVersionRefresh || !changedVersionSlugs.isEmpty) {
                let full = needsFullVersionRefresh
                let baseline = needsVersionBaselines
                let generation = generationOfVersionCatalog
                let skills = full ? scanResult.skills : scanResult.skills.filter { changedVersionSlugs.contains($0.slug.lowercased()) }
                let fingerprints = versionFingerprints
                needsFullVersionRefresh = false
                needsVersionBaselines = false
                changedVersionSlugs.removeAll()

                let worker = Task.detached(priority: .utility) { [versionStore] () -> [String: SkillVersionSummary]? in
                    if baseline { versionStore.ensureBaselines(for: skills) }
                    guard !Task.isCancelled else { return nil }
                    let summaries = versionStore.allStatuses(for: skills, fingerprintsByRealPath: fingerprints)
                    return Task.isCancelled ? nil : summaries
                }
                versionWorker = worker
                let summaries = await worker.value
                versionWorker = nil
                guard let summaries else {
                    needsFullVersionRefresh = true
                    needsVersionBaselines = needsVersionBaselines || baseline
                    continue
                }
                if generation == generationOfVersionCatalog {
                    if full {
                        cachedVersionSummaries = summaries
                    } else {
                        cachedVersionSummaries.merge(summaries) { _, updated in updated }
                    }
                    versionRevision += 1
                    rebuildFilteredContent()
                }
            }
            versionTask = nil
            if !hasCheckedSkillsShOnStartup && canProcessVersionSummaries {
                hasCheckedSkillsShOnStartup = true
                await checkSkillsShUpdates(silent: true)
            }
            if !hasStartedGitHubBackgroundScan && canProcessVersionSummaries && NSClassFromString("XCTestCase") == nil {
                hasStartedGitHubBackgroundScan = true
                startBackgroundGitHubMatchScan(force: false)
            }
        }
    }

    @discardableResult
    public func publishSkillVersion(_ skill: Skill, note: String?) async -> SkillVersionRecord? {
        await runLocalVersionAction(skill, verb: "Publish", progress: "Publishing…", success: "Published", symbol: "checkmark.seal.fill") { [versionStore] in
            try versionStore.publish(slug: skill.slug, skillDir: skill.realPath, note: note)
        }
    }

    @discardableResult
    public func restoreSkillVersion(_ skill: Skill, versionLabel: String) async -> SkillVersionRecord? {
        await runLocalVersionAction(skill, verb: "Restore", progress: "Restoring…", success: "Restored", symbol: "clock.arrow.circlepath") { [versionStore] in
            try versionStore.restore(slug: skill.slug, versionQuery: versionLabel, skillDir: skill.realPath)
        }
    }

    public func forkSkillsShSkill(_ skill: Skill, note: String? = nil) async {
        await runLocalVersionAction(skill, verb: "Fork", progress: "Creating fork…", success: "Forked as", symbol: "tuningfork") { [versionStore] in
            try versionStore.forkFromSkillsSh(slug: skill.slug, skillDir: skill.realPath, note: note)
        }
    }

    @discardableResult
    private func runLocalVersionAction(
        _ skill: Skill,
        verb: String,
        progress: String,
        success: String,
        symbol: String,
        work: @escaping @Sendable () throws -> SkillVersionRecord
    ) async -> SkillVersionRecord? {
        guard canEditSkillVersions else { return nil }
        versionOperationSlug = skill.slug
        versionOperationTitle = progress
        defer {
            versionOperationSlug = nil
            versionOperationTitle = nil
            startVersionWorkIfNeeded()
        }
        await pauseVersionWorkForLibraryWrite()
        watcher?.suppressNextEvents(for: 2.0)
        do {
            let (record, summary) = try await Task.detached(priority: .userInitiated) { [versionStore] in
                let record = try work()
                return (record, versionStore.status(for: skill.slug, skillDir: skill.realPath))
            }.value
            cachedVersionSummaries[skill.slug.lowercased()] = summary
            versionRevision += 1
            statusBanner = nil
            await refreshScan(reason: .mutation)
            onToast?(NotchToastPayload(title: "\(success) \(record.label)", subtitle: skill.name, symbol: symbol))
            return record
        } catch {
            statusBanner = error.localizedDescription
            onToast?(NotchToastPayload(
                title: "Could Not \(verb)",
                subtitle: error.localizedDescription,
                symbol: "exclamationmark.triangle.fill",
                isWarning: true
            ))
            return nil
        }
    }

    public func checkSkillsShUpdates(for slug: String? = nil, silent: Bool = false) async {
        guard canProcessVersionSummaries else { return }
        isCheckingSkillsShUpdates = true
        defer {
            isCheckingSkillsShUpdates = false
            startVersionWorkIfNeeded()
        }
        if !silent {
            let targetSourceLabel: String = {
                if let slug, let cached = cachedVersionSummaries[slug.lowercased()] {
                    return cached.provenance.displaySourceName
                }
                return "upstream"
            }()
            onToast?(NotchToastPayload(
                title: "Checking for Updates…",
                subtitle: slug.map { "Checking \($0) on \(targetSourceLabel)" } ?? "Checking skills.sh & GitHub repos",
                symbol: "arrow.triangle.2.circlepath",
                isLoading: true
            ))
        }
        await versionTask?.value
        let report = await skillsShClient.checkForUpdatesReport(slugs: slug.map { [$0] })
        let results = report.results
        if report.persistenceError == nil, !results.isEmpty {
            scheduleVersionSummaries(changedSlugs: Set(results.map { $0.slug.lowercased() }))
        }
        if slug == nil && vault.isSignedIn && !vault.externalProfileSkills.isEmpty {
            _ = await vault.checkExternalUpdates(applyPinned: false, silent: true)
        }

        guard !silent else { return }
        let updateCount = results.filter(\.updateAvailable).count
        let title: String
        let subtitle: String
        if let error = report.persistenceError {
            title = "Could Not Save Update Results"
            subtitle = error
        } else if report.failedSkillCount > 0 {
            title = results.isEmpty ? "Update Check Failed" : "\(updateCount) Updates Available"
            subtitle = "\(results.count) checked · \(report.failedSkillCount) failed · Try again"
        } else if results.isEmpty {
            title = "No Managed Skills to Check"
            subtitle = "Install from skills.sh or link a GitHub repo to check for updates."
        } else {
            title = updateCount > 0 ? "\(updateCount) Update\(updateCount == 1 ? "" : "s") Available" : "All Up to Date"
            subtitle = "Checked \(results.count) upstream skill\(results.count == 1 ? "" : "s")"
        }
        let failed = report.failedSkillCount > 0 || report.persistenceError != nil
        onToast?(NotchToastPayload(
            title: title,
            subtitle: subtitle,
            symbol: failed ? "exclamationmark.triangle.fill" : (updateCount > 0 ? "arrow.down.circle.fill" : "checkmark.circle.fill"),
            isWarning: failed
        ))
    }

    public func updateSkillsShSkill(_ skill: Skill) async {
        await replaceSkillFromUpstream(skill, reverting: false)
    }

    public func revertSkillsShSkill(_ skill: Skill) async {
        await replaceSkillFromUpstream(skill, reverting: true)
    }

    private func replaceSkillFromUpstream(_ skill: Skill, reverting: Bool) async {
        guard canEditSkillVersions else { return }
        isUpdatingSkillsShSlug = skill.slug
        defer {
            isUpdatingSkillsShSlug = nil
            startVersionWorkIfNeeded()
        }
        let sourceName = cachedVersionSummary(for: skill)?.provenance.displaySourceName ?? "upstream"
        let operationTitle = "\(reverting ? "Reverting" : "Updating") \(skill.name)…"
        onToast?(NotchToastPayload(
            title: operationTitle,
            subtitle: reverting ? "Restoring clean \(sourceName) copy" : "Pulling latest from \(sourceName)",
            symbol: "arrow.down.circle.fill",
            isLoading: true
        ))
        await pauseVersionWorkForLibraryWrite()
        watcher?.suppressNextEvents(for: 2.0)
        do {
            let summary = try await (reverting
                ? skillsShClient.revertToUpstream(slug: skill.slug, skillDir: skill.realPath)
                : skillsShClient.updateSkill(slug: skill.slug, skillDir: skill.realPath))
            cachedVersionSummaries[skill.slug.lowercased()] = summary
            versionRevision += 1
            onToast?(NotchToastPayload(title: operationTitle, subtitle: "Refreshing Library…", symbol: "arrow.down.circle.fill", isLoading: true))
            await refreshScan(reason: .mutation)
            onToast?(NotchToastPayload(
                title: "\(reverting ? "Reverted" : "Updated") \(skill.name)",
                subtitle: summary.statusBadgeText,
                symbol: "checkmark.circle.fill"
            ))
        } catch {
            onToast?(NotchToastPayload(
                title: reverting ? "Revert Failed" : "Update Failed",
                subtitle: error.localizedDescription,
                symbol: "exclamationmark.triangle.fill",
                isWarning: true
            ))
        }
    }

    struct UpstreamHistoryKey: Hashable {
        let slug: String
        let sourceRef: String?
        let skillPath: String?
    }

    private var upstreamHistoryCache: [UpstreamHistoryKey: (commits: [UpstreamCommitEntry], fetchedAt: ContinuousClock.Instant)] = [:]

    func upstreamHistoryKey(for skill: Skill, provenance: SkillProvenance) -> UpstreamHistoryKey {
        UpstreamHistoryKey(slug: skill.slug.lowercased(), sourceRef: provenance.sourceRef, skillPath: provenance.skillPath)
    }

    func cachedUpstreamHistory(for key: UpstreamHistoryKey) -> [UpstreamCommitEntry]? {
        upstreamHistoryCache[key]?.commits
    }

    func fetchSkillsShUpstreamHistory(for skill: Skill, key: UpstreamHistoryKey, force: Bool) async throws {
        if !force, let cached = upstreamHistoryCache[key],
           ContinuousClock.now - cached.fetchedAt < .seconds(120) { return }

        let commits = try await skillsShClient.fetchUpstreamHistory(for: skill.slug, limit: 8)
        try Task.checkCancellation()
        upstreamHistoryCache[key] = (commits, .now)
    }

    public func fetchSkillsShUpstreamDiff(for skill: Skill) async throws -> SkillDiffResult {
        try await skillsShClient.fetchUpstreamDiff(for: skill.slug, skillDir: skill.realPath)
    }

    // MARK: - GitHub Repo Detection & Linking

    public func gitHubSuggestion(for skill: Skill) -> GitHubRepoCandidate? {
        gitHubSuggestions[skill.slug.lowercased()]
    }

    public func isDetectingGitHubMatch(for skill: Skill) -> Bool {
        loadingGitHubMatchSlugs.contains(skill.slug.lowercased())
    }

    private func isEligibleForGitHubLinking(_ skill: Skill) -> Bool {
        guard skill.invalid != true else { return false }
        guard !GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: skill.realPath, storeKey: skill.store.key) else {
            return false
        }
        guard ShelfHierarchyAnalyzer.skillRepoInfo(for: skill, apps: scanResult.apps, home: store.userHome) == nil else {
            return false
        }
        return cachedVersionSummaries[skill.slug.lowercased()]?.isUpstreamTracked != true
    }

    private func eligibleUnlinkedSiblingSlugs(excluding slugKey: String) -> [String] {
        let bestBySlug = SkillVersionStore.bestSkillsBySlug(from: scanResult.skills)
        var slugs: [String] = []
        for (key, other) in bestBySlug {
            guard key != slugKey else { continue }
            guard isEligibleForGitHubLinking(other) else { continue }
            slugs.append(other.slug)
        }
        return slugs
    }

    public func detectGitHubMatch(for skill: Skill, force: Bool = false) async {
        let key = skill.slug.lowercased()
        guard !GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: skill.realPath, storeKey: skill.store.key),
              ShelfHierarchyAnalyzer.skillRepoInfo(for: skill, apps: scanResult.apps, home: store.userHome) == nil
        else {
            gitHubSuggestions.removeValue(forKey: key)
            return
        }
        let summary = cachedVersionSummary(for: skill) ?? versionSummary(for: skill)
        guard !summary.isUpstreamTracked else {
            gitHubSuggestions.removeValue(forKey: key)
            return
        }
        if !force && (checkedGitHubMatchSlugs.contains(key) || loadingGitHubMatchSlugs.contains(key)) {
            return
        }

        let variantDirs = variants(for: skill).map(\.realPath)
        let dismissed = Set(summary.provenance.dismissedSourceRefs ?? [])
        let otherUnlinkedSlugs = eligibleUnlinkedSiblingSlugs(excluding: key)

        loadingGitHubMatchSlugs.insert(key)
        defer { loadingGitHubMatchSlugs.remove(key) }

        let matcher = gitHubMatcher
        let slug = skill.slug
        let realPath = skill.realPath
        let workingHash = summary.workingHash
        let outcome = await Task.detached(priority: .utility) {
            await matcher.findBestMatchOutcome(
                slug: slug,
                skillDir: realPath,
                variantDirs: variantDirs,
                dismissedRepos: dismissed,
                otherUnlinkedSlugs: otherUnlinkedSlugs,
                includeGitHubRepoSearch: true
            )
        }.value

        guard !Task.isCancelled else { return }
        switch outcome {
        case .matched(let candidate):
            checkedGitHubMatchSlugs.insert(key)
            gitHubSuggestions[key] = candidate
            await Task.detached(priority: .utility) {
                var cache = matcher.loadMatchCache()
                cache[key] = GitHubSkillMatcher.MatchCacheEntry(
                    contentHash: workingHash,
                    checkedAt: Date(),
                    candidate: candidate
                )
                matcher.saveMatchCache(cache)
            }.value
        case .noMatch:
            checkedGitHubMatchSlugs.insert(key)
            gitHubSuggestions.removeValue(forKey: key)
        case .rateLimited:
            break
        }
    }

    public func linkSkillToGitHub(
        _ skill: Skill,
        candidate: GitHubRepoCandidate,
        includeSiblings: Bool = false
    ) async {
        guard canEditSkillVersions else { return }
        linkingGitHubSlug = skill.slug
        defer {
            linkingGitHubSlug = nil
            startVersionWorkIfNeeded()
        }
        await pauseVersionWorkForLibraryWrite()

        let storeRef = versionStore
        let matcher = gitHubMatcher
        var linkedSlugs: [String] = []

        do {
            let primarySummary = try storeRef.linkToGitHub(
                slug: skill.slug,
                repo: candidate.repo,
                skillPath: candidate.skillPath,
                treeHash: candidate.treeHash,
                exactMatch: candidate.exactMatch,
                skillDir: skill.realPath
            )
            let primaryKey = skill.slug.lowercased()
            cachedVersionSummaries[primaryKey] = primarySummary
            gitHubSuggestions.removeValue(forKey: primaryKey)
            linkedSlugs.append(skill.slug)

            if includeSiblings && !candidate.siblings.isEmpty {
                let bestBySlug = SkillVersionStore.bestSkillsBySlug(from: scanResult.skills)
                for sibling in candidate.siblings {
                    let sibKey = sibling.slug.lowercased()
                    guard let sibSkill = bestBySlug[sibKey],
                          isEligibleForGitHubLinking(sibSkill)
                    else { continue }
                    let sibExact = await matcher.isExactRemoteMatch(
                        repo: candidate.repo,
                        skillPath: sibling.skillPath,
                        skillDir: sibSkill.realPath
                    )
                    if let sibSummary = try? storeRef.linkToGitHub(
                        slug: sibSkill.slug,
                        repo: candidate.repo,
                        skillPath: sibling.skillPath,
                        treeHash: sibling.treeHash,
                        exactMatch: sibExact,
                        skillDir: sibSkill.realPath
                    ) {
                        cachedVersionSummaries[sibKey] = sibSummary
                        gitHubSuggestions.removeValue(forKey: sibKey)
                        linkedSlugs.append(sibSkill.slug)
                    }
                }
            }

            versionRevision += 1
            rebuildFilteredContent()
            let title = linkedSlugs.count > 1
                ? "Linked \(linkedSlugs.count) Skills to GitHub"
                : "Linked to \(candidate.repo)"
            let subtitle = linkedSlugs.count > 1
                ? "Tracking \(candidate.repo) for updates"
                : (primarySummary.state == .updateAvailable ? "Newer version available on GitHub" : "Up to date with GitHub")
            onToast?(NotchToastPayload(
                title: title,
                subtitle: subtitle,
                symbol: "checkmark.circle.fill"
            ))
        } catch {
            onToast?(NotchToastPayload(
                title: "Link Failed",
                subtitle: error.localizedDescription,
                symbol: "exclamationmark.triangle.fill",
                isWarning: true
            ))
        }
    }

    public func linkSkillToManualGitHub(_ skill: Skill, repoInput: String) async throws {
        guard canEditSkillVersions else {
            throw NSError(
                domain: "SkillShelf",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Library is currently updating. Please try again in a moment."]
            )
        }
        let key = skill.slug.lowercased()
        let otherUnlinkedSlugs = eligibleUnlinkedSiblingSlugs(excluding: key)
        let candidate = try await gitHubMatcher.resolveManualRepo(
            input: repoInput,
            slug: skill.slug,
            skillDir: skill.realPath,
            otherUnlinkedSlugs: otherUnlinkedSlugs
        )
        await linkSkillToGitHub(skill, candidate: candidate, includeSiblings: false)
    }

    public func dismissGitHubMatch(for skill: Skill, repo: String) {
        let key = skill.slug.lowercased()
        gitHubSuggestions.removeValue(forKey: key)
        checkedGitHubMatchSlugs.insert(key)
        try? versionStore.dismissGitHubSuggestion(slug: skill.slug, repo: repo)
        scheduleVersionSummaries(changedSlugs: [key])
    }

    public func unlinkSkillFromGitHub(_ skill: Skill) async {
        guard canEditSkillVersions else { return }
        await pauseVersionWorkForLibraryWrite()
        defer { startVersionWorkIfNeeded() }
        do {
            let summary = try versionStore.unlinkGitHub(slug: skill.slug, skillDir: skill.realPath)
            let key = skill.slug.lowercased()
            cachedVersionSummaries[key] = summary
            checkedGitHubMatchSlugs.insert(key)
            gitHubSuggestions.removeValue(forKey: key)
            versionRevision += 1
            rebuildFilteredContent()
            onToast?(NotchToastPayload(
                title: "Unlinked from GitHub",
                subtitle: "\(skill.name) is now tracked locally",
                symbol: "link.badge.minus"
            ))
        } catch {
            onToast?(NotchToastPayload(
                title: "Unlink Failed",
                subtitle: error.localizedDescription,
                symbol: "exclamationmark.triangle.fill",
                isWarning: true
            ))
        }
    }

    public func linkGitHubRepoBundle(_ bundle: GitHubRepoBundle) async {
        guard canEditSkillVersions else { return }
        linkingGitHubSlug = bundle.repo
        defer {
            linkingGitHubSlug = nil
            startVersionWorkIfNeeded()
        }
        await pauseVersionWorkForLibraryWrite()

        var linkedCount = 0
        for item in bundle.items {
            do {
                let summary = try versionStore.linkToGitHub(
                    slug: item.skill.slug,
                    repo: item.candidate.repo,
                    skillPath: item.candidate.skillPath,
                    treeHash: item.candidate.treeHash,
                    exactMatch: item.candidate.exactMatch,
                    skillDir: item.skill.realPath
                )
                let key = item.skill.slug.lowercased()
                cachedVersionSummaries[key] = summary
                gitHubSuggestions.removeValue(forKey: key)
                linkedCount += 1
            } catch {
                continue
            }
        }

        if linkedCount > 0 {
            versionRevision += 1
            rebuildFilteredContent()
            ensureValidSelection()
            onToast?(NotchToastPayload(
                title: linkedCount > 1 ? "Linked \(linkedCount) Skills to GitHub" : "Linked to \(bundle.repo)",
                subtitle: "Tracking \(bundle.repo) for updates",
                symbol: "checkmark.circle.fill"
            ))
        }
    }

    public func dismissGitHubRepoBundle(_ bundle: GitHubRepoBundle) {
        var changed = Set<String>()
        for item in bundle.items {
            let key = item.skill.slug.lowercased()
            gitHubSuggestions.removeValue(forKey: key)
            checkedGitHubMatchSlugs.insert(key)
            try? versionStore.dismissGitHubSuggestion(slug: item.skill.slug, repo: bundle.repo)
            changed.insert(key)
        }
        if !changed.isEmpty {
            scheduleVersionSummaries(changedSlugs: changed)
        }
        ensureValidSelection()
    }

    public func startBackgroundGitHubMatchScan(force: Bool = false) {
        gitHubScanTask?.cancel()
        gitHubScanTask = Task { [weak self] in
            guard let self else { return }
            await self.runBackgroundGitHubMatchScan(force: force)
        }
    }

    private func runBackgroundGitHubMatchScan(force: Bool) async {
        let matcher = gitHubMatcher
        let bestBySlug = SkillVersionStore.bestSkillsBySlug(from: scanResult.skills)
        let apps = scanResult.apps
        let home = store.userHome

        struct ScanTarget: Sendable {
            let slug: String
            let key: String
            let realPath: String
            let variantDirs: [String]
            let workingHash: String
            let dismissed: Set<String>
            var hasLocalMetadata: Bool = false
        }

        var rawTargets: [ScanTarget] = []
        for (key, skill) in bestBySlug {
            guard skill.invalid != true else { continue }
            guard !GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: skill.realPath, storeKey: skill.store.key) else {
                continue
            }
            // Skip SkillVault-managed skills (their GitHub repo is owned by SkillVault)
            if vault.skillCloudStatus(for: skill) != .localUnsynced { continue }
            // Skip project-scoped workspace skills (they belong to their own local project repo)
            if ShelfHierarchyAnalyzer.skillRepoInfo(for: skill, apps: apps, home: home) != nil { continue }
            let summary = cachedVersionSummaries[key]
            if summary?.isUpstreamTracked == true { continue }
            let dismissed = Set(summary?.provenance.dismissedSourceRefs ?? [])
            let variantDirs = variants(for: skill).map(\.realPath)
            let workingHash = summary?.workingHash ?? ""
            rawTargets.append(ScanTarget(
                slug: skill.slug,
                key: key,
                realPath: skill.realPath,
                variantDirs: variantDirs,
                workingHash: workingHash,
                dismissed: dismissed
            ))
        }
        guard !rawTargets.isEmpty else { return }

        // Classify local metadata (.git, Claude marketplace, plugin.json) and load cache off the main actor.
        let prepared = await Task.detached(priority: .utility) { () -> (targets: [ScanTarget], cache: [String: GitHubSkillMatcher.MatchCacheEntry]) in
            var classified = rawTargets.map { target -> ScanTarget in
                var copy = target
                copy.hasLocalMetadata = matcher.hasLocalSignals(
                    slug: target.slug,
                    skillDir: target.realPath,
                    variantDirs: target.variantDirs
                )
                return copy
            }
            // Tier 1: skills with local metadata (.git, Claude marketplace, plugin.json) — 0 search API calls!
            // Tier 2: user-installed top-level skills
            // Tier 3: deep plugin skills
            classified.sort { lhs, rhs in
                if lhs.hasLocalMetadata != rhs.hasLocalMetadata { return lhs.hasLocalMetadata }
                let lhsIsPlugin = lhs.realPath.contains("/plugins/")
                let rhsIsPlugin = rhs.realPath.contains("/plugins/")
                if lhsIsPlugin != rhsIsPlugin { return !lhsIsPlugin }
                return lhs.slug.localizedCaseInsensitiveCompare(rhs.slug) == .orderedAscending
            }
            return (classified, matcher.loadMatchCache())
        }.value

        guard !Task.isCancelled else { return }
        let targets = prepared.targets
        var cache = prepared.cache

        let now = Date()
        var pending: [ScanTarget] = []
        for target in targets {
            if !force, let cached = cache[target.key], cached.contentHash == target.workingHash {
                let ttl: TimeInterval = cached.candidate != nil ? (7 * 86_400) : 86_400
                if now.timeIntervalSince(cached.checkedAt) < ttl {
                    if let cand = cached.candidate,
                       !target.dismissed.contains(cand.repo.lowercased()) {
                        checkedGitHubMatchSlugs.insert(target.key)
                        gitHubSuggestions[target.key] = cand
                    }
                    continue
                }
            }
            pending.append(target)
        }

        guard !pending.isEmpty else { return }
        isScanningGitHubMatches = true
        defer { isScanningGitHubMatches = false }

        let allTargetSlugs = targets.map(\.slug)
        let targetByKey = Dictionary(uniqueKeysWithValues: targets.map { ($0.key, $0) })
        var resolvedKeys = Set<String>()

        for target in pending {
            if Task.isCancelled { break }
            if resolvedKeys.contains(target.key) { continue }

            var outcome = await Task.detached(priority: .utility) {
                await matcher.findBestMatchOutcome(
                    slug: target.slug,
                    skillDir: target.realPath,
                    variantDirs: target.variantDirs,
                    dismissedRepos: target.dismissed,
                    otherUnlinkedSlugs: allTargetSlugs,
                    includeGitHubRepoSearch: false
                )
            }.value

            guard !Task.isCancelled else { break }
            if outcome == .rateLimited {
                // Brief backoff + single retry before stopping remote lookups cleanly.
                try? await Task.sleep(for: .seconds(2))
                if Task.isCancelled { break }
                outcome = await Task.detached(priority: .utility) {
                    await matcher.findBestMatchOutcome(
                        slug: target.slug,
                        skillDir: target.realPath,
                        variantDirs: target.variantDirs,
                        dismissedRepos: target.dismissed,
                        otherUnlinkedSlugs: allTargetSlugs,
                        includeGitHubRepoSearch: false
                    )
                }.value
                if outcome == .rateLimited {
                    break
                }
            }
            let candidate: GitHubRepoCandidate? = {
                if case .matched(let hit) = outcome { return hit }
                return nil
            }()
            resolvedKeys.insert(target.key)
            cache[target.key] = GitHubSkillMatcher.MatchCacheEntry(
                contentHash: target.workingHash,
                checkedAt: Date(),
                candidate: candidate
            )
            if let candidate {
                checkedGitHubMatchSlugs.insert(target.key)
                gitHubSuggestions[target.key] = candidate

                // Fan out to sibling skills from the same already-cached GitHub tree (0 extra search calls!)
                for sib in candidate.siblings {
                    let sibKey = sib.slug.lowercased()
                    guard !resolvedKeys.contains(sibKey),
                          let sibTarget = targetByKey[sibKey],
                          !sibTarget.dismissed.contains(candidate.repo.lowercased())
                    else { continue }

                    let sibCandidate = await Task.detached(priority: .utility) {
                        await matcher.verifyCandidate(
                            repo: candidate.repo,
                            skillPath: sib.skillPath,
                            treeHash: sib.treeHash,
                            slug: sibTarget.slug,
                            skillDir: sibTarget.realPath,
                            method: candidate.method
                        )
                    }.value
                    if let sibCandidate {
                        resolvedKeys.insert(sibKey)
                        checkedGitHubMatchSlugs.insert(sibKey)
                        gitHubSuggestions[sibKey] = sibCandidate
                        cache[sibKey] = GitHubSkillMatcher.MatchCacheEntry(
                            contentHash: sibTarget.workingHash,
                            checkedAt: Date(),
                            candidate: sibCandidate
                        )
                    }
                }
            }

            // Persist progressively and pace politely to stay well below skills.sh/GitHub rate limits
            let cacheSnapshot = cache
            await Task.detached(priority: .utility) {
                matcher.saveMatchCache(cacheSnapshot)
            }.value
            try? await Task.sleep(for: .milliseconds(240))
        }
    }

    public func openSkillemetryEvaluation(for skill: Skill) {
        let encoded = skill.slug.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? skill.slug
        let summary = versionSummary(for: skill)
        let versionQuery: String
        if let cur = summary.currentVersion, !summary.hasUnpublishedChanges {
            versionQuery = "&version=\(cur.label)"
        } else {
            versionQuery = ""
        }
        if let url = URL(string: "http://localhost:7545/?importSkill=\(encoded)\(versionQuery)") {
            NSWorkspace.shared.open(url)
        }
    }

    public func openSkillemetryHub() {
        if let url = URL(string: "http://localhost:7545/") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - skills.sh Marketplace Discover

    public static let discoverTopics: [(label: String, query: String?)] = [
        ("Popular", nil),
        ("Design", "design"),
        ("React", "react"),
        ("Swift", "swift"),
        ("Next.js", "nextjs"),
        ("Testing", "test"),
        ("Browser", "browser"),
        ("PDF & Docs", "pdf"),
        ("Agents", "agent"),
        ("Security", "security"),
        ("Database", "sql")
    ]

    public var selectedDiscoverSkill: SkillsShCatalogSkill? {
        if let id = selectedDiscoverSkillId,
           let match = discoverResults.first(where: { $0.id == id }) {
            return match
        }
        return discoverResults.first
    }

    private static let discoverHarnessesDefaultsKey = "skillshelf.discover.selectedLinkHarnesses"

    public var localInstallableHarnesses: [DetectedApp] {
        scanResult.apps
            .filter { $0.exists && $0.deliveryKind == .localDir && !HarnessCatalog.cloudExportHarnessKeys.contains($0.key) }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    public var discoverLinkableHarnesses: [DetectedApp] {
        localInstallableHarnesses.filter { !HarnessCatalog.nativeSharedAgentsApps.contains($0.key) }
    }

    public var discoverAutoHarnesses: [DetectedApp] {
        localInstallableHarnesses.filter { HarnessCatalog.nativeSharedAgentsApps.contains($0.key) }
    }

    public var discoverTotalEnabledHarnessCount: Int {
        let linkableKeys = Set(discoverLinkableHarnesses.map(\.key))
        let selectedLinkCount = discoverSelectedHarnesses.intersection(linkableKeys).count
        return discoverAutoHarnesses.count + selectedLinkCount
    }

    public func isCatalogSkillInstalled(_ skill: SkillsShCatalogSkill) -> Bool {
        installedSkillForCatalog(skill) != nil
    }

    public func installedSkillForCatalog(_ skill: SkillsShCatalogSkill) -> Skill? {
        let key = skill.skillId.lowercased()
        guard let matches = scanCaches.variantsBySlug[key], !matches.isEmpty else { return nil }
        return matches.min { ShelfHierarchyAnalyzer.rankSkillCopy($0) < ShelfHierarchyAnalyzer.rankSkillCopy($1) }
    }

    public func ensureDiscoverLoaded() {
        initializeDiscoverHarnessesIfNeeded()
        if !didLoadInitialDiscover {
            didLoadInitialDiscover = true
            scheduleDiscoverSearch(query: discoverQuery, immediate: true)
        }
    }

    private func initializeDiscoverHarnessesIfNeeded() {
        guard !didInitDiscoverHarnesses else { return }
        let linkable = discoverLinkableHarnesses.map(\.key)
        guard !localInstallableHarnesses.isEmpty else { return }
        if let saved = UserDefaults.standard.stringArray(forKey: Self.discoverHarnessesDefaultsKey) {
            discoverSelectedHarnesses = Set(saved).intersection(Set(linkable))
        } else {
            discoverSelectedHarnesses = Set(linkable)
        }
        didInitDiscoverHarnesses = true
    }

    private func persistDiscoverHarnesses() {
        UserDefaults.standard.set(Array(discoverSelectedHarnesses).sorted(), forKey: Self.discoverHarnessesDefaultsKey)
    }

    public func updateDiscoverQuery(_ newQuery: String) {
        discoverQuery = newQuery
        let trimmed = newQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if let active = discoverActiveTopic, active.lowercased() != trimmed.lowercased() {
            discoverActiveTopic = nil
        }
        scheduleDiscoverSearch(query: newQuery, immediate: trimmed.isEmpty)
    }

    public func selectDiscoverTopic(_ query: String?) {
        discoverActiveTopic = query
        discoverQuery = query ?? ""
        scheduleDiscoverSearch(query: discoverQuery, immediate: true)
    }

    public func scheduleDiscoverSearch(query: String, immediate: Bool = false) {
        discoverSearchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = skillsShClient

        discoverSearchTask = Task { [weak self] in
            if !immediate {
                try? await Task.sleep(for: .milliseconds(240))
            }
            guard !Task.isCancelled, let self else { return }

            if trimmed.count == 1 {
                return
            }

            isSearchingDiscover = true
            discoverError = nil

            do {
                let response: SkillsShSearchResponse
                if trimmed.isEmpty {
                    response = try await client.fetchPopularCatalog(limit: 36)
                } else {
                    response = try await client.searchCatalog(query: trimmed, limit: 40)
                }
                guard !Task.isCancelled else { return }
                discoverResults = response.skills
                isSearchingDiscover = false

                if let current = selectedDiscoverSkillId,
                   response.skills.contains(where: { $0.id == current }) {
                    if let skill = response.skills.first(where: { $0.id == current }) {
                        loadDiscoverPreviewIfNeeded(for: skill)
                    }
                } else if let first = response.skills.first {
                    selectedDiscoverSkillId = first.id
                    loadDiscoverPreviewIfNeeded(for: first)
                } else {
                    selectedDiscoverSkillId = nil
                }
            } catch {
                guard !Task.isCancelled else { return }
                isSearchingDiscover = false
                discoverError = error.localizedDescription
            }
        }
    }

    public func selectDiscoverSkill(_ skill: SkillsShCatalogSkill) {
        selectedDiscoverSkillId = skill.id
        loadDiscoverPreviewIfNeeded(for: skill)
    }

    public func loadDiscoverPreviewIfNeeded(for skill: SkillsShCatalogSkill, force: Bool = false) {
        if !force, discoverPreviews[skill.id] != nil {
            loadingDiscoverPreviewId = nil
            return
        }
        discoverPreviewTask?.cancel()
        loadingDiscoverPreviewId = skill.id
        discoverPreviewErrors[skill.id] = nil
        let client = skillsShClient

        discoverPreviewTask = Task { [weak self] in
            do {
                let preview = try await client.fetchCatalogSkillPreview(for: skill)
                guard !Task.isCancelled, let self else { return }
                discoverPreviews[skill.id] = preview
                if loadingDiscoverPreviewId == skill.id {
                    loadingDiscoverPreviewId = nil
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                discoverPreviewErrors[skill.id] = error.localizedDescription
                if loadingDiscoverPreviewId == skill.id {
                    loadingDiscoverPreviewId = nil
                }
            }
        }
    }

    public func toggleDiscoverHarness(_ harnessKey: String) {
        initializeDiscoverHarnessesIfNeeded()
        if discoverSelectedHarnesses.contains(harnessKey) {
            discoverSelectedHarnesses.remove(harnessKey)
        } else {
            discoverSelectedHarnesses.insert(harnessKey)
        }
        persistDiscoverHarnesses()
    }

    public func setAllDiscoverLinkHarnesses(_ enabled: Bool) {
        initializeDiscoverHarnessesIfNeeded()
        if enabled {
            discoverSelectedHarnesses = Set(discoverLinkableHarnesses.map(\.key))
        } else {
            discoverSelectedHarnesses.removeAll()
        }
        persistDiscoverHarnesses()
    }

    public func installDiscoverSkill(_ skill: SkillsShCatalogSkill) async {
        guard !installingDiscoverSkillIds.contains(skill.id) else { return }
        initializeDiscoverHarnessesIfNeeded()
        installingDiscoverSkillIds.insert(skill.id)
        defer { installingDiscoverSkillIds.remove(skill.id) }

        onToast?(NotchToastPayload(
            title: "Installing \(skill.name)…",
            subtitle: "Downloading from \(skill.source)",
            symbol: "arrow.down.circle.fill",
            isLoading: true
        ))

        await pauseVersionWorkForLibraryWrite()
        watcher?.suppressNextEvents(for: 2.5)

        let preview = discoverPreviews[skill.id]
        let harnesses = Array(discoverSelectedHarnesses)
        let apps = scanResult.apps
        let client = skillsShClient

        do {
            let result = try await client.installCatalogSkill(
                skill,
                preview: preview,
                linkHarnesses: harnesses,
                scanApps: apps
            )
            cachedVersionSummaries[result.slug.lowercased()] = result.versionSummary
            versionRevision += 1
            onToast?(NotchToastPayload(
                title: "Installing \(skill.name)…",
                subtitle: "Refreshing Library…",
                symbol: "arrow.down.circle.fill",
                isLoading: true
            ))
            await refreshScan(reason: .mutation)
            recordActivity(MenuActivityItem(
                kind: .newSkill,
                title: "Installed \(skill.name)",
                subtitle: "skills.sh · \(skill.source)"
            ))
            onToast?(NotchToastPayload(
                title: "Installed \(skill.name)",
                subtitle: "skills.sh · \(skill.source)",
                symbol: "checkmark.circle.fill"
            ))
        } catch {
            onToast?(NotchToastPayload(
                title: "Install Failed",
                subtitle: error.localizedDescription,
                symbol: "exclamationmark.triangle.fill",
                isWarning: true
            ))
        }
    }

    public func openInstalledCatalogSkill(_ skill: SkillsShCatalogSkill) {
        guard let installed = installedSkillForCatalog(skill) else { return }
        sidebarSelection = .all
        selectedSkillId = installed.id
        if browserLayoutMode == .cards {
            isInspectorPresented = true
        }
    }
}
