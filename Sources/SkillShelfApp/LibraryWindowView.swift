import SwiftUI
import SkillShelfCore

struct SkillMutationProgress: View {
    var body: some View {
        ProgressView()
            .controlSize(.mini)
            .accessibilityLabel("Updating skill")
    }
}

/// The Library keeps one navigation shell for Cards, List, and Flagged.
struct LibraryWindowView: View {
    @Bindable var model: AppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var cardsScroll = BrowserScrollOffset()
    @State private var listScroll = BrowserScrollOffset()
    @State private var showingCloudPopover: Bool = false

    private var isInspectorOverlayPresented: Bool {
        model.isInspectorPresented && model.selectedSkill != nil
    }

    private var showingSplitListMode: Bool {
        model.sidebarSelection == .attention || model.browserLayoutMode == .list
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarList
                .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
        } detail: {
            Group {
                if model.sidebarSelection == .discover {
                    DiscoverCatalogView(model: model)
                } else {
                    LibraryLayoutTabs(
                        model: model, split: showingSplitListMode, cardsScroll: cardsScroll, listScroll: listScroll
                    )
                    .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search skills")
                }
            }
            .navigationTitle(model.navigationHeadline.title)
            .navigationSubtitle(model.navigationHeadline.subtitle)
            .toolbar { windowToolbarContent }
            .task {
                await model.vault.refreshStatus(onlyIfMissingProfile: true)
            }
        }
        // In-window GPU-composited modal overlays (replaces macOS AppKit `.sheet()` slow linear fade/scale)
        .overlay {
            if !showingSplitListMode && model.sidebarSelection != .discover {
                FastModalHost(
                    isPresented: isInspectorOverlayPresented,
                    maxWidth: 1120,
                    maxHeight: 780,
                    onDismiss: { model.isInspectorPresented = false }
                ) {
                    if let skill = model.selectedSkill {
                        SkillDetailPane(model: model, skill: skill) {
                            model.isInspectorPresented = false
                        }
                        .id(skill.id)
                    }
                }
            }
        }
        .overlay {
            FastModalHost(
                isPresented: model.showingSkillSetSheet,
                maxWidth: 580,
                maxHeight: 620,
                onDismiss: {
                    model.showingSkillSetSheet = false
                    model.initialSlugsForNewSet = []
                }
            ) {
                SkillSetModalSheet(
                    model: model,
                    existing: model.editingSkillSet,
                    initialSlugs: model.initialSlugsForNewSet,
                    onDismiss: {
                        model.showingSkillSetSheet = false
                        model.initialSlugsForNewSet = []
                    }
                )
            }
        }
        .overlay {
            FastModalHost(
                isPresented: model.showingAddHarnessSheet,
                maxWidth: 520,
                maxHeight: 500,
                onDismiss: { model.showingAddHarnessSheet = false }
            ) {
                AddHarnessModalSheet(model: model) {
                    model.showingAddHarnessSheet = false
                }
            }
        }
        .overlay {
            FastModalHost(
                isPresented: model.showingWatchFoldersSheet,
                maxWidth: 500,
                maxHeight: 400,
                onDismiss: { model.showingWatchFoldersSheet = false }
            ) {
                WatchFoldersSheet(model: model) {
                    model.showingWatchFoldersSheet = false
                }
            }
        }
        .overlay {
            FastItemModalHost(
                item: model.activeDiffContext,
                itemRevision: model.activeDiffContext?.diff == nil ? 0 : 1,
                maxWidth: 960,
                maxHeight: 600,
                onDismiss: { model.activeDiffContext = nil }
            ) { ctx in
                SkillDiffInspectorSheet(context: ctx) {
                    model.activeDiffContext = nil
                }
            }
        }
        .overlay {
            // Keyboard-initiated ⌘K Quick Jump: 0ms instant open + pure 180ms opacity dissolve on dismiss
            FastModalHost(
                isPresented: model.showingCommandK,
                isInstant: true,
                fadesOutOnDismiss: true,
                maxWidth: model.commandKQuickLookSkillId != nil
                    ? DesktopShellCoordinator.expandedMenuSize.width
                    : DesktopShellCoordinator.compactMenuSize.width,
                maxHeight: DesktopShellCoordinator.expandedMenuSize.height,
                onDismiss: {
                    model.showingCommandK = false
                }
            ) {
                MenuBarPopoverView(
                    model: model,
                    presentation: .commandPalette,
                    onClosePopover: {
                        model.showingCommandK = false
                    },
                    onOpenLibrary: {
                        model.showingCommandK = false
                    }
                )
            }
        }
        .overlay {
            FastItemModalHost(
                item: model.pendingConfirmation,
                maxWidth: 480,
                maxHeight: 340,
                onDismiss: { model.pendingConfirmation = nil }
            ) { conf in
                DisableConfirmationSheet(
                    confirmation: conf,
                    onConfirm: { model.confirmPendingOperation() },
                    onCancel: { model.pendingConfirmation = nil }
                )
            }
        }
        .sheet(
            item: Binding(
                get: { model.vault.activeConflict },
                set: { model.vault.activeConflict = $0 }
            )
        ) { conflict in
            VaultConflictResolutionSheet(vault: model.vault, conflict: conflict)
        }
    }

    var sidebarList: some View {
        LibrarySidebarView(model: model)
    }

    var cardsGalleryColumn: some View {
        LibraryBrowserPane(model: model, split: false, cardsScroll: cardsScroll, listScroll: listScroll)
    }

    // MARK: - Native macOS 26 Floating Liquid Glass Toolbar

    @ToolbarContentBuilder
    private var windowToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            if model.sidebarSelection != .attention && model.sidebarSelection != .discover {
                Picker("View", selection: $model.browserLayoutMode) {
                    Label("Cards", systemImage: "square.grid.2x2").tag(BrowserLayoutMode.cards)
                    Label("List", systemImage: "list.bullet").tag(BrowserLayoutMode.list)
                }
                .pickerStyle(.segmented)
                .help("Switch between Cards (⌘1) and List (⌘2)")
            }

            if model.sidebarSelection != .discover {
                Menu {
                    Picker("Sort By", selection: $model.sortOrder) {
                        ForEach(SkillSortOrder.allCases) { opt in
                            Text(opt.rawValue).tag(opt)
                        }
                    }
                    Divider()
                    Toggle(
                        "Auto-Sync Watcher",
                        isOn: Binding(
                            get: { model.autoSyncWatcherEnabled },
                            set: { model.setAutoSyncWatcher($0) }
                        )
                    )
                    .disabled(!model.canMutateLibrary)
                    Button(model.isSelectingSkills ? "Finish Selecting Skills" : "Select Multiple Skills…") {
                        model.isSelectingSkills.toggle()
                        if !model.isSelectingSkills { model.selectedSkillSlugs.removeAll() }
                    }
                } label: {
                    Label("Options", systemImage: "line.3.horizontal.decrease.circle")
                }
                .help("Sort and Sync Options")
            }

            Menu {
                Button {
                    model.presentNewSkillSet()
                } label: {
                    Label("New Skill Set…", systemImage: "shippingbox")
                }

                Button {
                    model.showingAddHarnessSheet = true
                } label: {
                    Label("Add Harness…", systemImage: "cpu")
                }

                Button {
                    model.showingWatchFoldersSheet = true
                } label: {
                    Label("Watch Folders…", systemImage: "folder.badge.plus")
                }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .help("Add a Skill Set, Harness, or Watch Folder")
        }

        ToolbarItem(placement: .automatic) {
            VaultToolbarStatusButton(model: model, isPresented: $showingCloudPopover)
        }
    }
}

// AppKit detaches the inactive tab from the window. Reuse its controls and scroll view
// on return without laying out a second browser underneath the visible one.
private struct LibraryLayoutTabs: NSViewRepresentable {
    let model: AppModel
    let split: Bool
    let cardsScroll: BrowserScrollOffset
    let listScroll: BrowserScrollOffset

    func makeNSView(context: Context) -> NSTabView {
        let tabs = NSTabView()
        tabs.tabViewType = .noTabsNoBorder
        tabs.drawsBackground = false
        return tabs
    }

    func updateNSView(_ tabs: NSTabView, context: Context) {
        let identifier = split ? "list" : "cards"
        guard tabs.selectedTabViewItem?.identifier as? String != identifier else { return }
        let index = tabs.indexOfTabViewItem(withIdentifier: identifier)
        if index != NSNotFound {
            tabs.selectTabViewItem(at: index)
        } else {
            let item = NSTabViewItem(identifier: identifier)
            let host = NSHostingView(rootView: LibraryBrowserPane(
                model: model, split: split, cardsScroll: cardsScroll, listScroll: listScroll
            ))
            host.sizingOptions = []
            item.view = host
            tabs.addTabViewItem(item)
            tabs.selectTabViewItem(item)
        }
    }
}

private struct LibraryBrowserPane: View {
    @Bindable var model: AppModel
    let split: Bool
    let cardsScroll: BrowserScrollOffset
    let listScroll: BrowserScrollOffset
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if split {
            HSplitView {
                middleContentColumn
                    .frame(minWidth: 340, idealWidth: 400, maxWidth: 460)
                detailInspectorColumn
                    .frame(minWidth: 430, maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            cardsGalleryColumn
        }
    }

    // MARK: - Apple Shortcuts-Style Multi-Column Cards Gallery

    var cardsGalleryColumn: some View {
        let grouped = model.groupedBrowserContent
        let gridColumns = [GridItem(.adaptive(minimum: 380, maximum: 520), spacing: 22)]

        return VStack(spacing: 0) {
            statusBannersBar

            if grouped.packs.isEmpty && grouped.standalone.isEmpty {
                emptySkillsContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 30) {
                        if !grouped.packs.isEmpty {
                            let packSegments = ShelfPack.gallerySegments(
                                for: grouped.packs,
                                expandedPackKeys: model.expandedPackKeys
                            )

                            VStack(alignment: .leading, spacing: 18) {
                                HStack(spacing: 6) {
                                    Text("Plugin Packs")
                                        .font(.title3.weight(.semibold))
                                    Text("\(grouped.packs.count)")
                                        .font(.callout.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                ForEach(packSegments) { segment in
                                    switch segment {
                                    case .collapsedGrid(let collapsedPacks):
                                        LazyVGrid(columns: gridColumns, spacing: 22) {
                                            ForEach(collapsedPacks) { pack in
                                                NativePackCard(
                                                    model: model,
                                                    pack: pack,
                                                    isExpanded: false,
                                                    onToggleExpand: {
                                                        togglePackExpanded(pack)
                                                    },
                                                    onTogglePack: {
                                                        model.requestTogglePack(pack)
                                                    }
                                                )
                                            }
                                        }
                                    case .expandedPack(let pack):
                                        VStack(alignment: .leading, spacing: 18) {
                                            NativePackCard(
                                                model: model,
                                                pack: pack,
                                                isExpanded: true,
                                                isEmbeddedHeader: true,
                                                onToggleExpand: {
                                                    togglePackExpanded(pack)
                                                },
                                                onTogglePack: {
                                                    model.requestTogglePack(pack)
                                                }
                                            )

                                            Divider()
                                                .opacity(0.6)

                                            LazyVGrid(columns: gridColumns, spacing: 20) {
                                                ForEach(pack.skills) { sk in
                                                    let activeHarnesses: [MergedHarnessBadge] = model.skillAppEntries(for: sk)
                                                        .filter { $0.enabled && $0.kind != .broken }
                                                        .map { MergedHarnessBadge(harnessKey: $0.app, label: HarnessCatalog.appLabel(for: $0.app)) }
                                                    NativeSkillCard(
                                                        model: model,
                                                        skill: sk,
                                                        summaryText: model.cardSummary(for: sk),
                                                        activeHarnesses: activeHarnesses,
                                                        locationCount: 1,
                                                        hasDrift: sk.apps.contains { $0.drifted == true },
                                                        repoInfo: nil
                                                    )
                                                }
                                            }
                                        }
                                        .padding(22)
                                        .background(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .fill(.quaternary.opacity(0.35))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                                .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1.5)
                                        )
                                        .transition(
                                            reduceMotion
                                                ? .opacity
                                                : .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
                                        )
                                    }
                                }
                            }
                        }

                        if !grouped.standalone.isEmpty {
                            VStack(alignment: .leading, spacing: 16) {
                                if !grouped.packs.isEmpty {
                                    HStack(spacing: 6) {
                                        Text("Skills")
                                            .font(.title3.weight(.semibold))
                                        Text("\(grouped.standalone.count)")
                                            .font(.callout.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                LazyVGrid(columns: gridColumns, spacing: 22) {
                                    ForEach(grouped.standalone) { item in
                                        NativeSkillCard(
                                            model: model,
                                            skill: item.skill,
                                            summaryText: model.cardSummary(for: item.skill),
                                            activeHarnesses: item.mergedHarnesses,
                                            locationCount: item.variants.count,
                                            hasDrift: item.hasDrift,
                                            repoInfo: item.repoInfo
                                        )
                                    }
                                }
                            }
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .modifier(RestoreBrowserScroll(offset: cardsScroll))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func togglePackExpanded(_ pack: ShelfPack) {
        let expanding = !model.expandedPackKeys.contains(pack.id)
        withAnimation(SkillemetryMotion.disclosure(expanding: expanding, reduceMotion: reduceMotion)) {
            if expanding {
                _ = model.expandedPackKeys.insert(pack.id)
            } else {
                _ = model.expandedPackKeys.remove(pack.id)
            }
        }
    }

    // MARK: - Column 2: Master List Mode (Skills or Flagged Issues)

    @ViewBuilder
    private var middleContentColumn: some View {
        VStack(spacing: 0) {
            statusBannersBar

            if model.sidebarSelection == .attention && model.isFindingSkills {
                emptySkillsContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.sidebarSelection == .attention {
                FlaggedIssuesListColumn(model: model)
            } else {
                skillsMasterList
            }
        }
    }

    @ViewBuilder
    private var statusBannersBar: some View {
        if case .app(let appKey, _) = model.sidebarSelection,
           HarnessCatalog.cloudExportHarnessKeys.contains(appKey) {
            CloudHarnessConnectCard(
                vault: model.vault,
                harnessKey: appKey,
                harnessLabel: HarnessCatalog.appLabel(for: appKey)
            )
            Divider()
        } else if model.sidebarSelection == .all && !model.vault.isSignedIn && !model.vault.setupBannerDismissed {
            VaultSetupBanner(vault: model.vault)
            Divider()
        }

        if let progress = model.syncProgress ?? model.pendingMutation ?? (model.revealingSkillZipID == nil ? model.exportProgress : nil) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(progress).font(.callout)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial)
            Divider()
        }

        if let err = model.statusBanner {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                Text(err)
                    .font(.callout)
                    .lineLimit(2)
                Spacer()
                Button("Dismiss") { model.statusBanner = nil }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.regularMaterial)
            Divider()
        }

        if model.syncProgress == nil, let summary = model.lastSyncSummary {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(summary)
                    .font(.caption)
                Spacer()
                Button {
                    model.lastSyncSummary = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial)
            Divider()
        }

        if model.isSelectingSkills {
            let visibleSlugs = Set(model.filteredRawSkills.map(\.slug))
            HStack(spacing: 8) {
                Text("\(model.selectedSkillSlugs.count) selected")
                    .font(.caption.weight(.semibold))
                Button("All") { model.selectedSkillSlugs.formUnion(visibleSlugs) }
                    .controlSize(.mini)
                Button("Clear") { model.selectedSkillSlugs.removeAll() }
                    .controlSize(.mini)
                Spacer()
                Button("New Set…") {
                    model.editingSkillSet = nil
                    model.initialSlugsForNewSet = Array(model.selectedSkillSlugs)
                    model.showingSkillSetSheet = true
                }
                .controlSize(.mini)
                .buttonStyle(.borderedProminent)
                .disabled(model.selectedSkillSlugs.isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.regularMaterial)
            Divider()
        }

        if let activeSet = model.activeSkillSet {
            HStack(spacing: 6) {
                Button("Edit…") {
                    model.editingSkillSet = activeSet
                    model.showingSkillSetSheet = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Drop Folder") {
                    model.store.revealInFinder(activeSet.exportDir ?? "~/.skillemetry/exports/sets/\(activeSet.id)")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Skill .zips") {
                    model.store.revealInFinder("~/.skillemetry/exports/sets/\(activeSet.id)-skills")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Export .py…") {
                    model.saveSetInstallerViaDialog(activeSet)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Export .zip…") {
                    model.saveExportZipViaDialog(
                        sourceZipTildePath: activeSet.exportZip ?? "~/.skillemetry/exports/sets/\(activeSet.id).zip",
                        suggestedFilename: "\(activeSet.id)-skills.zip"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
        } else if let cloudApp = model.activeCloudHarness {
            HStack(spacing: 6) {
                Button("Drop Folder") {
                    model.store.revealInFinder(cloudApp.path)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Skill .zips") {
                    model.store.revealInFinder("\(cloudApp.path)-skills")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Export .py…") {
                    model.saveHarnessInstallerViaDialog(cloudApp.key)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Export .zip…") {
                    model.saveExportZipViaDialog(
                        sourceZipTildePath: "~/.skillemetry/exports/targets/\(cloudApp.key).zip",
                        suggestedFilename: "\(cloudApp.key)-skills.zip"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
            Divider()
        }
    }

    @ViewBuilder
    private var emptySkillsContent: some View {
        if model.isFindingSkills {
            ProgressView("Finding skills…")
        } else if model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView("No Skills", systemImage: "shippingbox")
        } else {
            ContentUnavailableView.search(text: model.searchText)
        }
    }

    private var skillsMasterList: some View {
        let grouped = model.groupedBrowserContent
        let useFlatUsageList = model.sortOrder.isUsageSort
        let flatItems = model.flatCollapsedSkills
        let isEmpty = useFlatUsageList
            ? flatItems.isEmpty
            : (grouped.packs.isEmpty && grouped.standalone.isEmpty)

        return Group {
            if isEmpty {
                emptySkillsContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        if useFlatUsageList {
                            let showUsageFill = model.sortOrder != .recentlyUsed
                            let maxListUsage = showUsageFill
                                ? (flatItems.map { model.libraryUsageBadgeCount(for: $0.skill) }.max() ?? 0)
                                : 0

                            HStack(spacing: 8) {
                                Text(model.sortOrder.rawValue)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                if model.isIndexingUsage {
                                    ProgressView()
                                        .controlSize(.mini)
                                }
                                Spacer()
                                if model.sortOrder == .mostUsed || model.sortOrder == .mostUsedAllTime {
                                    Picker(
                                        "Usage Window",
                                        selection: Binding(
                                            get: { model.sortOrder == .mostUsedAllTime ? SkillSortOrder.mostUsedAllTime : SkillSortOrder.mostUsed },
                                            set: { model.sortOrder = $0 }
                                        )
                                    ) {
                                        Text("30d").tag(SkillSortOrder.mostUsed)
                                        Text("All").tag(SkillSortOrder.mostUsedAllTime)
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.segmented)
                                    .controlSize(.mini)
                                    .frame(width: 82)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                            .padding(.bottom, 6)

                            ForEach(flatItems) { item in
                                selectableMasterRow(
                                    skill: item.skill,
                                    locationCount: item.variants.count,
                                    hasDrift: item.hasDrift,
                                    repoInfo: item.repoInfo,
                                    maxUsageCount: maxListUsage,
                                    showUsageFill: showUsageFill,
                                    showUsageColumn: true
                                )
                            }
                        } else {
                            ForEach(grouped.packs) { pack in
                                let packUsage = pack.skills.reduce(0) { $0 + model.libraryUsageBadgeCount(for: $1) }
                                HStack(spacing: 8) {
                                    Label(pack.label, systemImage: "shippingbox.fill")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if packUsage > 0 {
                                        Text("\(packUsage)")
                                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.primary.opacity(0.06), in: Capsule())
                                            .help("\(packUsage) \(packUsage == 1 ? "use" : "uses") across \(pack.label)")
                                    }
                                    Toggle(
                                        "Enable \(pack.label)",
                                        isOn: Binding(
                                            get: { model.isPackMasterEnabled(pack) },
                                            set: { _ in model.requestTogglePack(pack) }
                                        )
                                    )
                                    .labelsHidden()
                                    .toggleStyle(.switch)
                                    .controlSize(.small)
                                    .disabled(!model.canMutateLibrary)
                                    if pack.skills.contains(where: model.isSkillMutationPending) {
                                        SkillMutationProgress()
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.top, 14)
                                .padding(.bottom, 6)

                                ForEach(pack.skills) { skill in
                                    selectableMasterRow(
                                        skill: skill,
                                        locationCount: 1,
                                        hasDrift: skill.apps.contains { $0.drifted == true },
                                        repoInfo: nil
                                    )
                                }
                            }

                            if !grouped.standalone.isEmpty {
                                Text(grouped.packs.isEmpty ? "Skills" : "Standalone")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 14)
                                    .padding(.top, grouped.packs.isEmpty ? 10 : 18)
                                    .padding(.bottom, 6)

                                ForEach(grouped.standalone) { item in
                                    selectableMasterRow(
                                        skill: item.skill,
                                        locationCount: item.variants.count,
                                        hasDrift: item.hasDrift,
                                        repoInfo: item.repoInfo
                                    )
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .modifier(RestoreBrowserScroll(offset: listScroll))
                .background(Color(nsColor: .controlBackgroundColor))
            }
        }
    }

    private func selectableMasterRow(
        skill: Skill,
        locationCount: Int,
        hasDrift: Bool,
        repoInfo: SkillRepoInfo?,
        maxUsageCount: Int = 0,
        showUsageFill: Bool = false,
        showUsageColumn: Bool = false
    ) -> some View {
        let isSelected = model.selectedSkillId == skill.id
        let usageCount = model.libraryUsageBadgeCount(for: skill)
        let fillFraction: Double = (showUsageFill && maxUsageCount > 0 && usageCount > 0)
            ? min(1.0, Double(usageCount) / Double(maxUsageCount))
            : 0

        return skillMasterRow(
            skill: skill,
            locationCount: locationCount,
            hasDrift: hasDrift,
            repoInfo: repoInfo,
            isSelected: isSelected,
            maxUsageCount: maxUsageCount,
            showUsageColumn: showUsageColumn
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.clear)

                if fillFraction > 0 {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: isSelected
                                ? [Color.white.opacity(0.18), Color.white.opacity(0.08)]
                                : [
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.17 : 0.11),
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.06 : 0.04)
                                ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(
                                    isSelected
                                        ? Color.white.opacity(0.32)
                                        : Color.accentColor.opacity(colorScheme == .dark ? 0.36 : 0.26)
                                )
                                .frame(width: 1)
                        }
                        .frame(width: max(2, proxy.size.width * fillFraction), height: proxy.size.height)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func skillMasterRow(
        skill: Skill,
        locationCount: Int,
        hasDrift: Bool,
        repoInfo: SkillRepoInfo?,
        isSelected: Bool = false,
        maxUsageCount: Int = 0,
        showUsageColumn: Bool = false
    ) -> some View {
        let hasActiveApp = model.isSkillMasterEnabled(skill)
        let isOn = hasActiveApp || (repoInfo?.harnesses.isEmpty == false)
        let isSelectedForBatch = model.selectedSkillSlugs.contains(skill.slug)
        let versionSummary = model.cachedVersionSummary(for: skill)
        let isUpstreamOrigin = versionSummary?.isUpstreamTracked == true
        let rowOriginTier = model.originTier(for: skill)
        let subtitleBase: String = {
            if let repo = repoInfo { return repo.path }
            return model.displayOriginLabel(for: skill)
        }()
        let usageCount = model.libraryUsageBadgeCount(for: skill)
        let lastUsedISO = model.sortOrder == .recentlyUsed ? model.libraryUsageLastUsedAt(for: skill) : nil
        let subtitle = locationCount > 1 ? "\(subtitleBase) · \(locationCount) copies" : subtitleBase
        let rowCutoutColor = isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor)

        return HStack(spacing: 12) {
            if model.isSelectingSkills {
                Toggle(
                    "Select \(skill.name) for a skill set",
                    isOn: Binding(
                        get: { isSelectedForBatch },
                        set: { on in
                            if on { model.selectedSkillSlugs.insert(skill.slug) }
                            else { model.selectedSkillSlugs.remove(skill.slug) }
                        }
                    )
                )
                .labelsHidden()
            }

            Button {
                model.selectedSkillId = skill.id
            } label: {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        ZStack {
                            if case .skillVault = rowOriginTier {
                                FlightNodeAppIconView(size: 32)
                                    .opacity(isOn ? 1.0 : 0.55)
                            } else if case .trackedExternal(let trackedIconKey, _, _, _, _, _) = rowOriginTier {
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(
                                        isOn
                                            ? LinearGradient(
                                                colors: [Color(white: 0.14), Color(white: 0.08)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                            : LinearGradient(
                                                colors: isSelected
                                                    ? [Color.white.opacity(0.22), Color.white.opacity(0.16)]
                                                    : [Color.secondary.opacity(0.14), Color.secondary.opacity(0.12)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                    )
                                    .frame(width: 32, height: 32)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                            .strokeBorder(Color.white.opacity(isOn || isSelected ? 0.18 : 0.06), lineWidth: 1)
                                    )
                                BrandIconView(appKey: trackedIconKey, size: trackedIconKey == "github" ? 16 : 14)
                                    .foregroundStyle(isOn || isSelected ? .white : .secondary)
                            } else {
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(isSelected ? Color.white.opacity(0.20) : Color.primary.opacity(0.06))
                                    .frame(width: 32, height: 32)

                                if let appKey = skill.store.appKey {
                                    BrandIconView(appKey: appKey, size: 16)
                                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                } else {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                }
                            }
                        }

                        if case .trackedExternal = rowOriginTier, let summary = versionSummary, isUpstreamOrigin {
                            Group {
                                if summary.isForkedFromSkillsSh {
                                    ZStack {
                                        Circle().fill(Color.purple).frame(width: 14, height: 14)
                                        Image(systemName: "tuningfork")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                    .overlay(Circle().strokeBorder(rowCutoutColor, lineWidth: 1.5))
                                } else if summary.state == .updateAvailable {
                                    ZStack {
                                        Circle().fill(Color.accentColor).frame(width: 14, height: 14)
                                        Image(systemName: "arrow.down")
                                            .font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                    .overlay(Circle().strokeBorder(rowCutoutColor, lineWidth: 1.5))
                                } else if summary.state == .localEdits {
                                    Circle()
                                        .fill(Color.orange)
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().strokeBorder(rowCutoutColor, lineWidth: 1.5))
                                } else {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 10, height: 10)
                                        .overlay(Circle().strokeBorder(rowCutoutColor, lineWidth: 1.5))
                                }
                            }
                            .offset(x: 3.5, y: 3.5)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 6) {
                            Text(skill.name)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .lineLimit(1)

                            if hasDrift {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.orange)
                                    .help("Copies have drifted")
                            }
                        }

                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.82) : Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 1))
            .accessibilityLabel("Select \(skill.name)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            if model.isSkillMutationPending(skill) { SkillMutationProgress() }

            if showUsageColumn || lastUsedISO != nil || usageCount > 0 {
                Group {
                    if let lastUsedISO {
                        Text(Self.compactRelativeUsage(lastUsedISO))
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Color.secondary)
                            .help(usageCount > 0 ? "\(usageCount) \(usageCount == 1 ? "use" : "uses") in last 30d" : "Last used \(Self.compactRelativeUsage(lastUsedISO)) ago")
                    } else if usageCount > 0 {
                        let isStrong = maxUsageCount > 0 && usageCount >= max(10, maxUsageCount / 5)
                        Text("\(usageCount)")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(
                                isSelected
                                    ? Color.white
                                    : (isStrong ? Color.primary.opacity(0.92) : Color.secondary)
                            )
                            .help(
                                "\(usageCount) \(usageCount == 1 ? "use" : "uses") \(model.sortOrder == .mostUsedAllTime ? "(all time)" : "(last 30 days)")"
                            )
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 34, alignment: .trailing)
            }

            Group {
                if let repo = repoInfo {
                    Text("Repo")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.88) : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            isSelected ? Color.white.opacity(0.20) : Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                        )
                        .fixedSize()
                        .help("Controlled by repo folder \(repo.path)")
                } else {
                    Toggle(
                        "Enable \(skill.name)",
                        isOn: Binding(
                            get: { hasActiveApp },
                            set: { _ in model.requestToggleSkillMaster(skill) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!model.canMutateLibrary)
                }
            }
            .frame(width: 40, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .contextMenu {
            skillContextMenu(skill, isProjectScoped: repoInfo != nil)
        }
    }

    private static func compactRelativeUsage(_ iso: String) -> String {
        guard let date = UsageDateFormat.parseISO(iso) else { return "" }
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600))h" }
        let days = Int(seconds / 86_400)
        if days < 14 { return "\(days)d" }
        let weeks = days / 7
        if weeks < 8 { return "\(weeks)w" }
        return "\(max(1, days / 30))mo"
    }

    @ViewBuilder
    fileprivate func skillContextMenu(_ skill: Skill, isProjectScoped: Bool = false) -> some View {
        Button("Inspect Skill") {
            model.selectedSkillId = skill.id
            model.isInspectorPresented = true
        }
        Divider()
        Button("Reveal in Finder") { model.store.revealInFinder(skill.realPath) }
        Button("Open SKILL.md") { model.store.openInDefaultEditor(skill.realPath) }
        Button("Copy Prompt") { model.copyToPasteboard(skill.prompt, label: "Prompt") }
        Button("Copy Path") { model.copyToPasteboard(PathUtils.toTilde(skill.realPath, home: model.store.userHome), label: "Path") }
        if !isProjectScoped {
            Divider()
            ForEach(model.primaryHarnesses.prefix(8)) { app in
                let enabled = model.isSkillEnabled(skill, in: app.key)
                Button("\(enabled ? "Disable" : "Enable") in \(app.label)") {
                    model.requestToggleSkillApp(skill, appKey: app.key)
                }
                .disabled(!model.canMutateLibrary)
            }
        }
        Divider()
        Button("Delete Skill…", role: .destructive) {
            model.requestDeleteSkill(skill)
        }
        .disabled(!model.canMutateLibrary)
    }

    // MARK: - Column 3: Detail / Inspector Column (List & Flagged Modes)

    @ViewBuilder
    private var detailInspectorColumn: some View {
        if model.sidebarSelection == .attention {
            if let bundle = model.selectedGitHubRepoBundle {
                FlaggedGitHubBundleDetailPane(model: model, bundle: bundle)
            } else if let issue = model.selectedIssue {
                FlaggedIssueDetailPane(model: model, issue: issue)
            } else {
                ContentUnavailableView(
                    "No Flagged Issues",
                    systemImage: "checkmark.seal",
                    description: Text("All skill shortcuts resolve cleanly and copies are in sync.")
                )
            }
        } else if let skill = model.selectedSkill {
            SkillDetailPane(model: model, skill: skill)
                .id(skill.id)
        } else {
            ContentUnavailableView(
                "Select a Skill",
                systemImage: "sparkles",
                description: Text("Choose a skill from the list to configure harnesses and inspect SKILL.md.")
            )
        }
    }

    // MARK: - Native macOS `Table` Mode (Cross-Harness Matrix)

    private var matrixContentColumn: some View {
        let items = model.flatCollapsedSkills
        let apps = Array(model.primaryHarnesses.prefix(7))

        return VStack(spacing: 0) {
            statusBannersBar

            Table(items, selection: $model.selectedSkillId) {
                TableColumn("Skill") { item in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.skill.name)
                            .font(.body.weight(.medium))
                        Text(item.skill.store.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
                .width(min: 190, ideal: 240)

                TableColumnForEach(apps) { app in
                    TableColumn(app.label) { (item: CollapsedSkillItem) in
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { model.isSkillEnabled(item.skill, in: app.key) },
                                set: { _ in model.requestToggleSkillApp(item.skill, appKey: app.key) }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                    .width(min: 80, ideal: 100)
                }
            }
            .alternatingRowBackgrounds()
        }
    }
}

/// Holds the last offset across layout changes without invalidating the Library as it scrolls.
private final class BrowserScrollOffset {
    var y: CGFloat = 0
}

private struct RestoreBrowserScroll: ViewModifier {
    let offset: BrowserScrollOffset
    @State private var position = ScrollPosition()

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onAppear {
                if offset.y > 0 { position.scrollTo(y: offset.y) }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.contentOffset.y + geometry.contentInsets.top)
            } action: { _, y in
                offset.y = y
            }
    }
}

// MARK: - Native Apple Shortcuts-Style Plugin Pack Card

private struct NativePackCard: View {
    let model: AppModel
    let pack: ShelfPack
    let isExpanded: Bool
    var isEmbeddedHeader: Bool = false
    let onToggleExpand: () -> Void
    let onTogglePack: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    private var activeSkillCount: Int {
        pack.skills.count(where: model.isSkillMasterEnabled)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 15) {
            Button(action: onToggleExpand) {
                HStack(spacing: 15) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.indigo.gradient)
                            .frame(width: 46, height: 46)
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(pack.label)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            Text("\(pack.skills.count) skills · \(activeSkillCount) active")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            Text("·")
                                .foregroundStyle(.tertiary)

                            HStack(spacing: 3) {
                                Text(isExpanded ? "Hide" : "Show")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
                            }
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 10)
                }
                .padding(.leading, 22)
                .padding(.vertical, 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 1))
            .accessibilityLabel("\(isExpanded ? "Hide" : "Show") \(pack.label)")

            if pack.skills.contains(where: model.isSkillMutationPending) { SkillMutationProgress() }

            Toggle(
                "Enable \(pack.label)",
                isOn: Binding(
                    get: { model.isPackMasterEnabled(pack) },
                    set: { _ in onTogglePack() }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.regular)
            .fixedSize()
            .disabled(!model.canMutateLibrary)
        }
        .padding(.trailing, isEmbeddedHeader ? 6 : 22)
        .background {
            if isEmbeddedHeader {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.05 : 0))
            } else {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(cardFill)
            }
        }
        .overlay {
            if !isEmbeddedHeader {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isExpanded ? Color.accentColor.opacity(0.6) : Color.primary.opacity(isHovered ? 0.16 : 0.08),
                        lineWidth: isExpanded ? 1.5 : 1
                    )
            }
        }
        .shadow(
            color: (!isEmbeddedHeader && colorScheme == .light) ? .black.opacity(0.04) : .clear,
            radius: 6,
            y: 2
        )
        .contentShape(RoundedRectangle(cornerRadius: isEmbeddedHeader ? 12 : 18, style: .continuous))
        .onHover { hovering in
            withAnimation(SkillemetryMotion.hover) {
                isHovered = hovering
            }
        }
        .contextMenu {
            ForEach(model.primaryHarnesses.prefix(10)) { app in
                let enabled = model.isPackEnabled(pack, in: app.key)
                Button("\(enabled ? "Disable" : "Enable") in \(app.label)") {
                    model.requestTogglePackApp(pack, appKey: app.key)
                }
                .disabled(!model.canMutateLibrary)
            }
            Divider()
            Button("Save Export Script (.py)…") {
                model.savePackInstallerViaDialog(pack)
            }
            .disabled(!model.canMutateLibrary)
        }
    }

    private var cardFill: Color {
        if colorScheme == .dark {
            return Color(white: isHovered ? 0.19 : 0.165)
        }
        return Color.white
    }
}

// MARK: - Native Apple Shortcuts-Style Skill Card (Spacious 3-Column Web-Matched Card)

private struct CardSurfacePressButtonStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                isPressed = pressed
            }
    }
}

private struct NativeSkillCard: View {
    @Bindable var model: AppModel
    let skill: Skill
    let summaryText: String
    let activeHarnesses: [MergedHarnessBadge]
    let locationCount: Int
    let hasDrift: Bool
    let repoInfo: SkillRepoInfo?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered: Bool = false
    @State private var isCardPressed: Bool = false
    @State private var isAddHovering: Bool = false
    @State private var isAddingToVault: Bool = false

    private var footerPillTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .scale(scale: 0.95, anchor: .trailing))
    }

    private var footerPillAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: SkillemetryMotion.reducedMotionFadeDuration)
            : SkillemetryMotion.easeOut(duration: 0.16)
    }

    private var hasActiveApp: Bool {
        model.isSkillMasterEnabled(skill)
    }

    private var isOn: Bool {
        hasActiveApp || !activeHarnesses.isEmpty
    }

    private var isSelected: Bool {
        model.selectedSkillId == skill.id && model.isInspectorPresented
    }

    private var isSelectedForBatch: Bool {
        model.selectedSkillSlugs.contains(skill.slug)
    }

    private var versionSummary: SkillVersionSummary? {
        model.cachedVersionSummary(for: skill)
    }

    private var originTier: SkillOriginTier {
        model.originTier(for: skill)
    }

    private var isVaultSkill: Bool {
        if case .skillVault = originTier { return true }
        return false
    }

    private var isManagedCard: Bool {
        originTier.isManaged
    }

    private var isUpstreamOrigin: Bool {
        versionSummary?.isUpstreamTracked == true
    }

    private var canAddToVaultFromCard: Bool {
        if case .unsavedLocal = originTier {
            return model.canAddLocalSkillToVault(skill)
        }
        return false
    }

    private var hasInteractiveFooterAction: Bool {
        switch originTier {
        case .skillVault(.updateAvailable), .skillVault(.localDraft):
            return true
        case .trackedExternal(_, _, let isCloud, let hasUpdate, let entryId, _):
            return isCloud && hasUpdate && entryId != nil
        case .unsavedLocal:
            return model.canAddLocalSkillToVault(skill)
        default:
            return false
        }
    }

    private var hasFooterOriginPill: Bool {
        originTier.isManaged || model.canAddLocalSkillToVault(skill)
    }

    private var iconTileTooltip: String {
        if case .skillVault(let status) = originTier {
            switch status {
            case .synced(let ns, _, let label):
                let repo = model.vault.displayRepoOrNamespace(for: ns)
                return "Synced via SkillVault (\(repo) · \(label))."
            case .localDraft(let ns, _, _):
                let repo = model.vault.displayRepoOrNamespace(for: ns)
                return "Local edit ready to push to SkillVault (\(repo))."
            case .updateAvailable(let ns, _, _, let remote):
                let repo = model.vault.displayRepoOrNamespace(for: ns)
                return "SkillVault update \(remote) available from \(repo)."
            case .localUnsynced:
                break
            }
        }
        guard let summary = versionSummary, summary.isUpstreamTracked else {
            return model.isUnsavedLocalSkill(skill) ? "Unsaved local folder" : skill.store.label
        }
        let sourceName = summary.provenance.displaySourceName
        let repo = summary.provenance.sourceRef ?? sourceName
        if summary.isForkedFromSkillsSh {
            let ver = summary.currentVersion?.label ?? "v1"
            return "Forked from a \(sourceName) skill originally maintained in \(repo) — now tracking your own versions (\(ver))."
        }
        switch summary.state {
        case .updateAvailable:
            return "This skill is a \(sourceName) skill maintained from \(repo). An update is available."
        case .localEdits:
            return "This skill is a \(sourceName) skill maintained from \(repo), with local edits."
        default:
            return "This skill is a \(sourceName) skill maintained from \(repo) (up to date)."
        }
    }

    @ViewBuilder
    private var iconTileView: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                if isVaultSkill {
                    FlightNodeAppIconView(size: 44)
                        .opacity(isOn ? 1.0 : 0.55)
                } else if case .trackedExternal(let trackedIconKey, _, _, _, _, _) = originTier {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            isOn
                                ? LinearGradient(
                                    colors: [Color(white: 0.14), Color(white: 0.08)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                : LinearGradient(
                                    colors: [Color.secondary.opacity(0.16), Color.secondary.opacity(0.14)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                        )
                        .frame(width: 44, height: 44)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(isOn ? 0.14 : 0.06), lineWidth: 1)
                        )

                    BrandIconView(appKey: trackedIconKey, size: trackedIconKey == "github" ? 20 : 18)
                        .foregroundStyle(isOn ? .white : .secondary)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.065 : 0.055))
                        .frame(width: 44, height: 44)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.07 : 0.06), lineWidth: 1)
                        )

                    if let appKey = skill.store.appKey {
                        BrandIconView(appKey: appKey, size: 19)
                            .foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !isVaultSkill, let summary = versionSummary, summary.isUpstreamTracked {
                skillsShMiniBadge(summary: summary)
                    .offset(x: 4, y: 4)
            }
        }
        .help(iconTileTooltip)
    }

    @ViewBuilder
    private func skillsShMiniBadge(summary: SkillVersionSummary) -> some View {
        if summary.isForkedFromSkillsSh {
            ZStack {
                Circle()
                    .fill(Color.purple)
                    .frame(width: 18, height: 18)
                Image(systemName: "tuningfork")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
            }
            .overlay(Circle().strokeBorder(cardFill, lineWidth: 2))
        } else if summary.state == .updateAvailable {
            ZStack {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 18, height: 18)
                Image(systemName: "arrow.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
            }
            .overlay(Circle().strokeBorder(cardFill, lineWidth: 2))
        } else if summary.state == .localEdits {
            Circle()
                .fill(Color.orange)
                .frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(cardFill, lineWidth: 2))
        } else {
            Circle()
                .fill(Color.green)
                .frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(cardFill, lineWidth: 2))
        }
    }

    private var githubMatchCandidate: GitHubRepoCandidate? {
        guard !isVaultSkill, !isUpstreamOrigin, repoInfo == nil, skill.invalid != true else { return nil }
        return model.gitHubSuggestion(for: skill)
    }

    private func topMatchBar(_ match: GitHubRepoCandidate) -> some View {
        let confTint: Color = match.confidence >= 90 ? .green : Color.accentColor
        let barGradient = LinearGradient(
            colors: [
                confTint.opacity(colorScheme == .dark ? 0.13 : 0.10),
                Color.accentColor.opacity(colorScheme == .dark ? 0.08 : 0.05)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )

        return HStack(spacing: 7) {
            BrandIconView(appKey: "github", size: 12)
                .foregroundStyle(.primary.opacity(0.9))

            HStack(spacing: 5) {
                Text("\(match.repo)?")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(match.confidence)%")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(confTint)
            }

            Spacer(minLength: 6)

            Button("Link") {
                model.openFlaggedGitHubBundle(forRepo: match.repo)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentColor)
            .controlSize(.mini)
            .help("Review \(match.repo) in Flagged")

            Button {
                model.dismissGitHubMatch(for: skill, repo: match.repo)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss GitHub match")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(barGradient)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(confTint.opacity(colorScheme == .dark ? 0.24 : 0.18))
                .frame(height: 1)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let match = githubMatchCandidate {
                topMatchBar(match)
            }

            Button(action: toggleInspector) {
                cardContent
                    .padding(24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(CardSurfacePressButtonStyle(isPressed: $isCardPressed))
            .accessibilityLabel("Inspect \(skill.name)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .overlay(alignment: .topTrailing) {
                cardControls
                    .frame(height: 44)
                    .padding(24)
            }
            .overlay(alignment: .bottomTrailing) {
                ZStack(alignment: .bottomTrailing) {
                    if hasInteractiveFooterAction {
                        footerActionButton
                            .padding(24)
                            .transition(footerPillTransition)
                    }
                }
                .animation(footerPillAnimation, value: hasInteractiveFooterAction)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    cardBorderColor,
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .shadow(
            color: colorScheme == .light ? .black.opacity(isManagedCard ? 0.055 : 0.025) : .clear,
            radius: isManagedCard ? 8 : 4,
            y: 2
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .scaleEffect(isCardPressed && !reduceMotion ? 0.985 : 1.0)
        .opacity(isCardPressed ? 0.94 : 1.0)
        .animation(isCardPressed ? nil : SkillemetryMotion.press, value: isCardPressed)
        .onHover { hovering in
            withAnimation(SkillemetryMotion.hover) {
                isHovered = hovering
            }
        }
        .contextMenu {
            Button("Inspect Skill") {
                model.selectedSkillId = skill.id
                model.isInspectorPresented = true
            }
            Divider()
            Button("Reveal in Finder") { model.store.revealInFinder(skill.realPath) }
            Button("Open SKILL.md") { model.store.openInDefaultEditor(skill.realPath) }
            Button("Copy Prompt") { model.copyToPasteboard(skill.prompt, label: "Prompt") }
            Button("Copy Path") { model.copyToPasteboard(PathUtils.toTilde(skill.realPath, home: model.store.userHome), label: "Path") }
            Divider()
            Button("Delete Skill…", role: .destructive) {
                model.requestDeleteSkill(skill)
            }
        }
    }

    private var isMutationPending: Bool {
        !model.isSelectingSkills && model.isSkillMutationPending(skill)
    }

    private var cardControls: some View {
        HStack(spacing: 8) {
            if model.isSelectingSkills {
                Toggle(
                    "Select \(skill.name) for a skill set",
                    isOn: Binding(
                        get: { isSelectedForBatch },
                        set: { on in
                            if on { model.selectedSkillSlugs.insert(skill.slug) }
                            else { model.selectedSkillSlugs.remove(skill.slug) }
                        }
                    )
                )
                .labelsHidden()
                .fixedSize()
            } else if repoInfo == nil {
                if isMutationPending { SkillMutationProgress() }
                Toggle(
                    "Enable \(skill.name)",
                    isOn: Binding(
                        get: { hasActiveApp },
                        set: { _ in model.requestToggleSkillMaster(skill) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.regular)
                .fixedSize()
                .disabled(!model.canMutateLibrary)
            }
        }
    }

    private func toggleInspector() {
        if isSelected {
            model.isInspectorPresented = false
        } else {
            model.selectedSkillId = skill.id
            model.isInspectorPresented = true
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Card Header: Icon + Full Title + Optional Scope/Drift Pill + Master Toggle
            HStack(alignment: .center, spacing: 14) {
                iconTileView

                VStack(alignment: .leading, spacing: 3.5) {
                    Text(skill.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        if let repo = repoInfo {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 5.5, height: 5.5)
                                Text(repo.path)
                                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Color.orange)
                                    .lineLimit(1)
                            }
                        } else if locationCount > 1 || hasDrift {
                            HStack(spacing: 5) {
                                if hasDrift {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.orange)
                                }
                                Text("\(locationCount) copies\(hasDrift ? " · Drifted" : "")")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(hasDrift ? Color.orange : Color.secondary)
                            }
                        } else if case .skillVault(let status) = originTier {
                            let vaultLabel: String = {
                                switch status {
                                case .synced(let ns, _, _), .localDraft(let ns, _, _), .updateAvailable(let ns, _, _, _):
                                    return model.vault.displayRepoOrNamespace(for: ns)
                                case .localUnsynced:
                                    return "SkillVault"
                                }
                            }()
                            let fullLabel = model.builtInOrPluginSubtitle(for: skill).map { "\(vaultLabel) · \($0)" } ?? vaultLabel
                            Text(fullLabel)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if case .trackedExternal(_, let sourceRef?, _, _, _, _) = originTier,
                                  !sourceRef.isEmpty {
                            Text(sourceRef)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(
                                    versionSummary?.isForkedFromSkillsSh == true
                                        ? (colorScheme == .dark ? Color(red: 0.84, green: 0.56, blue: 1.0) : Color.purple)
                                        : (colorScheme == .dark ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color.accentColor)
                                )
                                .lineLimit(1)
                        } else if let originSubtitle = model.builtInOrPluginSubtitle(for: skill) {
                            Text(originSubtitle)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if model.isUnsavedLocalSkill(skill) {
                            Text("Local folder")
                                .font(.system(size: 12.5, weight: .regular))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }

                        let cardUsage = model.libraryUsageBadgeCount(for: skill)
                        if cardUsage > 0 {
                            Text("· \(cardUsage) \(cardUsage == 1 ? "use" : "uses")")
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                // The switch overlays the header as a sibling of the Inspector button.
                Color.clear.frame(width: isMutationPending ? 72 : 48)
            }

            // Concise 3-Line Human Summary (stripped of verbose trigger boilerplate)
            Text(summaryText)
                .font(.system(size: 14.5))
                .foregroundStyle(.secondary)
                .lineSpacing(3.5)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)

            // Footer: Active Harness Badges + Origin Status Pill (Variant 5: Icon + Pill)
            HStack(spacing: 7) {
                if activeHarnesses.isEmpty {
                    Text("Inactive")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                } else {
                    let isWideCopyPill = canAddToVaultFromCard && model.builtInOrPluginSubtitle(for: skill) != nil
                    let twoHarnessCharCount = activeHarnesses.prefix(2).reduce(0) { $0 + $1.label.count }
                    let maxPills: Int = {
                        if !hasFooterOriginPill { return 3 }
                        if (canAddToVaultFromCard && twoHarnessCharCount > 17) || (isWideCopyPill && activeHarnesses.count > 1) {
                            return 1
                        }
                        return 2
                    }()
                    let visibleCount = min(activeHarnesses.count, maxPills)
                    ForEach(Array(activeHarnesses.prefix(visibleCount))) { h in
                        HStack(spacing: 5.5) {
                            BrandIconView(appKey: h.harnessKey, size: 12.5)
                            Text(h.label)
                                .font(.system(size: 12, weight: .medium))
                                .lineLimit(1)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 9.5)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.11))
                        )
                    }

                    if activeHarnesses.count > visibleCount {
                        Text("+\(activeHarnesses.count - visibleCount)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                    }
                }

                Spacer(minLength: 6)

                Group {
                    if hasInteractiveFooterAction {
                        // Reserve space for the sibling interactive action pill overlay so harness badges never collide.
                        let reservedWidth: CGFloat = {
                            if canAddToVaultFromCard {
                                return model.builtInOrPluginSubtitle(for: skill) != nil ? 116 : 108
                            }
                            return 78
                        }()
                        Color.clear.frame(width: reservedWidth, height: 24)
                    } else if hasFooterOriginPill {
                        footerStaticPill
                            .transition(footerPillTransition)
                    }
                }
                .animation(footerPillAnimation, value: hasFooterOriginPill)
            }
        }
    }

    @ViewBuilder
    private var footerStaticPill: some View {
        let skyTint = colorScheme == .dark
            ? Color(red: 0.44, green: 0.78, blue: 1.0)
            : Color(red: 0.04, green: 0.44, blue: 0.88)

        switch originTier {
        case .skillVault(.synced(_, _, let label)):
            HStack(spacing: 4.5) {
                FlightNodeGlyph(size: 11, color: skyTint)
                Text(label)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(skyTint)
            }
            .fixedSize()
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(red: 0.04, green: 0.52, blue: 1.0).opacity(colorScheme == .dark ? 0.16 : 0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color(red: 0.04, green: 0.52, blue: 1.0).opacity(colorScheme == .dark ? 0.28 : 0.22), lineWidth: 1)
            )

        case .trackedExternal(let trackedIconKey, _, let isCloudProfile, _, _, _):
            HStack(spacing: 4.5) {
                BrandIconView(appKey: trackedIconKey, size: 10.5)
                    .foregroundStyle(isCloudProfile ? skyTint : Color.primary.opacity(0.75))
                Text(isCloudProfile ? "Synced" : "Tracked")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isCloudProfile ? skyTint : Color.primary.opacity(0.78))
            }
            .fixedSize()
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        isCloudProfile
                            ? Color(red: 0.04, green: 0.52, blue: 1.0).opacity(colorScheme == .dark ? 0.16 : 0.10)
                            : Color.primary.opacity(colorScheme == .dark ? 0.075 : 0.055)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        isCloudProfile
                            ? Color(red: 0.04, green: 0.52, blue: 1.0).opacity(colorScheme == .dark ? 0.28 : 0.22)
                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.10),
                        lineWidth: 1
                    )
            )

        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var footerActionButton: some View {
        switch originTier {
        case .skillVault(.updateAvailable(let ns, let slug, _, let remote)):
            Button {
                Task { _ = await model.vault.pullSkill(namespace: ns, slug: slug, version: remote) }
            } label: {
                Text("↓ \(remote)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor)
                    )
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 0.97))
            .disabled(model.vault.isBusy)
            .help("Pull \(remote) from SkillVault")

        case .skillVault(.localDraft(let ns, _, _)):
            Button {
                Task {
                    _ = await model.vault.publishSkill(
                        skill,
                        targetNamespace: ns,
                        note: "Updated from SkillShelf",
                        force: false,
                        migrateIfLegacy: false
                    )
                }
            } label: {
                Text("↑ Push")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.14), lineWidth: 1)
                    )
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 0.97))
            .disabled(model.vault.isBusy)
            .help("Push local edits to SkillVault")

        case .trackedExternal(_, _, true, true, let extId?, let vaultId):
            Button {
                Task { _ = await model.vault.applyExternalSkillUpdate(id: extId, vaultId: vaultId ?? skill.name) }
            } label: {
                Text("↓ Update")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor)
                    )
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 0.97))
            .disabled(model.vault.isBusy)
            .help("Update \(vaultId ?? skill.name) in SkillVault Cloud Profile")

        case .unsavedLocal where model.canAddLocalSkillToVault(skill):
            addToVaultCornerButton(emphasized: isHovered || isAddHovering)

        default:
            EmptyView()
        }
    }

    private func addToVaultCornerButton(emphasized: Bool) -> some View {
        let isVendorCopy = model.builtInOrPluginSubtitle(for: skill) != nil
        let idleTitle = isVendorCopy ? "Copy to Vault" : "Add to Vault"
        let busyTitle = isVendorCopy ? "Copying…" : "Adding…"
        let skyTint = colorScheme == .dark
            ? Color(red: 0.44, green: 0.78, blue: 1.0)
            : Color(red: 0.04, green: 0.44, blue: 0.88)

        return Button {
            triggerAddToVault()
        } label: {
            HStack(spacing: 4.5) {
                if isAddingToVault {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(emphasized ? skyTint : Color.secondary)
                }
                Text(isAddingToVault ? busyTitle : idleTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(emphasized ? skyTint : Color.secondary)
            }
            .fixedSize()
            .padding(.horizontal, 8.5)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(
                        emphasized
                            ? Color(red: 0.04, green: 0.52, blue: 1.0).opacity(colorScheme == .dark ? 0.16 : 0.10)
                            : Color.primary.opacity(colorScheme == .dark ? 0.045 : 0.035)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        emphasized
                            ? Color(red: 0.04, green: 0.52, blue: 1.0).opacity(colorScheme == .dark ? 0.34 : 0.28)
                            : Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.08),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(TactilePressButtonStyle(pressedScale: 0.97))
        .disabled(model.vault.isBusy || isAddingToVault)
        .onHover { hovering in
            withAnimation(SkillemetryMotion.hover) {
                isAddHovering = hovering
            }
        }
        .help(
            model.vault.isSignedIn
                ? (isVendorCopy
                    ? "Copy \(skill.name) to SkillVault (keeps the original built-in untouched and flags future updates)"
                    : "Add \(skill.name) to SkillVault")
                : "Sign in to SkillVault to sync \(skill.name)"
        )
    }

    private func triggerAddToVault() {
        guard model.vault.isSignedIn else {
            model.vault.showingSetupSheet = true
            return
        }
        guard !isAddingToVault else { return }
        isAddingToVault = true
        Task {
            defer { isAddingToVault = false }
            if case .unsavedLocal = originTier {
                _ = await model.vault.publishSkill(skill, note: "Added from SkillShelf")
            }
        }
    }

    private var cardFill: Color {
        if colorScheme == .dark {
            if isSelected { return Color(white: 0.225) }
            if isManagedCard {
                return Color(white: isHovered ? 0.205 : 0.174)
            }
            return Color(white: isHovered ? 0.162 : 0.132)
        }
        if isManagedCard {
            return Color.white
        }
        return Color(white: isHovered ? 0.985 : 0.968)
    }

    private var cardBorderColor: Color {
        if isSelected { return Color.accentColor }
        if isManagedCard {
            return Color.primary.opacity(isHovered ? 0.22 : (colorScheme == .dark ? 0.12 : 0.11))
        }
        return Color.primary.opacity(isHovered ? 0.11 : 0.045)
    }
}
