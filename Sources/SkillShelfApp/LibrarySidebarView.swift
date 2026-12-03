import CoreTransferable
import SkillShelfCore
import SwiftUI
import UniformTypeIdentifiers

struct LibrarySidebarView: View {
    @Bindable var model: AppModel
    @State private var isEditing = false
    @State private var dropTarget: DropTarget?
    @Environment(\.undoManager) private var undoManager

    private struct DropTarget: Equatable {
        let section: SidebarSection
        let isAfter: Bool
    }

    var body: some View {
        List(selection: $model.sidebarSelection) {
            ForEach(model.sidebarSectionOrder) { section in
                let isExpanded = model.isSidebarSectionExpanded(section)
                Section {
                    if isExpanded {
                        content(for: section)
                    }
                } header: {
                    header(for: section, isExpanded: isExpanded)
                }
            }
        }
        .listStyle(.sidebar)
        .sheet(
            isPresented: Binding(
                get: { model.vault.showingAddPackSheet },
                set: { model.vault.showingAddPackSheet = $0 }
            )
        ) {
            AddVaultPackSheet(vault: model.vault) {
                model.vault.showingAddPackSheet = false
            }
        }
        .sheet(
            isPresented: Binding(
                get: { model.vault.showingSetupSheet },
                set: { model.vault.showingSetupSheet = $0 }
            )
        ) {
            VaultGuidedSetupSheet(model: model) {
                model.vault.showingSetupSheet = false
            }
        }
    }

    private func header(for section: SidebarSection, isExpanded: Bool) -> some View {
        HStack(spacing: 5) {
            if isEditing {
                reorderHandle(for: section)
            }
            sectionDisclosure(for: section, isExpanded: isExpanded)
            headerAction(for: section)
                .frame(width: 24, height: 23)
                .padding(.trailing, 13)
        }
        .frame(minHeight: 23)
        .contentShape(Rectangle())
        .accessibilityIdentifier("sidebar-section-\(section.rawValue)")
        .accessibilityLabel(section.title)
        .accessibilityAction(named: Text(isExpanded ? "Collapse Section" : "Expand Section")) {
            model.setSidebarSection(section, expanded: !isExpanded)
        }
        .overlay(alignment: dropTarget?.isAfter == true ? .bottom : .top) {
            if dropTarget?.section == section {
                Capsule().fill(Color.accentColor)
                    .frame(height: 2)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: SidebarSectionDrag.self, isEnabled: isEditing) { items, session in
            dropTarget = nil
            guard isEditing, let item = items.first, let source = SidebarSection(rawValue: item.sectionID),
                  source != section, let sourceIndex = model.sidebarSectionOrder.firstIndex(of: source),
                  let targetIndex = model.sidebarSectionOrder.firstIndex(of: section) else { return }
            let insertionIndex = targetIndex + (session.location.y >= session.size.height / 2 ? 1 : 0)
            model.moveSidebarSection(source, to: insertionIndex - (sourceIndex < insertionIndex ? 1 : 0))
        }
        .onDropSessionUpdated { session in
            if isEditing, session.localSession != nil, session.phase == .entering || session.phase == .active {
                let target = DropTarget(section: section, isAfter: session.location.y >= session.size.height / 2)
                if dropTarget != target { dropTarget = target }
            } else if dropTarget?.section == section {
                dropTarget = nil
            }
        }
    }

    private func sectionDisclosure(for section: SidebarSection, isExpanded: Bool) -> some View {
        Button {
            model.setSidebarSection(section, expanded: !isExpanded)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .frame(width: 11)
                    .accessibilityHidden(true)
                Text(section.title)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel(isExpanded ? "Collapse \(section.title)" : "Expand \(section.title)")
    }

    @ViewBuilder
    private func headerAction(for section: SidebarSection) -> some View {
        switch section {
        case .library:
            if isEditing {
                headerButton("Done Editing Sidebar", symbol: "checkmark") {
                    dropTarget = nil
                    isEditing = false
                }
                .foregroundStyle(Color.accentColor)
            } else {
                Menu {
                    Button("Edit Sidebar", systemImage: "line.3.horizontal") { isEditing = true }
                } label: {
                    Label("Library Options", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Library Options")
            }
        case .skillSets:
            Menu {
                Button("New Skill Set…", systemImage: "shippingbox") {
                    model.presentNewSkillSet()
                }
                Button("Add Shared Skill Set…", systemImage: "icloud.and.arrow.down") {
                    if model.vault.isSignedIn {
                        model.vault.showingAddPackSheet = true
                    } else {
                        model.vault.showingSetupSheet = true
                    }
                }
            } label: {
                Label("Add Skill Set", systemImage: "plus")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("New or Shared Skill Set")
        case .harnesses:
            Menu {
                Button("Add Harness…", systemImage: "cpu") { model.showingAddHarnessSheet = true }
                if !model.hiddenSidebarHarnesses.isEmpty {
                    Divider()
                    Menu("Show in Sidebar") {
                        ForEach(model.hiddenSidebarHarnesses) { harness in
                            Button(harness.label) { model.showSidebarHarness(harness.key) }
                        }
                    }
                }
            } label: {
                Label("Add or Show Harnesses", systemImage: "plus")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add or Show Harnesses")
        case .sources:
            EmptyView()
        case .locations:
            headerButton("Watch Folders…", symbol: "plus") { model.showingWatchFoldersSheet = true }
        }
    }

    private func headerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .frame(width: 21, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
    }

    private func reorderHandle(for section: SidebarSection) -> some View {
        let index = model.sidebarSectionOrder.firstIndex(of: section) ?? 0
        return Image(systemName: "line.3.horizontal")
            .font(.system(size: 10, weight: .medium))
            .frame(width: 18, height: 22)
            .contentShape(Rectangle())
            .draggable(SidebarSectionDrag(sectionID: section.rawValue)) {
                Label(section.title, systemImage: "line.3.horizontal")
                    .padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
            }
            .help("Drag to reorder \(section.title)")
            .contextMenu {
                Button("Move Up") { model.moveSidebarSection(section, to: index - 1) }
                    .disabled(index == 0)
                Button("Move Down") { model.moveSidebarSection(section, to: index + 1) }
                    .disabled(index == model.sidebarSectionOrder.count - 1)
            }
            .accessibilityLabel("Reorder \(section.title)")
            .accessibilityAction(named: Text("Move Up")) { model.moveSidebarSection(section, to: index - 1) }
            .accessibilityAction(named: Text("Move Down")) { model.moveSidebarSection(section, to: index + 1) }
    }

    @ViewBuilder
    private func content(for section: SidebarSection) -> some View {
        switch section {
        case .library:
            Label("All Skills", systemImage: "square.grid.2x2")
                .badge(model.uniqueSkillCount)
                .tag(SidebarSelection.all)
            Label {
                Text("Flagged")
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(model.flaggedBadgeCount == 0 ? Color.secondary : Color.orange)
            }
            .badge(model.flaggedBadgeCount)
            .tag(SidebarSelection.attention)
            Label {
                Text("Discover")
            } icon: {
                BrandIconView(appKey: "skills.sh", size: 13)
            }
            .tag(SidebarSelection.discover)
        case .skillSets:
            let sets = model.state.skillSets ?? []
            let cloudPacks = model.vault.subscribedPacks
            if sets.isEmpty && cloudPacks.isEmpty { emptyRow("No skill sets yet") }
            ForEach(sets) { set in
                Label(set.name, systemImage: "shippingbox")
                    .badge(set.skillSlugs.count)
                    .tag(SidebarSelection.set(set.id))
                    .contextMenu {
                        skillSetMenu(set)
                        Divider()
                        Button("Share via SkillVault") {
                            Task {
                                _ = await model.vault.syncAndShareLocalSkillSet(
                                    set,
                                    allSkills: model.scanResult.skills
                                )
                            }
                        }
                        .disabled(model.vault.isBusy)
                    }
            }
            ForEach(cloudPacks) { pack in
                HStack(spacing: 6) {
                    Label("\(pack.vaultId) · \(pack.pinnedRelease)", systemImage: "icloud.fill")
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if pack.hasUpdate {
                        Button("Update") {
                            Task { await model.vault.updateSubscribedPack(pack.vaultId) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.blue)
                        .controlSize(.mini)
                        .disabled(model.vault.isBusy)
                    }
                }
                .tag(SidebarSelection.vaultPack(pack.vaultId))
                .contextMenu {
                    Button("Copy Share Link") {
                        Task { _ = await model.vault.sharePackToClipboard(pack.vaultId) }
                    }
                    .disabled(model.vault.isBusy)
                    Button("Sync Now") {
                        Task { _ = await model.vault.syncAllPinnedSkills() }
                    }
                    .disabled(model.vault.isBusy)
                    Button("Check for Updates") {
                        Task { await model.vault.updateSubscribedPack(pack.vaultId) }
                    }
                    .disabled(model.vault.isBusy)
                    Divider()
                    Button("Remove from Library", role: .destructive) {
                        if model.sidebarSelection == .vaultPack(pack.vaultId) {
                            model.sidebarSelection = .all
                        }
                        Task { await model.vault.unsubscribePack(pack.vaultId) }
                    }
                    .disabled(model.vault.isBusy)
                }
            }
        case .harnesses:
            let harnesses = model.sidebarHarnesses
            if harnesses.isEmpty { emptyRow("No harnesses shown") }
            ForEach(harnesses) { harness in
                harnessRow(harness)
                    .contextMenu { harnessMenu(harness) }
            }
        case .sources:
            let tierCounts = model.originTierCounts
            let hasVaultSource = model.vault.isSignedIn || tierCounts.vault > 0
            if !hasVaultSource && tierCounts.unsavedLocal == 0 && tierCounts.tracked == 0 && tierCounts.builtIn == 0 {
                emptyRow("No sources yet")
            }
            if hasVaultSource {
                let isVaultSelected = model.sidebarSelection == .vaultCloud
                Label {
                    Text(model.vault.localState.githubRepo ?? "SkillVault")
                } icon: {
                    FlightNodeGlyph(size: 13, color: isVaultSelected ? .white : Color.accentColor)
                }
                .badge(max(model.vault.allProfileSkills.count, tierCounts.vault))
                .tag(SidebarSelection.vaultCloud)
            }
            if tierCounts.unsavedLocal > 0 {
                Label {
                    Text("Custom")
                } icon: {
                    Image(systemName: "pencil.line")
                        .foregroundStyle(.secondary)
                }
                .badge(tierCounts.unsavedLocal)
                .tag(SidebarSelection.unsavedLocal)
            }
            if tierCounts.tracked > 0 {
                Label {
                    Text("Community")
                } icon: {
                    Image(systemName: "globe")
                        .foregroundStyle(.secondary)
                }
                .badge(tierCounts.tracked)
                .tag(SidebarSelection.community)
            }
            if tierCounts.builtIn > 0 {
                Label {
                    Text("Built-in & Plugins")
                } icon: {
                    Image(systemName: "puzzlepiece.extension")
                        .foregroundStyle(.secondary)
                }
                .badge(tierCounts.builtIn)
                .tag(SidebarSelection.builtInAndPlugins)
            }
        case .locations:
            if model.hierarchicalStores.isEmpty {
                emptyRow("No folders yet")
            }
            ForEach(model.hierarchicalStores) { store in
                Label {
                    Text(store.key == "shared" ? "Shared (~/.agents)" : store.label)
                } icon: {
                    Image(systemName: store.key == "shared" ? "tray.full" : "folder")
                }
                .badge(store.count)
                .tag(SidebarSelection.store(store.key))
                .contextMenu {
                    Button("Reveal in Finder") { model.store.revealInFinder(store.path) }
                }
            }
        }
    }

    private func emptyRow(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .selectionDisabled()
    }

    @ViewBuilder
    private func harnessRow(_ harness: DetectedApp) -> some View {
        let subStores = model.appStoreBreakdown(for: harness.key)
        if subStores.count > 1 {
            DisclosureGroup {
                ForEach(subStores) { sub in
                    Label(sub.key == "shared" ? "Shared (~/.agents)" : sub.label, systemImage: sub.key == "shared" ? "tray.full" : "folder")
                        .badge(sub.active)
                        .tag(SidebarSelection.app(harness.key, subStoreKey: sub.key))
                }
            } label: {
                harnessLabel(harness)
            }
        } else {
            harnessLabel(harness)
        }
    }

    private func harnessLabel(_ harness: DetectedApp) -> some View {
        HStack(spacing: 5) {
            Label {
                Text(harness.label)
            } icon: {
                BrandIconView(appKey: harness.key, size: 14)
            }
            if isEditing {
                Spacer(minLength: 0)
                if harness.activeCount > 0 {
                    Text(harness.activeCount, format: .number)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                headerButton("Hide \(harness.label) from Sidebar", symbol: "eye.slash") { hide(harness) }
                    .foregroundStyle(.secondary)
            }
        }
        .badge(isEditing ? 0 : harness.activeCount)
        .tag(SidebarSelection.app(harness.key, subStoreKey: nil))
    }

    @ViewBuilder
    private func skillSetMenu(_ set: SkillSet) -> some View {
        Button("Sync Set") { model.syncNow(setId: set.id) }
            .disabled(!model.canMutateLibrary)
        Button("Edit Set…") {
            model.editingSkillSet = set
            model.showingSkillSetSheet = true
        }
        Button("Reveal Drop Folder") {
            model.store.revealInFinder(set.exportDir ?? "~/.skillemetry/exports/sets/\(set.id)")
        }
        Button("Save Export Script (.py)…") { model.saveSetInstallerViaDialog(set) }
            .disabled(!model.canMutateLibrary)
        Button("Save Export Archive (.zip)…") {
            model.saveExportZipViaDialog(
                sourceZipTildePath: set.exportZip ?? "~/.skillemetry/exports/sets/\(set.id).zip",
                suggestedFilename: "\(set.id)-skills.zip"
            )
        }
        .disabled(!model.canMutateLibrary)
        Divider()
        Button("Delete Set", role: .destructive) { model.deleteSkillSet(set) }
            .disabled(!model.canMutateLibrary)
    }

    @ViewBuilder
    private func harnessMenu(_ harness: DetectedApp) -> some View {
        Button("Reveal Skills Folder") { model.store.revealInFinder(harness.path) }
        Button("Hide from Sidebar") { hide(harness) }
        if (model.state.customHarnesses ?? []).contains(where: { $0.key == harness.key }) {
            Divider()
            Button("Remove Custom Override", role: .destructive) {
                model.removeCustomHarness(key: harness.key)
            }
            .disabled(!model.canMutateLibrary)
        }
    }

    private func hide(_ harness: DetectedApp) {
        model.hideSidebarHarness(harness.key)
        undoManager?.registerUndo(withTarget: model) { model in
            model.showSidebarHarness(harness.key)
        }
        undoManager?.setActionName("Hide \(harness.label) from Sidebar")
    }
}

private struct SidebarSectionDrag: Codable, Transferable {
    let sectionID: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .init(exportedAs: "com.skillemetry.skillshelf.sidebar-section", conformingTo: .data))
            .visibility(.ownProcess)
    }
}
