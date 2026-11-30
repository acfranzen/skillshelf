import SwiftUI
import SkillShelfCore

/// Pure macOS 26 Tahoe `NavigationSplitView` supporting Apple Shortcuts-style Cards Gallery (+ native trailing `.inspector`), 3-Column Master-Detail List, and `Table` Harness Matrix.
struct LibraryWindowView: View {
    @Bindable var model: AppModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isInspectorOverlayPresented: Bool {
        model.isInspectorPresented && model.sidebarSelection != .attention && model.browserLayoutMode != .list && model.selectedSkill != nil
    }

    var body: some View {
        Group {
            if model.sidebarSelection == .attention {
                // 3-Column Flagged Triage Master-Detail
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarList
                        .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
                } content: {
                    middleContentColumn
                        .navigationSplitViewColumnWidth(min: 330, ideal: 370, max: 450)
                        .navigationTitle(model.navigationHeadline.title)
                        .navigationSubtitle(model.navigationHeadline.subtitle)
                        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search skills")
                } detail: {
                    detailInspectorColumn
                        .navigationSplitViewColumnWidth(min: 430, ideal: 560)
                        .toolbar { windowToolbarContent }
                }
            } else if model.browserLayoutMode == .cards {
                // 2-Column Full-Width Apple Shortcuts-Style Cards Gallery
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarList
                        .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
                } detail: {
                    cardsGalleryColumn
                        .navigationTitle(model.navigationHeadline.title)
                        .navigationSubtitle(model.navigationHeadline.subtitle)
                        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search skills")
                        .toolbar { windowToolbarContent }
                }
            } else if model.browserLayoutMode == .matrix {
                // 2-Column Full-Width Cross-Harness Native `Table`
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarList
                        .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
                } detail: {
                    matrixContentColumn
                        .navigationTitle(model.navigationHeadline.title)
                        .navigationSubtitle(model.navigationHeadline.subtitle)
                        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search skills")
                        .toolbar { windowToolbarContent }
                }
            } else {
                // 3-Column Master-Detail List Mode
                NavigationSplitView(columnVisibility: $columnVisibility) {
                    sidebarList
                        .navigationSplitViewColumnWidth(min: 205, ideal: 225, max: 260)
                } content: {
                    middleContentColumn
                        .navigationSplitViewColumnWidth(min: 340, ideal: 380, max: 460)
                        .navigationTitle(model.navigationHeadline.title)
                        .navigationSubtitle(model.navigationHeadline.subtitle)
                        .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search skills")
                } detail: {
                    detailInspectorColumn
                        .navigationSplitViewColumnWidth(min: 430, ideal: 560)
                        .toolbar { windowToolbarContent }
                }
            }
        }
        .onChange(of: model.selectedSkillId) { _, newValue in
            if model.browserLayoutMode == .matrix && newValue != nil {
                // Keep matrix selection synced cleanly
            }
        }
        // In-window GPU-composited modal overlays (replaces macOS AppKit `.sheet()` slow linear fade/scale)
        .overlay {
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
                }
            }
        }
        .overlay {
            FastModalHost(
                isPresented: model.showingSkillSetSheet,
                maxWidth: 580,
                maxHeight: 620,
                onDismiss: { model.showingSkillSetSheet = false }
            ) {
                SkillSetModalSheet(
                    model: model,
                    existing: model.editingSkillSet,
                    initialSlugs: model.initialSlugsForNewSet,
                    onDismiss: { model.showingSkillSetSheet = false }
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
                maxWidth: 960,
                maxHeight: 600,
                onDismiss: { model.activeDiffContext = nil }
            ) { ctx in
                SkillDiffInspectorSheet(context: ctx, model: model) {
                    model.activeDiffContext = nil
                }
            }
        }
        .overlay {
            // Keyboard-initiated ⌘K Quick Jump: instant (0ms) — never animate 100+/day command palettes
            FastModalHost(
                isPresented: model.showingCommandK,
                isInstant: true,
                maxWidth: 560,
                maxHeight: 400,
                onDismiss: { model.showingCommandK = false }
            ) {
                CommandKModalSheet(model: model) {
                    model.showingCommandK = false
                }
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
    }

    // MARK: - Column 1: Native macOS 26 Floating Liquid Glass Sidebar

    var sidebarList: some View {
        List(selection: $model.sidebarSelection) {
            Section {
                Label("All Skills", systemImage: "square.grid.2x2")
                    .badge(model.uniqueSkillCount)
                    .tag(SidebarSelection.all)

                Label {
                    Text("Flagged")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(model.issues.isEmpty ? Color.secondary : Color.orange)
                }
                .badge(model.issues.count)
                .tag(SidebarSelection.attention)
            }

            Section("Skill Sets") {
                let sets = model.state.skillSets ?? []
                if sets.isEmpty {
                    Button {
                        model.editingSkillSet = nil
                        model.initialSlugsForNewSet = []
                        model.showingSkillSetSheet = true
                    } label: {
                        Label("New Skill Set…", systemImage: "plus.circle")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    ForEach(sets) { set in
                        Label(set.name, systemImage: "shippingbox")
                            .badge(set.skillSlugs.count)
                            .tag(SidebarSelection.set(set.id))
                            .contextMenu {
                                Button("Sync Set") { model.syncNow(setId: set.id) }
                                Button("Edit Set…") {
                                    model.editingSkillSet = set
                                    model.showingSkillSetSheet = true
                                }
                                Button("Reveal Drop Folder") {
                                    model.store.revealInFinder(set.exportDir ?? "~/.skillemetry/exports/sets/\(set.id)")
                                }
                                Button("Save Export Script (.py)…") {
                                    model.saveSetInstallerViaDialog(set)
                                }
                                Button("Save Export Archive (.zip)…") {
                                    model.saveExportZipViaDialog(
                                        sourceZipTildePath: set.exportZip ?? "~/.skillemetry/exports/sets/\(set.id).zip",
                                        suggestedFilename: "\(set.id)-skills.zip"
                                    )
                                }
                                Divider()
                                Button("Delete Set", role: .destructive) {
                                    model.deleteSkillSet(set)
                                }
                            }
                    }
                }
            }

            Section("Harnesses") {
                ForEach(model.primaryHarnesses) { app in
                    let subStores = model.appStoreBreakdown(for: app.key)
                    if subStores.count > 1 {
                        DisclosureGroup {
                            ForEach(subStores) { sub in
                                Label(sub.label, systemImage: sub.key == "shared" ? "tray.full" : "folder")
                                    .badge(sub.active)
                                    .tag(SidebarSelection.app(app.key, subStoreKey: sub.key))
                            }
                        } label: {
                            Label {
                                Text(app.label)
                            } icon: {
                                BrandIconView(appKey: app.key, size: 14)
                            }
                            .badge(app.activeCount)
                            .tag(SidebarSelection.app(app.key, subStoreKey: nil))
                        }
                        .contextMenu {
                            harnessContextMenu(app)
                        }
                    } else {
                        Label {
                            Text(app.label)
                        } icon: {
                            BrandIconView(appKey: app.key, size: 14)
                        }
                        .badge(app.activeCount)
                        .tag(SidebarSelection.app(app.key, subStoreKey: nil))
                        .contextMenu {
                            harnessContextMenu(app)
                        }
                    }
                }
            }

            if !model.detectedRepos.isEmpty {
                Section("Repositories") {
                    ForEach(model.detectedRepos) { repo in
                        if repo.harnesses.count > 1 {
                            DisclosureGroup {
                                ForEach(repo.harnesses) { h in
                                    Label {
                                        Text(h.label)
                                    } icon: {
                                        BrandIconView(appKey: h.harnessKey, size: 13)
                                    }
                                    .badge(h.skillCount)
                                    .tag(SidebarSelection.repo(repo.id, harnessKey: h.harnessKey))
                                }
                            } label: {
                                Label(repo.name, systemImage: "folder")
                                    .badge(repo.skillCount)
                                    .tag(SidebarSelection.repo(repo.id, harnessKey: nil))
                            }
                        } else {
                            Label(repo.name, systemImage: "folder")
                                .badge(repo.skillCount)
                                .tag(SidebarSelection.repo(repo.id, harnessKey: nil))
                        }
                    }
                }
            }

            Section("Locations") {
                ForEach(model.hierarchicalStores) { st in
                    Label(st.label, systemImage: st.key == "shared" ? "tray.full" : "folder")
                        .badge(st.count)
                        .tag(SidebarSelection.store(st.key))
                        .contextMenu {
                            Button("Reveal in Finder") {
                                model.store.revealInFinder(st.path)
                            }
                        }
                }
            }
        }
        .listStyle(.sidebar)
    }

    @ViewBuilder
    private func harnessContextMenu(_ app: DetectedApp) -> some View {
        Button("Reveal Skills Folder") {
            model.store.revealInFinder(app.path)
        }
        if (model.state.customHarnesses ?? []).contains(where: { $0.key == app.key }) {
            Divider()
            Button("Remove Custom Override", role: .destructive) {
                model.removeCustomHarness(key: app.key)
            }
        }
    }

    // MARK: - Native macOS 26 Floating Liquid Glass Toolbar

    @ToolbarContentBuilder
    private var windowToolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            if model.sidebarSelection != .attention {
                Picker("View", selection: $model.browserLayoutMode) {
                    Label("Cards", systemImage: "square.grid.2x2").tag(BrowserLayoutMode.cards)
                    Label("List", systemImage: "list.bullet").tag(BrowserLayoutMode.list)
                    Label("Matrix", systemImage: "tablecells").tag(BrowserLayoutMode.matrix)
                }
                .pickerStyle(.segmented)
                .help("Switch between Cards, List, and Harness Matrix")
            }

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
                        get: { model.state.syncSettings?.autoSyncWatcher ?? false },
                        set: { model.setAutoSyncWatcher($0) }
                    )
                )
                Button(model.isCheckingSkillsShUpdates ? "Checking skills.sh Updates…" : "Check for skills.sh Updates") {
                    Task { await model.checkSkillsShUpdates() }
                }
                .disabled(!model.canEditSkillVersions)

                Button(model.isSelectingSkills ? "Finish Selecting Skills" : "Select Multiple Skills…") {
                    model.isSelectingSkills.toggle()
                    if !model.isSelectingSkills { model.selectedSkillSlugs.removeAll() }
                }
            } label: {
                Label("Options", systemImage: "line.3.horizontal.decrease.circle")
            }
            .help("Sort and Sync Options")

            Menu {
                Button {
                    model.editingSkillSet = nil
                    model.initialSlugsForNewSet = Array(model.selectedSkillSlugs)
                    model.showingSkillSetSheet = true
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

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .automatic) {
            Button {
                Task { await model.refreshScan(reason: .manual) }
            } label: {
                Label(model.rescanActionTitle, systemImage: "arrow.clockwise")
            }
            .labelStyle(.titleAndIcon)
            .disabled(model.isScanning)
            .help(model.rescanActionHelp)
        }

        ToolbarSpacer(.fixed)

        ToolbarItem(placement: .automatic) {
            Button {
                model.syncNow()
            } label: {
                Label(model.syncActionTitle, systemImage: "arrow.triangle.2.circlepath")
            }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.glassProminent)
            .disabled(model.isSyncing)
            .help(model.syncActionHelp)
        }

        if model.sidebarSelection != .attention && (model.browserLayoutMode == .cards || model.browserLayoutMode == .matrix) {
            ToolbarSpacer(.fixed)

            ToolbarItem(placement: .automatic) {
                Button {
                    model.isInspectorPresented.toggle()
                } label: {
                    Label("Inspect", systemImage: "doc.text.magnifyingglass")
                }
                .labelStyle(.titleAndIcon)
                .disabled(model.selectedSkill == nil)
                .help(model.inspectActionHelp)
            }
        }
    }

    // MARK: - Apple Shortcuts-Style Multi-Column Cards Gallery

    var cardsGalleryColumn: some View {
        let grouped = model.groupedBrowserContent
        let gridColumns = [GridItem(.adaptive(minimum: 380, maximum: 520), spacing: 22)]

        return VStack(spacing: 0) {
            statusBannersBar

            if grouped.packs.isEmpty && grouped.standalone.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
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
                                                    let activeHarnesses: [MergedHarnessBadge] = sk.apps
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

    @ViewBuilder
    private var trailingSkillInspector: some View {
        if let skill = model.selectedSkill {
            SkillDetailPane(model: model, skill: skill)
        } else {
            ContentUnavailableView(
                "Select a Skill",
                systemImage: "sparkles",
                description: Text("Click any skill card to inspect SKILL.md and configure harnesses.")
            )
        }
    }

    // MARK: - Column 2: Master List Mode (Skills or Flagged Issues)

    @ViewBuilder
    private var middleContentColumn: some View {
        VStack(spacing: 0) {
            statusBannersBar

            if model.sidebarSelection == .attention {
                FlaggedIssuesListColumn(model: model)
            } else {
                skillsMasterList
            }
        }
    }

    @ViewBuilder
    private var statusBannersBar: some View {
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

        if let summary = model.lastSyncSummary {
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

    private var skillsMasterList: some View {
        let grouped = model.groupedBrowserContent
        return List(selection: $model.selectedSkillId) {
            if grouped.packs.isEmpty && grouped.standalone.isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            } else {
                ForEach(grouped.packs) { pack in
                    Section {
                        ForEach(pack.skills) { skill in
                            skillMasterRow(
                                skill: skill,
                                locationCount: 1,
                                hasDrift: skill.apps.contains { $0.drifted == true },
                                repoInfo: nil
                            )
                            .tag(skill.id)
                        }
                    } header: {
                        HStack {
                            Label(pack.label, systemImage: "shippingbox.fill")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            let anyOn = pack.skills.contains { sk in sk.apps.contains { $0.enabled && $0.kind != .broken } }
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { anyOn },
                                    set: { _ in model.requestTogglePack(pack) }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                        }
                    }
                }

                Section(grouped.packs.isEmpty ? "Skills" : "Standalone") {
                    ForEach(grouped.standalone) { item in
                        skillMasterRow(
                            skill: item.skill,
                            locationCount: item.variants.count,
                            hasDrift: item.hasDrift,
                            repoInfo: item.repoInfo
                        )
                        .tag(item.skill.id)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private func skillMasterRow(
        skill: Skill,
        locationCount: Int,
        hasDrift: Bool,
        repoInfo: SkillRepoInfo?
    ) -> some View {
        let hasActiveApp = skill.apps.contains { $0.enabled && $0.kind != .broken }
        let isOn = hasActiveApp || (repoInfo?.harnesses.isEmpty == false)
        let isSelectedForBatch = model.selectedSkillSlugs.contains(skill.slug)
        let subtitleBase = repoInfo?.path ?? skill.store.label
        let subtitle = locationCount > 1 ? "\(subtitleBase) · \(locationCount) copies" : subtitleBase

        return HStack(spacing: 10) {
            if model.isSelectingSkills {
                Toggle(
                    "",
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

            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.10))
                    .frame(width: 24, height: 24)

                if let appKey = skill.store.appKey {
                    BrandIconView(appKey: appKey, size: 13)
                        .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                } else if skill.store.key == "shared" {
                    BrandIconView(appKey: "skills.sh", size: 12)
                        .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                } else {
                    Image(systemName: repoInfo != nil ? "folder.fill" : "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(skill.name)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)

                    if hasDrift {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .help("Copies have drifted")
                    }
                }

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Toggle(
                "",
                isOn: Binding(
                    get: { hasActiveApp },
                    set: { _ in model.requestToggleSkillMaster(skill) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
        .padding(.vertical, 3)
        .contextMenu {
            skillContextMenu(skill)
        }
    }

    @ViewBuilder
    fileprivate func skillContextMenu(_ skill: Skill) -> some View {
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
        ForEach(model.primaryHarnesses.prefix(8)) { app in
            let enabled = model.isSkillEnabled(skill, in: app.key)
            Button("\(enabled ? "Disable" : "Enable") in \(app.label)") {
                model.requestToggleSkillApp(skill, appKey: app.key)
            }
        }
        Divider()
        Button("Delete Skill…", role: .destructive) {
            model.requestDeleteSkill(skill)
        }
    }

    // MARK: - Column 3: Detail / Inspector Column (List & Flagged Modes)

    @ViewBuilder
    private var detailInspectorColumn: some View {
        if model.sidebarSelection == .attention {
            if let issue = model.selectedIssue {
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
        pack.skills.filter { sk in sk.apps.contains { $0.enabled && $0.kind != .broken } }.count
    }

    private var anyOn: Bool {
        activeSkillCount > 0
    }

    var body: some View {
        HStack(alignment: .center, spacing: 15) {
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

            Toggle(
                "",
                isOn: Binding(
                    get: { anyOn },
                    set: { _ in onTogglePack() }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.regular)
            .fixedSize()
        }
        .padding(isEmbeddedHeader ? 6 : 22)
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
        .onTapGesture {
            onToggleExpand()
        }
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
            }
            Divider()
            Button("Save Export Script (.py)…") {
                model.savePackInstallerViaDialog(pack)
            }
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

private struct NativeSkillCard: View {
    @Bindable var model: AppModel
    let skill: Skill
    let summaryText: String
    let activeHarnesses: [MergedHarnessBadge]
    let locationCount: Int
    let hasDrift: Bool
    let repoInfo: SkillRepoInfo?

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered: Bool = false

    private var hasActiveApp: Bool {
        skill.apps.contains { $0.enabled && $0.kind != .broken }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Card Header: Icon + Full Title + Optional Scope/Drift Pill + Master Toggle
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(isOn ? Color.accentColor.gradient : Color.secondary.opacity(0.18).gradient)
                        .frame(width: 44, height: 44)

                    if let appKey = skill.store.appKey {
                        BrandIconView(appKey: appKey, size: 19)
                            .foregroundStyle(isOn ? .white : .secondary)
                    } else if model.cachedVersionSummary(for: skill)?.provenance.kind == .skillsSh || skill.store.key == "shared" {
                        BrandIconView(appKey: "skills.sh", size: 18)
                            .foregroundStyle(isOn ? .white : .secondary)
                    } else {
                        Image(systemName: repoInfo != nil ? "folder.fill" : "sparkles")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(isOn ? .white : .secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 3.5) {
                    Text(skill.name)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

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
                    }
                    if let version = model.cachedVersionSummary(for: skill), version.provenance.kind == .skillsSh {
                        Text(version.isForkedFromSkillsSh ? "skills.sh fork" : version.statusBadgeText)
                            .font(.caption)
                            .foregroundStyle(version.state == .updateAvailable ? Color.accentColor : Color.secondary)
                            .lineLimit(1)
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: 8)

                if model.isSelectingSkills {
                    Toggle(
                        "",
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
                } else {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { hasActiveApp },
                            set: { _ in model.requestToggleSkillMaster(skill) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.regular)
                    .fixedSize()
                }
            }

            // Concise 3-Line Human Summary (stripped of verbose trigger boilerplate)
            Text(summaryText)
                .font(.system(size: 14.5))
                .foregroundStyle(.secondary)
                .lineSpacing(3.5)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)

            // Clean Footer: Active Harness Badges Only (matching Web card layout, zero pill truncation)
            HStack(spacing: 7) {
                if activeHarnesses.isEmpty {
                    Text("Inactive")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                } else {
                    let visibleCount = activeHarnesses.count > 3 ? 3 : activeHarnesses.count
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

                Spacer(minLength: 4)
            }
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor : Color.primary.opacity(isHovered ? 0.18 : 0.08),
                    lineWidth: isSelected ? 2 : 1
                )
        )
        .shadow(color: colorScheme == .light ? .black.opacity(0.04) : .clear, radius: 7, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            if model.selectedSkillId == skill.id && model.isInspectorPresented {
                model.isInspectorPresented = false
            } else {
                model.selectedSkillId = skill.id
                model.isInspectorPresented = true
            }
        }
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

    private var cardFill: Color {
        if colorScheme == .dark {
            if isSelected { return Color(white: 0.22) }
            return Color(white: isHovered ? 0.19 : 0.165)
        }
        return Color.white
    }
}
