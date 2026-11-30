import SwiftUI
import SkillShelfCore

/// CodexBar-inspired anchored Topbar Search + Expandable Quick Look + Alerts Popover hosted inside `NSGlassEffectView`.
struct MenuBarPopoverView: View {
    @Bindable var model: AppModel
    var updates: AppUpdates? = nil
    var onClosePopover: () -> Void = {}
    var onOpenLibrary: () -> Void
    var onOpenLauncher: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var showRawQuickLook: Bool = false
    @State private var copiedPromptFeedback: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var topToggleApps: [DetectedApp] {
        Array(model.primaryHarnesses.prefix(4))
    }

    private var items: [Skill] {
        model.menuFilteredSkills
    }

    private var clampedSelectedIndex: Int {
        guard !items.isEmpty else { return 0 }
        return max(0, min(model.menuSelectedIndex, items.count - 1))
    }

    private var activeRowSkill: Skill? {
        guard !items.isEmpty else { return nil }
        return items[clampedSelectedIndex]
    }

    var body: some View {
        let quickLookSkill = model.menuQuickLookSkill
        let totalWidth = quickLookSkill != nil
            ? DesktopShellCoordinator.expandedMenuSize.width
            : DesktopShellCoordinator.compactMenuSize.width
        let totalHeight = quickLookSkill != nil
            ? DesktopShellCoordinator.expandedMenuSize.height
            : DesktopShellCoordinator.compactMenuSize.height

        HStack(spacing: 0) {
            leftSearchColumn
                .frame(width: DesktopShellCoordinator.compactMenuSize.width)

            if let skill = quickLookSkill {
                Divider()
                quickLookColumn(skill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 6)))
            }
        }
        .animation(
            SkillemetryMotion.easeOut(duration: quickLookSkill != nil ? SkillemetryMotion.panelExpandDuration : SkillemetryMotion.panelCollapseDuration),
            value: quickLookSkill != nil
        )
        .frame(width: totalWidth, height: totalHeight)
        .onAppear {
            isSearchFocused = true
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.space) {
            if model.menuSearchText.isEmpty, let skill = activeRowSkill {
                toggleQuickLook(for: skill)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.rightArrow) {
            if model.menuSearchText.isEmpty, let skill = activeRowSkill, model.menuQuickLookSkillId != skill.id {
                model.menuQuickLookSkillId = skill.id
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.leftArrow) {
            if model.menuSearchText.isEmpty, model.menuQuickLookSkillId != nil {
                model.menuQuickLookSkillId = nil
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.escape) {
            if model.menuQuickLookSkillId != nil {
                model.menuQuickLookSkillId = nil
            } else {
                onClosePopover()
            }
            return .handled
        }
    }

    private func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let next = (clampedSelectedIndex + delta + items.count) % items.count
        model.menuSelectedIndex = next
        if model.menuQuickLookSkillId != nil {
            model.menuQuickLookSkillId = items[next].id
        }
    }

    private func toggleQuickLook(for skill: Skill) {
        if let idx = items.firstIndex(where: { $0.id == skill.id }) {
            model.menuSelectedIndex = idx
        }
        if model.menuQuickLookSkillId == skill.id {
            model.menuQuickLookSkillId = nil
        } else {
            model.menuQuickLookSkillId = skill.id
        }
    }

    private func openSkillInFullWindow(_ skill: Skill) {
        if model.sidebarSelection == .attention {
            model.sidebarSelection = .all
        }
        model.selectedSkillId = skill.id
        model.isInspectorPresented = true
        onOpenLibrary()
    }

    // MARK: - Left Compact Column (436pt)

    private var leftSearchColumn: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()

            searchField
            Divider()

            if !model.issues.isEmpty || !model.recentActivities.isEmpty {
                alertsAndRecentSection
                Divider()
            }

            if let sets = model.state.skillSets, !sets.isEmpty {
                skillSetsStrip(sets)
                Divider()
            }

            skillsList
            Divider()

            if let updates {
                if case .available = updates.status {
                    Button { updates.performAction() } label: {
                        Label(updates.title, systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("skillshelf.installUpdate")
                    .buttonStyle(.borderedProminent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                } else if case .failed(let message) = updates.status {
                    Text(message).font(.caption).padding(.horizontal, 12).padding(.vertical, 4)
                } else if updates.status == .installing {
                    Text(updates.title).font(.caption).padding(.vertical, 5)
                }
            }

            footerSection
        }
    }

    private var headerSection: some View {
        HStack(spacing: 9) {
            FlightNodeAppIconView(size: 26)

            VStack(alignment: .leading, spacing: 1) {
                Text("SkillShelf")
                    .font(.headline)
                    .lineLimit(1)
                Text(model.syncProgress ?? model.pendingMutation ?? (model.isScanning ? model.rescanActionTitle : "\(model.uniqueSkillCount) skills · \(model.scanResult.summary.totalApps) harnesses"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .layoutPriority(0)

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button {
                    Task { await model.refreshScan(reason: .manual) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isScanning || model.isSyncing)
                .accessibilityLabel(model.rescanActionTitle)
                .help(model.rescanActionHelp)

                Button {
                    model.syncNow()
                } label: {
                    Label(model.syncActionTitle, systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(!model.canMutateLibrary || model.isFindingSkills)
                .help(model.syncActionHelp)

                Button {
                    model.isMenuPinned.toggle()
                } label: {
                    Image(systemName: model.isMenuPinned ? "pin.fill" : "pin")
                        .foregroundStyle(model.isMenuPinned ? Color.accentColor : Color.primary)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(model.isMenuPinned ? "Pinned — stays floating over other apps" : "Pin popover open above other apps")

                Button {
                    onOpenLibrary()
                } label: {
                    Label("Window", systemImage: "macwindow")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open full SkillShelf Window (⌘⇧L)")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            TextField("Search skills, harnesses, or folders…", text: $model.menuSearchText)
                .textFieldStyle(.plain)
                .font(.callout)
                .focused($isSearchFocused)
                .onSubmit {
                    if let skill = activeRowSkill {
                        openSkillInFullWindow(skill)
                    }
                }

            if !model.menuSearchText.isEmpty {
                Button {
                    model.menuSearchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if let skill = activeRowSkill {
                Button {
                    toggleQuickLook(for: skill)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: model.menuQuickLookSkillId == skill.id ? "sidebar.right" : "eye")
                            .font(.caption2)
                        Text(model.menuQuickLookSkillId == skill.id ? "Hide" : "Look")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(model.menuQuickLookSkillId == skill.id ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .help("Toggle Quick Look preview (Space)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var alertsAndRecentSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    let expanding = !model.isMenuFeedExpanded
                    withAnimation(SkillemetryMotion.disclosure(expanding: expanding, reduceMotion: reduceMotion)) {
                        model.isMenuFeedExpanded = expanding
                    }
                } label: {
                    HStack(spacing: 7) {
                        if !model.issues.isEmpty {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                            Text("\(model.issues.count) Flagged")
                                .font(.caption.weight(.semibold))
                            if !model.recentActivities.isEmpty {
                                Text("· \(model.recentActivities.count) Recent")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Image(systemName: "bell.fill")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                            Text("\(model.recentActivities.count) Recent")
                                .font(.caption.weight(.medium))
                        }

                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(model.isMenuFeedExpanded ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactilePressButtonStyle())

                Spacer()

                if !model.issues.isEmpty {
                    Button("Triage") {
                        model.sidebarSelection = .attention
                        onOpenLibrary()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Review flagged drift and broken symlinks in the full window")
                }

                if model.isMenuFeedExpanded && !model.recentActivities.isEmpty {
                    Button("Clear") {
                        model.clearRecentActivities()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(!model.issues.isEmpty ? Color.orange.opacity(0.10) : Color.primary.opacity(0.03))

            if model.isMenuFeedExpanded {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.issues.prefix(3)) { issue in
                            Button {
                                model.sidebarSelection = .attention
                                model.selectedIssueId = issue.id
                                onOpenLibrary()
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 0.5) {
                                        Text("\(issue.name) · \(issue.typeLabel)")
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Text(issue.summary)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.up.forward.square")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(model.recentActivities) { item in
                            Button {
                                if let slug = item.skillSlug {
                                    model.openMenuQuickLook(forSlug: slug)
                                } else {
                                    if item.kind == .issue {
                                        model.sidebarSelection = .attention
                                    }
                                    onOpenLibrary()
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: activitySymbol(item.kind))
                                        .font(.caption2)
                                        .foregroundStyle(item.kind == .issue ? Color.orange : Color.accentColor)
                                    VStack(alignment: .leading, spacing: 0.5) {
                                        Text(item.title)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        Text(item.subtitle)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(item.timestamp, style: .time)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                }
                .frame(maxHeight: 132)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func activitySymbol(_ kind: MenuActivityKind) -> String {
        switch kind {
        case .issue: return "exclamationmark.triangle.fill"
        case .newSkill: return "sparkles"
        case .sync: return "arrow.triangle.2.circlepath"
        case .scan: return "bolt.horizontal.fill"
        }
    }

    private func skillSetsStrip(_ sets: [SkillSet]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sets) { set in
                    Button {
                        model.syncNow(setId: set.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "shippingbox.fill")
                                .font(.caption2)
                            Text(set.name)
                                .font(.caption.weight(.medium))
                            Text("\(set.skillSlugs.count)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Sync '\(set.name)' across its target apps")
                    .contextMenu {
                        Button("Sync '\(set.name)'") {
                            model.syncNow(setId: set.id)
                        }
                        Button("Reveal Drop Folder") {
                            model.store.revealInFinder(set.exportDir ?? "~/.skillemetry/exports/sets/\(set.id)")
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
    }

    private var skillsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    if items.isEmpty && model.isFindingSkills {
                        ProgressView("Finding skills…")
                            .padding(.vertical, 24)
                    } else if items.isEmpty {
                        ContentUnavailableView.search(text: model.menuSearchText)
                            .padding(.vertical, 24)
                    } else {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, skill in
                            menuSkillRow(skill, index: idx)
                                .id(skill.id)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .onChange(of: model.menuSelectedIndex) { _, newIdx in
                if newIdx >= 0, newIdx < items.count {
                    proxy.scrollTo(items[newIdx].id, anchor: .center)
                }
            }
        }
    }

    private func menuSkillRow(_ skill: Skill, index: Int) -> some View {
        let isQuickLooking = model.menuQuickLookSkillId == skill.id
        let isKeyboardHighlighted = index == clampedSelectedIndex

        return HStack(spacing: 8) {
            Button {
                toggleQuickLook(for: skill)
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(skill.name)
                            .font(.callout.weight(isQuickLooking ? .semibold : .medium))
                            .lineLimit(1)
                        if skill.hasAttention {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    Text(skill.store.label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 1))
            .accessibilityAddTraits(isQuickLooking ? .isSelected : [])

            HStack(spacing: 4) {
                if model.isSkillMutationPending(skill) { SkillMutationProgress() }
                ForEach(topToggleApps) { app in
                    let isOn = model.isSkillEnabled(skill, in: app.key)
                    Button {
                        model.requestToggleSkillApp(skill, appKey: app.key, requireConfirmationOnDisable: false)
                    } label: {
                        BrandIconView(appKey: app.key, size: 12)
                            .frame(width: 24, height: 22)
                            .foregroundStyle(isOn ? Color.white : Color.secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isOn ? Color.accentColor : Color.secondary.opacity(0.14))
                            )
                    }
                    .buttonStyle(TactilePressButtonStyle())
                    .disabled(!model.canMutateLibrary)
                    .help("\(app.label): \(isOn ? "Active" : "Disabled")")
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isQuickLooking
                        ? Color.accentColor.opacity(0.15)
                        : (isKeyboardHighlighted ? Color.primary.opacity(0.075) : Color.primary.opacity(0.03))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isQuickLooking ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .contextMenu {
            Button(isQuickLooking ? "Hide Quick Look" : "Quick Look") {
                toggleQuickLook(for: skill)
            }
            Button("Open in Window") {
                openSkillInFullWindow(skill)
            }
            Divider()
            Button("Copy Prompt") {
                model.copyToPasteboard(skill.prompt, label: "Prompt")
            }
            Button("Reveal in Finder") {
                model.store.revealInFinder(skill.realPath)
            }
        }
    }

    private var footerSection: some View {
        HStack(spacing: 10) {
            Toggle(
                "Auto-Sync",
                isOn: Binding(
                    get: { model.autoSyncWatcherEnabled },
                    set: { model.setAutoSyncWatcher($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.caption)
            .help("Automatically sync saved Skill Sets when local skill files change")
            .disabled(!model.canMutateLibrary)

            Toggle(
                "Alerts",
                isOn: Binding(
                    get: { model.notificationsEnabled },
                    set: { model.setNotificationsEnabled($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.caption)
            .help("macOS notifications for new skills and flagged drift or broken links")
            .disabled(!model.canMutateLibrary)

            Toggle(
                "Login",
                isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                )
            )
            .toggleStyle(.switch)
            .controlSize(.mini)
            .font(.caption)
            .help("Start SkillShelf quietly in the menu bar when you log in")
            .disabled(model.isChangingLaunchAtLogin)

            Spacer(minLength: 4)

            if let updates {
                Button { updates.performAction() } label: {
                    Image(systemName: updates.status == .current ? "checkmark.circle" : "arrow.down.circle")
                }
                .buttonStyle(.plain)
                .disabled(!updates.enabled)
                .accessibilityLabel(updates.title)
                .help(updates.title + " — " + updates.hint)
            }

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Right Expandable Quick Look Pane

    private func quickLookColumn(_ skill: Skill) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(skill.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(skill.store.label) · \(PathUtils.formatBytes(skill.sizeBytes))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Picker("", selection: $showRawQuickLook) {
                    Text("Preview").tag(false)
                    Text("Raw").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 112)

                Button {
                    model.menuQuickLookSkillId = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close Quick Look (Esc)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            HStack(spacing: 6) {
                Button {
                    model.copyToPasteboard(skill.prompt, label: "Prompt")
                    copiedPromptFeedback = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.2))
                        copiedPromptFeedback = false
                    }
                } label: {
                    Label(
                        copiedPromptFeedback ? "Copied" : "Copy Prompt",
                        systemImage: copiedPromptFeedback ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    model.store.revealInFinder(skill.realPath)
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 4)

                Button {
                    openSkillInFullWindow(skill)
                } label: {
                    Label("Open in Window", systemImage: "macwindow")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    if model.isSkillMutationPending(skill) { SkillMutationProgress() }
                    ForEach(model.primaryHarnesses.prefix(10)) { app in
                        let enabled = model.isSkillEnabled(skill, in: app.key)
                        Button {
                            model.requestToggleSkillApp(skill, appKey: app.key, requireConfirmationOnDisable: false)
                        } label: {
                            HStack(spacing: 4) {
                                BrandIconView(appKey: app.key, size: 11)
                                Text(app.label)
                                    .font(.caption2.weight(.medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(enabled ? Color.white : Color.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(enabled ? Color.accentColor : Color.secondary.opacity(0.14))
                            )
                        }
                        .buttonStyle(TactilePressButtonStyle())
                        .disabled(!model.canMutateLibrary)
                        .help("\(enabled ? "Disable" : "Enable") in \(app.label)")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if showRawQuickLook {
                        Text(skill.prompt.isEmpty ? "SKILL.md content is empty." : skill.prompt)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        MarkdownDocumentView(source: skill.prompt)
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
