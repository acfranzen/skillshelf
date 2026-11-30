import Foundation
import AppKit
import Observation
import ServiceManagement
import SkillShelfCore

public enum SidebarSelection: Hashable {
    case all
    case attention
    case set(String)
    case app(String, subStoreKey: String? = nil)
    case repo(String, harnessKey: String? = nil)
    case store(String)
}

public enum SkillSortOrder: String, CaseIterable, Identifiable {
    case nameAsc = "Name (A–Z)"
    case nameDesc = "Name (Z–A)"
    case updated = "Recently Updated"
    case oldest = "Oldest Updated"
    case activeFirst = "Active First"
    case mostHarnesses = "Most Harnesses"

    public var id: String { rawValue }
}

public enum BrowserLayoutMode: String, CaseIterable, Identifiable {
    case cards = "Cards"
    case list = "List"
    case matrix = "Matrix"

    public var id: String { rawValue }
}

public struct NotchToastPayload: Equatable, Sendable {
    public var title: String
    public var subtitle: String
    public var symbol: String
    public var isWarning: Bool

    public init(title: String, subtitle: String, symbol: String, isWarning: Bool = false) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.isWarning = isWarning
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
    public var id: String { "\(diff.fileA)->\(diff.fileB)" }
    public var skillName: String
    public var slug: String
    public var appKeyA: String
    public var appLabelA: String
    public var pathA: String
    public var appKeyB: String
    public var appLabelB: String
    public var pathB: String
    public var allDuplicatePaths: [String]
    public var diff: SkillDiffResult
}

@MainActor
@Observable
public final class AppModel {
    public let store: ShelfStore
    public let scanner: SkillScanner
    public let triage: SkillTriage
    public let syncEngine: ShelfSyncEngine
    public let versionStore: SkillVersionStore
    public let skillsShClient: SkillsShClient

    public private(set) var isCheckingSkillsShUpdates = false
    public private(set) var versionOperationSlug: String?
    public private(set) var versionOperationTitle: String?
    public private(set) var isUpdatingSkillsShSlug: String?

    private var cachedVersionSummaries: [String: SkillVersionSummary] = [:]
    @ObservationIgnored private var versionTask: Task<Void, Never>?
    @ObservationIgnored private var versionGeneration = 0
    @ObservationIgnored private var needsVersionRefresh = false
    @ObservationIgnored private var hasCheckedSkillsShOnStartup = false

    public var scanResult: ScanResult = .empty
    public var state: ShelfStateFile = ShelfStateFile()
    public var issues: [SkillIssue] = []

    public var isScanning: Bool = false
    public var isSyncing: Bool = false
    public var lastScanDurationMs: Int = 0
    public var statusBanner: String?
    public var lastSyncSummary: String?

    // Native NavigationSplitView selection state
    public var sidebarSelection: SidebarSelection = .all {
        didSet {
            if sidebarSelection != oldValue {
                rebuildFilteredContent()
                ensureValidSelection()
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
    public var sortOrder: SkillSortOrder = .nameAsc {
        didSet {
            if sortOrder != oldValue {
                rebuildFilteredContent()
            }
        }
    }

    // Precomputed scan & filter caches for O(1) view rendering
    public private(set) var uniqueSkillCount: Int = 0
    public private(set) var detectedRepos: [DetectedRepo] = []
    public private(set) var hierarchicalStores: [HierarchicalStoreNode] = []
    public private(set) var primaryHarnesses: [DetectedApp] = []
    private var cachedAppStoreBreakdowns: [String: [AppStoreBreakdownNode]] = [:]
    public private(set) var deduplicatedSkillsBySlug: [(skill: Skill, locationCount: Int)] = []
    public private(set) var filteredRawSkills: [Skill] = []
    public private(set) var groupedBrowserContent: (packs: [ShelfPack], standalone: [CollapsedSkillItem]) = ([], [])
    public private(set) var flatCollapsedSkills: [CollapsedSkillItem] = []
    private var cachedCardSummaries: [String: String] = [:]
    private var cachedVariantsBySlug: [String: [Skill]] = [:]

    // Multi-Select Skill Set Batch Mode
    public var isSelectingSkills: Bool = false
    public var selectedSkillSlugs: Set<String> = []

    // Provenance Promotion Cache
    public var promotedRepoSlugs: Set<String> = []

    // Sheets & Dialogs
    public var activeDiffContext: DiffInspectorContext?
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
            }
        }
    }
    public var menuSelectedIndex: Int = 0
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

    public var launcherQuery: String = ""
    public var launcherSelectedIndex: Int = 0

    // Launch at Login
    public var launchAtLogin: Bool = false

    // Coordinator hooks
    public var onToast: ((NotchToastPayload) -> Void)?
    public var onSystemNotification: ((SystemNotificationPayload) -> Void)?
    public var onMenuLayoutChanged: (() -> Void)?
    public var onStatusBadgeChanged: ((Int, Int) -> Void)?
    public var onOpenLibraryRequested: (() -> Void)?

    private var watcher: FSEventsWatcher?

    public init(store: ShelfStore = ShelfStore()) {
        self.store = store
        self.scanner = SkillScanner(store: store)
        self.triage = SkillTriage(store: store)
        self.syncEngine = ShelfSyncEngine(store: store)
        self.versionStore = SkillVersionStore(store: store)
        self.skillsShClient = SkillsShClient(store: store)

        self.state = store.loadState()
        if let cached = store.loadCachedScan() {
            self.scanResult = cached
            self.issues = triage.detectIssues(in: cached, state: self.state)
            rebuildScanCaches()
            self.selectedSkillId = cached.skills.first?.id
            self.selectedIssueId = self.issues.first?.id
        }
        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)
    }

    public func start(launchArguments: [String] = CommandLine.arguments) {
        setupWatcher()
        Task {
            await refreshScan(reason: .startup)
            applyLaunchArguments(launchArguments)
            if !hasCheckedSkillsShOnStartup {
                hasCheckedSkillsShOnStartup = true
                await versionTask?.value
                await checkSkillsShUpdates(silent: true)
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
            } else if value == "matrix" {
                browserLayoutMode = .matrix
            }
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
        let prevIssueIds = Set(issues.map(\.id))
        let prevSlugs = Set(scanResult.skills.map { $0.slug.lowercased() })

        var autoSyncLinkedCount: Int?
        if !isWritingSkillVersion, !isSyncing,
           state.syncSettings?.autoSyncWatcher == true, !(state.skillSets ?? []).isEmpty {
            isSyncing = true
            watcher?.suppressNextEvents(for: 2.0)
            if let outcome = try? await syncEngine.runSync() {
                applyScan(outcome.result, state: outcome.state)
                lastSyncSummary = ShelfSyncEngine.formatSyncSummary(outcome.report)
                autoSyncLinkedCount = outcome.report.linkedEntries.count
            } else {
                await refreshScan(reason: .fsEvents)
            }
            isSyncing = false
            startVersionWorkIfNeeded()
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

    public func refreshScan(reason: ScanReason = .manual) async {
        guard !isScanning else { return }
        isScanning = true
        let start = ContinuousClock.now
        let freshState = store.loadState()
        let result = await scanner.scanMachineSkills(customWatchRoots: freshState.customWatchFolders)
        let elapsed = ContinuousClock.now - start
        let ms = Int(Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0) + Int(elapsed.components.seconds * 1000)
        lastScanDurationMs = max(ms, 1)
        isScanning = false

        applyScan(result, state: freshState)
        watcher?.watch(paths: result.watchedFolders, home: store.userHome)

        if reason == .manual {
            onToast?(
                NotchToastPayload(
                    title: "Scanned \(uniqueSkillCount) Skills",
                    subtitle: "\(result.summary.totalApps) harnesses in \(lastScanDurationMs)ms",
                    symbol: "bolt.horizontal.circle.fill"
                )
            )
        }
    }

    private func applyScan(_ result: ScanResult, state: ShelfStateFile) {
        self.state = state
        self.scanResult = result
        self.issues = triage.detectIssues(in: result, state: state)
        rebuildScanCaches()
        ensureValidSelection()
        onStatusBadgeChanged?(uniqueSkillCount, issues.count)
        scheduleVersionSummaries()
    }

    private func rebuildScanCaches() {
        self.uniqueSkillCount = ShelfHierarchyAnalyzer.uniqueSkillCount(in: scanResult.skills)
        self.detectedRepos = ShelfHierarchyAnalyzer.detectRepos(in: scanResult, home: store.userHome)
        self.hierarchicalStores = ShelfHierarchyAnalyzer.computeHierarchicalStores(from: scanResult)

        let priority = [
            "claude", "codex", "cursor", "gemini", "claude-desktop",
            "grok", "grok-bot", "claude-duet", "dot", "muse",
            "copilot", "windsurf", "openclaw", "kiro", "hermes", "opencode", "continue", "aider"
        ]
        self.primaryHarnesses = scanResult.apps.sorted { a, b in
            let ia = priority.firstIndex(of: a.key) ?? 99
            let ib = priority.firstIndex(of: b.key) ?? 99
            if ia != ib { return ia < ib }
            return a.label < b.label
        }

        var breakdowns: [String: [AppStoreBreakdownNode]] = [:]
        for app in scanResult.apps {
            breakdowns[app.key] = ShelfHierarchyAnalyzer.computeAppStoreBreakdown(appKey: app.key, scanResult: scanResult)
        }
        self.cachedAppStoreBreakdowns = breakdowns

        var map: [String: [Skill]] = [:]
        var summaries: [String: String] = [:]
        for sk in scanResult.skills {
            map[sk.slug.lowercased(), default: []].append(sk)
            summaries[sk.id] = Self.makeConciseSummary(sk.description)
        }
        self.cachedCardSummaries = summaries

        var sortedVariantsBySlug: [String: [Skill]] = [:]
        sortedVariantsBySlug.reserveCapacity(map.count)
        self.deduplicatedSkillsBySlug = map.compactMap { slugKey, group -> (Skill, Int)? in
            let sorted = group.sorted { a, b in
                let ra = ShelfHierarchyAnalyzer.rankSkillCopy(a)
                let rb = ShelfHierarchyAnalyzer.rankSkillCopy(b)
                if ra != rb { return ra < rb }
                return a.updatedAt > b.updatedAt
            }
            sortedVariantsBySlug[slugKey] = sorted
            guard let winner = sorted.first else { return nil }
            return (winner, sorted.count)
        }.sorted { $0.0.name.localizedStandardCompare($1.0.name) == .orderedAscending }
        self.cachedVariantsBySlug = sortedVariantsBySlug

        rebuildFilteredContent()
    }

    private func rebuildFilteredContent() {
        let raw = computeFilteredRawSkills()
        self.filteredRawSkills = raw

        let collapsedAll = sortCollapsed(
            ShelfHierarchyAnalyzer.collapseStandaloneSkills(
                raw,
                apps: scanResult.apps,
                home: store.userHome
            )
        )
        self.flatCollapsedSkills = collapsedAll

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            self.groupedBrowserContent = ([], collapsedAll)
        } else {
            let grouped = HarnessCatalog.groupSkillsIntoPacks(raw)
            let standalone = sortCollapsed(
                ShelfHierarchyAnalyzer.collapseStandaloneSkills(
                    grouped.standalone,
                    apps: scanResult.apps,
                    home: store.userHome
                )
            )
            self.groupedBrowserContent = (grouped.packs, standalone)
        }
    }

    public func cardSummary(for skill: Skill) -> String {
        if let cached = cachedCardSummaries[skill.id] {
            return cached
        }
        return Self.makeConciseSummary(skill.description)
    }

    private static func makeConciseSummary(_ raw: String) -> String {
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
            if selectedIssueId == nil || !issues.contains(where: { $0.id == selectedIssueId }) {
                selectedIssueId = issues.first?.id
            }
        } else {
            let visible = flatCollapsedSkills.map(\.skill)
            if let currentId = selectedSkillId, scanResult.skills.contains(where: { $0.id == currentId }) {
                return
            }
            selectedSkillId = visible.first?.id ?? scanResult.skills.first?.id
        }
    }

    // MARK: - Derived Views & Breakdowns

    public var selectedSkill: Skill? {
        if let id = selectedSkillId, let exact = scanResult.skills.first(where: { $0.id == id }) {
            return exact
        }
        return flatCollapsedSkills.first?.skill ?? scanResult.skills.first
    }

    public var selectedIssue: SkillIssue? {
        if let id = selectedIssueId, let exact = issues.first(where: { $0.id == id }) {
            return exact
        }
        return issues.first
    }

    public func appStoreBreakdown(for appKey: String) -> [AppStoreBreakdownNode] {
        cachedAppStoreBreakdowns[appKey] ?? []
    }

    public var activeSkillSet: SkillSet? {
        if case .set(let setId) = sidebarSelection {
            return (state.skillSets ?? []).first { $0.id == setId }
        }
        return nil
    }

    public var rescanActionTitle: String {
        "Rescan"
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

    private func computeFilteredRawSkills() -> [Skill] {
        var list = scanResult.skills
        let repos = detectedRepos

        switch sidebarSelection {
        case .attention:
            list = list.filter(\.hasAttention)

        case .set(let setId):
            if let set = (state.skillSets ?? []).first(where: { $0.id == setId }) {
                let slugs = Set(set.skillSlugs)
                list = list.filter { slugs.contains($0.slug) }
            }

        case .app(let appKey, let subStoreKey):
            list = list.filter { sk in sk.apps.contains { $0.app == appKey } }
            if let sub = subStoreKey {
                list = filterBySubStore(list, subStoreKey: sub)
            }

        case .repo(let repoId, let harnessKey):
            if let matchedRepo = repos.first(where: { $0.id == repoId || $0.key == repoId }) {
                list = list.filter { sk in
                    let info = ShelfHierarchyAnalyzer.skillRepoInfo(for: sk, apps: scanResult.apps, home: store.userHome)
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

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter { sk in
                sk.name.lowercased().contains(q) ||
                sk.slug.lowercased().contains(q) ||
                sk.description.lowercased().contains(q) ||
                sk.store.label.lowercased().contains(q) ||
                sk.apps.contains { $0.app.lowercased().contains(q) }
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

    private func sortCollapsed(_ items: [CollapsedSkillItem]) -> [CollapsedSkillItem] {
        items.sorted { a, b in
            switch sortOrder {
            case .nameAsc:
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedAscending
            case .nameDesc:
                return a.skill.name.localizedStandardCompare(b.skill.name) == .orderedDescending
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

        case .app(let appKey, let subStoreKey):
            let appLabel = HarnessCatalog.appLabel(for: appKey)
            let count = flatCollapsedSkills.count
            if let sub = subStoreKey {
                let subLabel = sub == "shared" ? "skills.sh" : (scanResult.stores.first { $0.key == sub }?.label ?? sub)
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
                return ("skills.sh", "~/.agents/skills")
            }
            let node = hierarchicalStores.first { $0.key == storeKey }
            return (node?.label ?? storeKey, node?.path ?? "")

        case .attention:
            return ("Flagged", "\(issues.count) issue\(issues.count == 1 ? "" : "s")")

        case .all:
            return ("All Skills", "\(uniqueSkillCount) skills · \(scanResult.apps.count) harnesses")
        }
    }

    public func variants(for skill: Skill) -> [Skill] {
        let key = skill.slug.lowercased()
        if let cached = cachedVariantsBySlug[key] {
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

    public var menuFilteredSkills: [Skill] {
        let deduped = deduplicatedSkillsBySlug.map(\.skill)
        let q = menuSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(deduped.prefix(40)) }
        return deduped.filter {
            $0.name.lowercased().contains(q) ||
            $0.slug.lowercased().contains(q) ||
            $0.description.lowercased().contains(q) ||
            $0.store.label.lowercased().contains(q)
        }
    }

    public var launcherFilteredSkills: [(skill: Skill, locationCount: Int)] {
        let base = deduplicatedSkillsBySlug
        let q = launcherQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return Array(base.prefix(40)) }
        return base.filter { entry in
            let sk = entry.skill
            return sk.name.lowercased().contains(q) ||
                sk.description.lowercased().contains(q) ||
                sk.slug.lowercased().contains(q) ||
                sk.store.label.lowercased().contains(q) ||
                sk.apps.contains { $0.app.lowercased().contains(q) }
        }
    }

    // MARK: - Actions

    public func isSkillEnabled(_ skill: Skill, in appKey: String) -> Bool {
        skill.apps.contains { $0.app == appKey && $0.enabled && $0.kind != .broken }
    }

    public func requestToggleSkillApp(_ skill: Skill, appKey: String, requireConfirmationOnDisable: Bool = false) {
        let currentlyEnabled = isSkillEnabled(skill, in: appKey)
        if currentlyEnabled && requireConfirmationOnDisable {
            let appLabel = HarnessCatalog.appLabel(for: appKey)
            let targetPath = skill.apps.first(where: { $0.app == appKey })?.path ?? "~/.\(appKey)/skills/\(skill.slug)"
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

    public func executeToggleSkillApp(_ skill: Skill, appKey: String, enabled: Bool) {
        guard !isWritingSkillVersion else { return }
        watcher?.suppressNextEvents(for: 1.8)
        let res = store.toggleSkillApp(skillId: skill.id, app: appKey, enabled: enabled, scanResult: scanResult)
        if !res.success {
            let msg = res.error ?? "Could not update \(skill.name)."
            statusBanner = msg
            onToast?(NotchToastPayload(title: skill.name, subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return
        }
        statusBanner = nil
        Task {
            await refreshScan(reason: .mutation)
            onToast?(
                NotchToastPayload(
                    title: skill.name,
                    subtitle: "\(enabled ? "Enabled" : "Disabled") in \(HarnessCatalog.appLabel(for: appKey))",
                    symbol: enabled ? "checkmark.circle.fill" : "minus.circle.fill"
                )
            )
        }
    }

    public func requestToggleUniversalHarnesses(_ skill: Skill, enabled: Bool) {
        guard !isWritingSkillVersion else { return }
        let universalKeys = HarnessCatalog.nativeSharedAgentsApps
        let targetKeys = primaryHarnesses
            .map(\.key)
            .filter { universalKeys.contains($0) }
        guard !targetKeys.isEmpty else {
            let msg = "No universal harnesses installed."
            statusBanner = msg
            onToast?(NotchToastPayload(title: skill.name, subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return
        }
        watcher?.suppressNextEvents(for: 1.8)
        var succeeded = 0
        var lastError: String?
        for appKey in targetKeys {
            let res = store.toggleSkillApp(skillId: skill.id, app: appKey, enabled: enabled, scanResult: scanResult)
            if res.success {
                succeeded += 1
            } else {
                lastError = res.error ?? lastError
            }
        }
        if succeeded == 0, let err = lastError {
            statusBanner = err
            onToast?(NotchToastPayload(title: skill.name, subtitle: err, symbol: "exclamationmark.triangle.fill"))
            return
        }
        statusBanner = lastError
        Task {
            await refreshScan(reason: .mutation)
            onToast?(
                NotchToastPayload(
                    title: skill.name,
                    subtitle: "\(enabled ? "Enabled" : "Disabled") in Universal Harnesses",
                    symbol: enabled ? "checkmark.circle.fill" : "minus.circle.fill"
                )
            )
        }
    }

    public func requestToggleSkillMaster(_ skill: Skill, requireConfirmationOnDisable: Bool = false) {
        let anyOn = skill.apps.contains { $0.enabled && $0.kind != .broken }
        if anyOn && requireConfirmationOnDisable {
            let activeEntries = skill.apps.filter { $0.enabled && $0.kind != .broken }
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
        guard !isWritingSkillVersion else { return }
        watcher?.suppressNextEvents(for: 1.8)
        let res = store.toggleSkillMaster(skill: skill, enabled: enabled, scanResult: scanResult)
        if !res.success {
            let msg = res.error ?? "Could not update \(skill.name)."
            statusBanner = msg
            onToast?(NotchToastPayload(title: skill.name, subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return
        }
        Task {
            await refreshScan(reason: .mutation)
            onToast?(
                NotchToastPayload(
                    title: skill.name,
                    subtitle: enabled ? "Enabled" : "Disabled",
                    symbol: enabled ? "checkmark.circle.fill" : "minus.circle.fill"
                )
            )
        }
    }

    public func requestTogglePack(_ pack: ShelfPack) {
        let anyOn = pack.skills.contains { sk in sk.apps.contains { $0.enabled && $0.kind != .broken } }
        executeTogglePack(pack, enabled: !anyOn)
    }

    public func executeTogglePack(_ pack: ShelfPack, enabled: Bool) {
        guard !isWritingSkillVersion else { return }
        watcher?.suppressNextEvents(for: 2.0)
        let res = store.togglePack(pack: pack, enabled: enabled, scanResult: scanResult)
        if !res.success {
            statusBanner = res.error
            return
        }
        Task {
            await refreshScan(reason: .mutation)
            onToast?(
                NotchToastPayload(
                    title: pack.label,
                    subtitle: enabled ? "Enabled" : "Disabled",
                    symbol: "shippingbox.fill"
                )
            )
        }
    }

    public func requestDeleteSkill(_ skill: Skill) {
        var ops: [ConfirmationOperationRow] = [
            ConfirmationOperationRow(
                label: skill.store.label,
                badge: "DELETE",
                path: PathUtils.toTilde(skill.realPath, home: store.userHome)
            )
        ]
        for entry in skill.apps {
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
        guard !isWritingSkillVersion else { return }
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        switch pending.kind {
        case .disableApp(let skill, let appKey):
            executeToggleSkillApp(skill, appKey: appKey, enabled: false)
        case .disableSkill(let skill):
            executeToggleSkillMaster(skill, enabled: false)
        case .disablePack(let pack):
            executeTogglePack(pack, enabled: false)
        case .deleteSkill(let skill):
            watcher?.suppressNextEvents(for: 2.0)
            let res = triage.deleteSkillFromDisk(skillId: skill.id, realPath: skill.realPath, appPaths: skill.apps.map(\.path))
            if !res.success {
                statusBanner = res.error
                return
            }
            if selectedSkillId == skill.id { selectedSkillId = nil }
            Task {
                await refreshScan(reason: .mutation)
                onToast?(NotchToastPayload(title: "Deleted Skill", subtitle: skill.name, symbol: "trash.fill", isWarning: true))
            }
        }
    }

    public func syncNow(setId: String? = nil) {
        let effectiveSetId = setId ?? activeSkillSet?.id
        if effectiveSetId == nil && (state.skillSets ?? []).isEmpty {
            editingSkillSet = nil
            initialSlugsForNewSet = Array(selectedSkillSlugs)
            onOpenLibraryRequested?()
            showingSkillSetSheet = true
            return
        }

        guard !isSyncing, !isWritingSkillVersion else { return }
        isSyncing = true
        watcher?.suppressNextEvents(for: 2.2)
        Task {
            defer {
                isSyncing = false
                startVersionWorkIfNeeded()
            }
            do {
                let outcome = try await syncEngine.runSync(options: SyncRunOptions(setId: effectiveSetId))
                let summary = ShelfSyncEngine.formatSyncSummary(outcome.report)
                lastSyncSummary = summary
                applyScan(outcome.result, state: outcome.state)
                recordActivity(
                    MenuActivityItem(
                        kind: .sync,
                        title: effectiveSetId != nil ? "Skill Set Synced" : "Skill Sets Synced",
                        subtitle: summary
                    )
                )
                onToast?(
                    NotchToastPayload(
                        title: effectiveSetId != nil ? "Skill Set Synced" : "Vault Synced",
                        subtitle: summary,
                        symbol: "checkmark.seal.fill"
                    )
                )
            } catch {
                statusBanner = error.localizedDescription
            }
        }
    }

    public func promoteToGlobal(_ skill: Skill) {
        guard !isWritingSkillVersion else { return }
        watcher?.suppressNextEvents(for: 2.0)
        let otherVariants = variants(for: skill).filter { $0.id != skill.id }
        let dupPaths = otherVariants.flatMap { v in [v.realPath] + v.apps.map(\.path) }
        let res = triage.consolidateToShared(slug: skill.slug, sourcePath: skill.realPath, duplicatePaths: dupPaths)
        if !res.success {
            statusBanner = res.error
            return
        }
        promotedRepoSlugs.insert(skill.slug.lowercased())
        Task {
            await refreshScan(reason: .mutation)
            onToast?(NotchToastPayload(title: "Promoted to Global", subtitle: "~/.agents/skills/\(skill.slug)", symbol: "globe"))
        }
    }

    public func repairIssue(_ issue: SkillIssue) -> Bool {
        guard !isWritingSkillVersion else { return false }
        guard let brokenLoc = issue.locations.first(where: { $0.kind == "broken" }) ?? issue.locations.first else {
            let msg = "No broken shortcut path found for \(issue.name)."
            statusBanner = msg
            onToast?(NotchToastPayload(title: issue.name, subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return false
        }
        watcher?.suppressNextEvents(for: 1.8)
        let res = triage.repairBrokenSymlink(brokenPath: brokenLoc.path)
        if !res.success {
            let msg = res.error ?? "Could not repair shortcut for \(issue.name)."
            statusBanner = msg
            onToast?(NotchToastPayload(title: issue.name, subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return false
        }
        statusBanner = nil
        Task {
            await refreshScan(reason: .mutation)
            onToast?(NotchToastPayload(title: "Repaired Shortcut", subtitle: issue.name, symbol: "checkmark.circle.fill"))
        }
        return true
    }

    public func removeBrokenIssue(_ issue: SkillIssue) -> Bool {
        guard !isWritingSkillVersion else { return false }
        let brokenLocs = issue.locations.filter { $0.kind == "broken" }
        let targets = brokenLocs.isEmpty ? Array(issue.locations.prefix(1)) : brokenLocs
        guard !targets.isEmpty else {
            let msg = "No broken shortcut path found for \(issue.name)."
            statusBanner = msg
            onToast?(NotchToastPayload(title: issue.name, subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return false
        }
        watcher?.suppressNextEvents(for: 1.8)
        var lastError: String?
        var removedAny = false
        for loc in targets {
            let res = triage.removeBrokenSkill(targetPath: loc.path)
            if res.success {
                removedAny = true
            } else {
                lastError = res.error ?? lastError
            }
        }
        if !removedAny {
            let msg = lastError ?? "Could not remove broken shortcut for \(issue.name)."
            statusBanner = msg
            onToast?(NotchToastPayload(title: issue.name, subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return false
        }
        statusBanner = lastError
        Task {
            await refreshScan(reason: .mutation)
            onToast?(NotchToastPayload(title: "Removed Broken Link", subtitle: issue.name, symbol: "trash.fill"))
        }
        return true
    }

    public func consolidateIssue(_ issue: SkillIssue, preferredSourcePath: String? = nil) -> Bool {
        guard !isWritingSkillVersion else { return false }
        let allPaths = issue.locations.map(\.path)
        let winnerPath = preferredSourcePath
            ?? issue.locations.first(where: { $0.app == "shared" })?.path
            ?? allPaths.first
            ?? ""
        guard !winnerPath.isEmpty else { return false }
        let duplicates = allPaths.filter { $0 != winnerPath }
        watcher?.suppressNextEvents(for: 2.0)
        let res = triage.consolidateToShared(slug: issue.slug, sourcePath: winnerPath, duplicatePaths: duplicates)
        if !res.success {
            statusBanner = res.error
            return false
        }
        Task { await refreshScan(reason: .mutation) }
        return true
    }

    public func linkDuplicateIssue(_ issue: SkillIssue) -> Bool {
        guard !isWritingSkillVersion else { return false }
        let allPaths = issue.locations.map(\.path)
        guard let first = allPaths.first else { return false }
        watcher?.suppressNextEvents(for: 2.0)
        let res = triage.linkToShared(slug: issue.slug, localPath: first, duplicatePaths: Array(allPaths.dropFirst()))
        if !res.success {
            statusBanner = res.error
            return false
        }
        Task { await refreshScan(reason: .mutation) }
        return true
    }

    public func dismissIssue(_ issue: SkillIssue) {
        triage.dismissIssue(issueId: issue.id)
        state = store.loadState()
        issues = triage.detectIssues(in: scanResult, state: state)
        ensureValidSelection()
        onStatusBadgeChanged?(uniqueSkillCount, issues.count)
    }

    public func resetDismissedIssues() {
        triage.resetDismissedIssues()
        state = store.loadState()
        issues = triage.detectIssues(in: scanResult, state: state)
        ensureValidSelection()
        onStatusBadgeChanged?(uniqueSkillCount, issues.count)
    }

    public func showDiff(for issue: SkillIssue) {
        guard issue.locations.count >= 2 else { return }
        let locA = issue.locations[0]
        let locB = issue.locations[1]
        let diff = triage.computeDiff(fileA: locA.path, fileB: locB.path)
        activeDiffContext = DiffInspectorContext(
            skillName: issue.name,
            slug: issue.slug,
            appKeyA: locA.app,
            appLabelA: locA.appLabel,
            pathA: locA.path,
            appKeyB: locB.app,
            appLabelB: locB.appLabel,
            pathB: locB.path,
            allDuplicatePaths: issue.locations.map(\.path),
            diff: diff
        )
    }

    public func showDiffBetweenVariants(_ a: Skill, _ b: Skill) {
        let pathA = PathUtils.toTilde(a.realPath, home: store.userHome)
        let pathB = PathUtils.toTilde(b.realPath, home: store.userHome)
        let diff = triage.computeDiff(fileA: pathA, fileB: pathB)
        let allPaths = variants(for: a).map { PathUtils.toTilde($0.realPath, home: store.userHome) }
        activeDiffContext = DiffInspectorContext(
            skillName: a.name,
            slug: a.slug,
            appKeyA: a.store.appKey ?? a.store.key,
            appLabelA: a.store.label,
            pathA: pathA,
            appKeyB: b.store.appKey ?? b.store.key,
            appLabelB: b.store.label,
            pathB: pathB,
            allDuplicatePaths: allPaths,
            diff: diff
        )
    }

    public var notificationsEnabled: Bool {
        state.syncSettings?.notificationsEnabled ?? true
    }

    public func setNotificationsEnabled(_ enabled: Bool) {
        _ = try? syncEngine.updateSyncSettings(notificationsEnabled: enabled)
        state = store.loadState()
    }

    public var menuQuickLookSkill: Skill? {
        guard let qid = menuQuickLookSkillId else { return nil }
        if let exact = scanResult.skills.first(where: { $0.id == qid }) {
            return exact
        }
        return deduplicatedSkillsBySlug.first(where: { $0.skill.id == qid })?.skill
    }

    public func openMenuQuickLook(forSlug slug: String) {
        let lower = slug.lowercased()
        if let match = deduplicatedSkillsBySlug.first(where: { $0.skill.slug.lowercased() == lower })?.skill
            ?? scanResult.skills.first(where: { $0.slug.lowercased() == lower }) {
            menuSearchText = ""
            if let idx = menuFilteredSkills.firstIndex(where: { $0.id == match.id }) {
                menuSelectedIndex = idx
            }
            menuQuickLookSkillId = match.id
        }
    }

    public func setAutoSyncWatcher(_ enabled: Bool) {
        _ = try? syncEngine.updateSyncSettings(autoSyncWatcher: enabled)
        state = store.loadState()
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        } catch {
            statusBanner = "Launch at Login requires running from SkillShelf.app."
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    public func saveSkillSet(
        id: String?,
        name: String,
        description: String,
        skillSlugs: [String],
        targetHarnesses: [String],
        mode: SyncReconcileMode
    ) {
        do {
            let saved = try syncEngine.upsertSkillSet(
                id: id,
                name: name,
                description: description,
                skillSlugs: skillSlugs,
                targetHarnesses: targetHarnesses,
                mode: mode
            )
            state = saved.state
            isSelectingSkills = false
            selectedSkillSlugs.removeAll()
            sidebarSelection = .set(saved.set.id)
            syncNow(setId: saved.set.id)
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    public func deleteSkillSet(_ set: SkillSet) {
        _ = try? syncEngine.deleteSkillSet(idOrName: set.id)
        state = store.loadState()
        if case .set(let selectedId) = sidebarSelection, selectedId == set.id {
            sidebarSelection = .all
        }
    }

    public func addOrUpdateHarness(
        key: String,
        label: String,
        globalPath: String,
        deliveryKind: HarnessDeliveryKind,
        createFolder: Bool
    ) {
        do {
            watcher?.suppressNextEvents(for: 1.6)
            let saved = try store.upsertCustomHarness(
                key: key,
                label: label,
                globalPath: globalPath,
                deliveryKind: deliveryKind,
                createFolder: createFolder
            )
            Task {
                await refreshScan(reason: .mutation)
                sidebarSelection = .app(saved.key)
            }
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    public func removeCustomHarness(key: String) {
        do {
            try store.removeCustomHarness(key: key)
            state = store.loadState()
            if sidebarSelection == .app(key) {
                sidebarSelection = .all
            }
            Task { await refreshScan(reason: .mutation) }
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    public func addWatchFolder(_ folder: String) {
        do {
            try store.addWatchFolder(folder)
            state = store.loadState()
            Task { await refreshScan(reason: .mutation) }
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    public func removeWatchFolder(_ folder: String) {
        do {
            try store.removeWatchFolder(folder)
            state = store.loadState()
            Task { await refreshScan(reason: .mutation) }
        } catch {
            statusBanner = error.localizedDescription
        }
    }

    public func saveExportZipViaDialog(sourceZipTildePath: String, suggestedFilename: String) {
        let resolved = PathUtils.expandTilde(sourceZipTildePath, home: store.userHome)
        guard FileManager.default.fileExists(atPath: resolved) else {
            let msg = "Run Sync first to generate \(suggestedFilename)."
            statusBanner = msg
            onToast?(NotchToastPayload(title: "Export Not Ready", subtitle: msg, symbol: "exclamationmark.triangle.fill"))
            return
        }
        let sourceURL = URL(fileURLWithPath: resolved).standardizedFileURL
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = suggestedFilename
        savePanel.canCreateDirectories = true
        if savePanel.runModal() == .OK, let destURL = savePanel.url {
            do {
                if destURL.standardizedFileURL != sourceURL {
                    if FileManager.default.fileExists(atPath: destURL.path) {
                        try FileManager.default.removeItem(at: destURL)
                    }
                    try FileManager.default.copyItem(at: sourceURL, to: destURL)
                }
                onToast?(NotchToastPayload(title: "Saved Export Archive", subtitle: destURL.lastPathComponent, symbol: "arrow.down.circle.fill"))
            } catch {
                statusBanner = error.localizedDescription
                onToast?(NotchToastPayload(title: "Save Failed", subtitle: error.localizedDescription, symbol: "exclamationmark.triangle.fill"))
            }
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
        guard !isWritingSkillVersion else { return }
        let enabled = !isPackEnabled(pack, in: appKey)
        watcher?.suppressNextEvents(for: 2.0)
        var succeeded = 0
        var lastError: String?
        for skill in pack.skills {
            let res = store.toggleSkillApp(skillId: skill.id, app: appKey, enabled: enabled, scanResult: scanResult)
            if res.success {
                succeeded += 1
            } else {
                lastError = res.error ?? lastError
            }
        }
        if succeeded == 0, let err = lastError {
            statusBanner = err
            onToast?(NotchToastPayload(title: pack.label, subtitle: err, symbol: "exclamationmark.triangle.fill"))
            return
        }
        statusBanner = lastError
        Task {
            await refreshScan(reason: .mutation)
            onToast?(
                NotchToastPayload(
                    title: pack.label,
                    subtitle: "\(enabled ? "Enabled" : "Disabled") in \(HarnessCatalog.appLabel(for: appKey))",
                    symbol: enabled ? "checkmark.circle.fill" : "minus.circle.fill"
                )
            )
        }
    }

    public func prepareSkillZipURL(_ skill: Skill) -> URL? {
        guard let zipPath = try? syncEngine.exportSingleSkillZip(skill: skill) else { return nil }
        return URL(fileURLWithPath: zipPath)
    }

    public func saveSetInstallerViaDialog(_ set: SkillSet) {
        let resolvedPath: String?
        if let existing = set.exportScript {
            let candidate = PathUtils.expandTilde(existing, home: store.userHome)
            resolvedPath = FileManager.default.fileExists(atPath: candidate)
                ? candidate
                : (try? syncEngine.exportSlugsPackInstaller(
                    id: set.id,
                    label: set.name,
                    slugs: set.skillSlugs,
                    state: state,
                    scanResult: scanResult,
                    bucket: "sets"
                ))
        } else {
            resolvedPath = try? syncEngine.exportSlugsPackInstaller(
                id: set.id,
                label: set.name,
                slugs: set.skillSlugs,
                state: state,
                scanResult: scanResult,
                bucket: "sets"
            )
        }
        guard let path = resolvedPath else {
            statusBanner = "Could not build installer script for \(set.name)."
            return
        }
        saveInstallerViaDialog(URL(fileURLWithPath: path))
    }

    public func saveHarnessInstallerViaDialog(_ harnessKey: String) {
        let slugs = state.cloudTargetSkills?[harnessKey]
            ?? scanResult.skills
                .filter { sk in sk.apps.contains { $0.app == harnessKey && $0.enabled && $0.kind != .broken } }
                .map(\.slug)
        guard !slugs.isEmpty,
              let path = try? syncEngine.exportSlugsPackInstaller(
                  id: harnessKey,
                  label: HarnessCatalog.appLabel(for: harnessKey),
                  slugs: slugs,
                  state: state,
                  scanResult: scanResult,
                  bucket: "targets"
              )
        else {
            statusBanner = "Enable or sync at least one skill in \(HarnessCatalog.appLabel(for: harnessKey)) first."
            return
        }
        saveInstallerViaDialog(URL(fileURLWithPath: path))
    }

    public func savePackInstallerViaDialog(_ pack: ShelfPack) {
        guard let path = try? syncEngine.exportSkillsPackInstaller(
            id: pack.id,
            label: pack.label,
            skills: pack.skills,
            bucket: "packs"
        ) else {
            statusBanner = "Could not build installer script for \(pack.label)."
            return
        }
        saveInstallerViaDialog(URL(fileURLWithPath: path))
    }

    private func saveInstallerViaDialog(_ fileURL: URL) {
        let sourceURL = fileURL.standardizedFileURL
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = sourceURL.lastPathComponent
        savePanel.canCreateDirectories = true
        if savePanel.runModal() == .OK, let destURL = savePanel.url {
            do {
                if destURL.standardizedFileURL != sourceURL {
                    if FileManager.default.fileExists(atPath: destURL.path) {
                        try FileManager.default.removeItem(at: destURL)
                    }
                    try FileManager.default.copyItem(at: sourceURL, to: destURL)
                }
                onToast?(
                    NotchToastPayload(
                        title: "Saved Export Script",
                        subtitle: destURL.lastPathComponent,
                        symbol: "arrow.down.circle.fill"
                    )
                )
            } catch {
                statusBanner = error.localizedDescription
                onToast?(NotchToastPayload(title: "Save Failed", subtitle: error.localizedDescription, symbol: "exclamationmark.triangle.fill"))
            }
        }
    }

    // MARK: - Skill Versions

    public func cachedVersionSummary(for skill: Skill) -> SkillVersionSummary? {
        cachedVersionSummaries[skill.slug.lowercased()]
    }

    public func versionSummary(for skill: Skill) -> SkillVersionSummary {
        if let cached = cachedVersionSummary(for: skill) {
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

    private var isWritingSkillVersion: Bool {
        versionOperationSlug != nil || isUpdatingSkillsShSlug != nil
    }

    public var canEditSkillVersions: Bool {
        !isWritingSkillVersion && !isSyncing && !isScanning && !isCheckingSkillsShUpdates
    }

    private func scheduleVersionSummaries() {
        versionGeneration += 1
        needsVersionRefresh = true
        startVersionWorkIfNeeded()
    }

    private func startVersionWorkIfNeeded() {
        guard versionTask == nil, needsVersionRefresh, canEditSkillVersions else { return }
        versionTask = Task {
            while needsVersionRefresh && canEditSkillVersions {
                needsVersionRefresh = false
                let generation = versionGeneration
                let skills = scanResult.skills
                let summaries = await Task.detached(priority: .utility) { [versionStore] in
                    versionStore.ensureBaselines(for: skills)
                    return versionStore.allStatuses(for: skills)
                }.value
                if generation == versionGeneration {
                    cachedVersionSummaries = summaries
                }
            }
            versionTask = nil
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
        guard canEditSkillVersions, skill.invalid != true else { return nil }
        versionOperationSlug = skill.slug
        versionOperationTitle = progress
        defer {
            versionOperationSlug = nil
            versionOperationTitle = nil
            startVersionWorkIfNeeded()
        }
        await versionTask?.value
        watcher?.suppressNextEvents(for: 2.0)
        do {
            let (record, summary) = try await Task.detached(priority: .userInitiated) { [versionStore] in
                let record = try work()
                return (record, versionStore.status(for: skill.slug, skillDir: skill.realPath))
            }.value
            cachedVersionSummaries[skill.slug.lowercased()] = summary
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
        guard canEditSkillVersions else { return }
        isCheckingSkillsShUpdates = true
        defer {
            isCheckingSkillsShUpdates = false
            startVersionWorkIfNeeded()
        }
        if !silent {
            onToast?(NotchToastPayload(
                title: "Checking for Updates…",
                subtitle: slug.map { "Checking \($0) on skills.sh" } ?? "Checking skills.sh repos",
                symbol: "arrow.triangle.2.circlepath"
            ))
        }
        await versionTask?.value
        let report = await skillsShClient.checkForUpdatesReport(slugs: slug.map { [$0] })
        let results = report.results
        if report.persistenceError == nil, !results.isEmpty {
            scheduleVersionSummaries()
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
            title = "No skills.sh Skills to Check"
            subtitle = "Add a managed skill to check for updates."
        } else {
            title = updateCount > 0 ? "\(updateCount) Update\(updateCount == 1 ? "" : "s") Available" : "All Up to Date"
            subtitle = "Checked \(results.count) skills.sh skill\(results.count == 1 ? "" : "s")"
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
        guard canEditSkillVersions, skill.invalid != true else { return }
        isUpdatingSkillsShSlug = skill.slug
        defer {
            isUpdatingSkillsShSlug = nil
            startVersionWorkIfNeeded()
        }
        let operationTitle = "\(reverting ? "Reverting" : "Updating") \(skill.name)…"
        onToast?(NotchToastPayload(
            title: operationTitle,
            subtitle: reverting ? "Restoring clean skills.sh copy" : "Pulling latest from skills.sh",
            symbol: "arrow.down.circle.fill"
        ))
        await versionTask?.value
        watcher?.suppressNextEvents(for: 2.0)
        do {
            let summary = try await (reverting
                ? skillsShClient.revertToUpstream(slug: skill.slug, skillDir: skill.realPath)
                : skillsShClient.updateSkill(slug: skill.slug, skillDir: skill.realPath))
            cachedVersionSummaries[skill.slug.lowercased()] = summary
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
}
