import AppKit
import SwiftUI
import SkillShelfCore

/// Zero-chrome Spotlight-style skill search surface shared by the Menu Bar popover and `⌘K` Quick Jump.
struct MenuBarPopoverView: View {
    enum Presentation {
        case menuBar
        case commandPalette
    }

    @Bindable var model: AppModel
    var updates: AppUpdates? = nil
    var presentation: Presentation = .menuBar
    var onClosePopover: () -> Void = {}
    var onOpenLibrary: () -> Void
    var onOpenLauncher: () -> Void = {}
    var onOpenSettings: () -> Void = {}

    @State private var localFocusToken: Int = 0
    @State private var showRawQuickLook: Bool = false
    @State private var hoveredSkillId: String? = nil
    @State private var keyboardScrollToken: Int = 0
    @State private var paletteSelectedIndex: Int = 0
    @State private var copiedSkillId: String? = nil
    @State private var copiedResetTask: Task<Void, Never>? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var searchText: String {
        presentation == .menuBar ? model.menuSearchText : model.commandKQuery
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { searchText },
            set: { newValue in
                if presentation == .menuBar {
                    model.menuSearchText = newValue
                } else {
                    model.commandKQuery = newValue
                }
            }
        )
    }

    private var items: [Skill] {
        presentation == .menuBar ? model.menuFilteredSkills : model.commandKMatches.map(\.skill)
    }

    private var selectedIndex: Int {
        get { presentation == .menuBar ? model.menuSelectedIndex : paletteSelectedIndex }
    }

    private func setSelectedIndex(_ index: Int) {
        if presentation == .menuBar {
            model.menuSelectedIndex = index
        } else {
            paletteSelectedIndex = index
        }
    }

    private var quickLookSkillId: String? {
        presentation == .menuBar ? model.menuQuickLookSkillId : model.commandKQuickLookSkillId
    }

    private func setQuickLookSkillId(_ id: String?) {
        if presentation == .menuBar {
            model.menuQuickLookSkillId = id
        } else {
            model.commandKQuickLookSkillId = id
        }
    }

    private var quickLookSkill: Skill? {
        if presentation == .menuBar {
            return model.menuQuickLookSkill
        }
        guard let id = model.commandKQuickLookSkillId else { return nil }
        return items.first(where: { $0.id == id }) ?? model.scanResult.skills.first(where: { $0.id == id })
    }

    private var clampedSelectedIndex: Int {
        guard !items.isEmpty else { return 0 }
        return max(0, min(selectedIndex, items.count - 1))
    }

    private var activeRowSkill: Skill? {
        guard !items.isEmpty else { return nil }
        return items[clampedSelectedIndex]
    }

    var body: some View {
        let activeQuickLook = quickLookSkill
        let totalWidth = activeQuickLook != nil
            ? DesktopShellCoordinator.expandedMenuSize.width
            : DesktopShellCoordinator.compactMenuSize.width
        let totalHeight = activeQuickLook != nil
            ? DesktopShellCoordinator.expandedMenuSize.height
            : DesktopShellCoordinator.compactMenuSize.height

        HStack(spacing: 0) {
            searchColumn
                .frame(width: DesktopShellCoordinator.compactMenuSize.width)

            if let skill = activeQuickLook {
                Divider()
                quickLookColumn(skill)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(x: 8)))
            }
        }
        .animation(
            SkillemetryMotion.easeOut(
                duration: activeQuickLook != nil
                    ? SkillemetryMotion.panelExpandDuration
                    : SkillemetryMotion.panelCollapseDuration
            ),
            value: activeQuickLook != nil
        )
        .frame(
            width: presentation == .menuBar ? totalWidth : nil,
            height: presentation == .menuBar ? totalHeight : nil
        )
        .frame(
            maxWidth: presentation == .commandPalette ? .infinity : nil,
            maxHeight: presentation == .commandPalette ? .infinity : nil
        )
        .onAppear {
            localFocusToken &+= 1
            if presentation == .commandPalette {
                paletteSelectedIndex = 0
                hoveredSkillId = nil
            }
        }
        .onDisappear {
            copiedResetTask?.cancel()
            if presentation == .commandPalette {
                model.commandKQuery = ""
                model.commandKQuickLookSkillId = nil
            }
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
            if searchText.isEmpty, let skill = activeRowSkill {
                toggleQuickLook(for: skill)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.rightArrow) {
            if searchText.isEmpty, let skill = activeRowSkill, quickLookSkillId != skill.id {
                setQuickLookSkillId(skill.id)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.leftArrow) {
            if searchText.isEmpty, quickLookSkillId != nil {
                setQuickLookSkillId(nil)
                return .handled
            }
            return .ignored
        }
        .onKeyPress(.escape) {
            if quickLookSkillId != nil {
                setQuickLookSkillId(nil)
            } else {
                onClosePopover()
            }
            return .handled
        }
    }

    private func moveSelection(by delta: Int) {
        guard !items.isEmpty else { return }
        let next = (clampedSelectedIndex + delta + items.count) % items.count
        hoveredSkillId = nil
        setSelectedIndex(next)
        keyboardScrollToken &+= 1
        if quickLookSkillId != nil {
            setQuickLookSkillId(items[next].id)
        }
    }

    private func toggleQuickLook(for skill: Skill) {
        if let idx = items.firstIndex(where: { $0.id == skill.id }) {
            setSelectedIndex(idx)
        }
        if quickLookSkillId == skill.id {
            setQuickLookSkillId(nil)
        } else {
            setQuickLookSkillId(skill.id)
        }
    }

    private func copyPrompt(for skill: Skill) {
        model.copyToPasteboard(skill.prompt, label: "Prompt")
        copiedResetTask?.cancel()
        withAnimation(SkillemetryMotion.easeOut(duration: 0.14)) {
            copiedSkillId = skill.id
        }
        copiedResetTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1250))
            guard !Task.isCancelled else { return }
            withAnimation(SkillemetryMotion.easeOut(duration: 0.14)) {
                if copiedSkillId == skill.id {
                    copiedSkillId = nil
                }
            }
        }
    }

    private func openSkillInFullWindow(_ skill: Skill) {
        if model.sidebarSelection == .attention || model.sidebarSelection == .discover {
            model.sidebarSelection = .all
        }
        model.selectedSkillId = skill.id
        model.isInspectorPresented = true
        onOpenLibrary()
    }

    // MARK: - Spotlight Search Column (416pt)

    private var searchColumn: some View {
        VStack(spacing: 0) {
            searchStrip
            Divider()

            skillsList

            if let updates {
                updateBanner(updates)
            }

            Divider()
            footerRail
        }
    }

    private var searchStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)

            SpotlightSearchField(
                text: searchTextBinding,
                placeholder: "Search skills…",
                focusToken: presentation == .menuBar ? (model.menuFocusToken &+ localFocusToken) : localFocusToken,
                onMoveSelection: { delta in
                    moveSelection(by: delta)
                },
                onSubmit: {
                    if let skill = activeRowSkill {
                        openSkillInFullWindow(skill)
                    }
                },
                onSpaceWhenEmpty: {
                    if let skill = activeRowSkill {
                        toggleQuickLook(for: skill)
                    }
                },
                onRightArrowWhenEmpty: {
                    if let skill = activeRowSkill, quickLookSkillId != skill.id {
                        setQuickLookSkillId(skill.id)
                    }
                },
                onLeftArrowWhenEmpty: {
                    if quickLookSkillId != nil {
                        setQuickLookSkillId(nil)
                    }
                },
                onEscape: {
                    if quickLookSkillId != nil {
                        setQuickLookSkillId(nil)
                    } else {
                        onClosePopover()
                    }
                }
            )
            .frame(height: 22)

            if !searchText.isEmpty {
                Button {
                    searchTextBinding.wrappedValue = ""
                    setSelectedIndex(0)
                    localFocusToken &+= 1
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(TactilePressButtonStyle(pressedScale: 0.94))
                .accessibilityLabel("Clear search")
            }

            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(model.sortOrder.rawValue)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                if model.isIndexingUsage && model.sortOrder.isUsageSort {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                        .frame(width: 10, height: 10)
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7.5)
            .frame(height: 21)
            .background(Color.primary.opacity(0.065), in: Capsule())
            .fixedSize()
            .help("Sorted by \(model.sortOrder.rawValue) — change in SkillShelf Library")
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Sorted by \(model.sortOrder.rawValue)")

            if model.isFindingSkills {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Text(searchText.isEmpty ? "\(model.uniqueSkillCount)" : "\(items.count)")
                    .font(.system(size: 11.5, weight: .regular).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 50)
    }

    private var skillsList: some View {
        let showUsageFill = model.sortOrder == .mostUsed || model.sortOrder == .mostUsedAllTime
        let maxUsageCount = showUsageFill
            ? (items.map { model.libraryUsageBadgeCount(for: $0) }.max() ?? 0)
            : 0

        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: showUsageFill ? 3 : 1) {
                    if items.isEmpty && model.isFindingSkills {
                        ProgressView("Finding skills…")
                            .padding(.vertical, 36)
                    } else if items.isEmpty {
                        ContentUnavailableView.search(text: searchText)
                            .padding(.vertical, 36)
                    } else {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, skill in
                            spotlightSkillRow(
                                skill,
                                index: idx,
                                maxUsageCount: maxUsageCount,
                                showUsageFill: showUsageFill
                            )
                            .id(skill.id)
                        }
                    }
                }
                .padding(6)
            }
            .onChange(of: keyboardScrollToken) { _, _ in
                if let skill = activeRowSkill {
                    proxy.scrollTo(skill.id)
                }
            }
            .onChange(of: searchText) { _, _ in
                hoveredSkillId = nil
                setSelectedIndex(0)
                if let first = items.first {
                    proxy.scrollTo(first.id, anchor: .top)
                }
            }
            .onChange(of: model.sortOrder) { _, _ in
                hoveredSkillId = nil
                setSelectedIndex(0)
                if let first = items.first {
                    proxy.scrollTo(first.id, anchor: .top)
                }
            }
        }
    }

    private func spotlightSkillRow(
        _ skill: Skill,
        index: Int,
        maxUsageCount: Int = 0,
        showUsageFill: Bool = false
    ) -> some View {
        let isQuickLooking = quickLookSkillId == skill.id
        let isHovered = hoveredSkillId == skill.id
        let isSelected = hoveredSkillId == nil ? (index == clampedSelectedIndex) : isHovered
        let isCopied = copiedSkillId == skill.id
        let usageCount = model.libraryUsageBadgeCount(for: skill)
        let lastUsedISO = model.sortOrder == .recentlyUsed ? model.libraryUsageLastUsedAt(for: skill) : nil
        let fillFraction: Double = (showUsageFill && maxUsageCount > 0 && usageCount > 0)
            ? min(1.0, Double(usageCount) / Double(maxUsageCount))
            : 0

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(skill.name)
                        .font(.system(size: 13.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if skill.hasAttention {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 6, height: 6)
                            .help("Flagged in Library")
                    }
                }

                Text(model.displayOriginLabel(for: skill))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isSelected {
                HStack(spacing: 4) {
                    Button {
                        copyPrompt(for: skill)
                    } label: {
                        Text(isCopied ? "✓ Copied" : "Copy")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isCopied ? Color.green : Color.primary)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(TactilePressButtonStyle(pressedScale: 0.96))

                    Button {
                        toggleQuickLook(for: skill)
                    } label: {
                        Text(isQuickLooking ? "Hide" : "Look")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(isQuickLooking ? Color.white : Color.primary)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(
                                (isQuickLooking ? Color.accentColor : Color.primary.opacity(0.10)),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                            )
                    }
                    .buttonStyle(TactilePressButtonStyle(pressedScale: 0.96))
                }
            } else if let lastUsedISO, !UsageDateFormat.compactRelativeString(from: lastUsedISO).isEmpty {
                let relative = UsageDateFormat.compactRelativeString(from: lastUsedISO)
                Text(relative)
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .help(usageCount > 0 ? "\(usageCount) \(usageCount == 1 ? "use" : "uses") in last 30d" : "Last used \(relative) ago")
            } else if usageCount > 0 {
                let isStrong = maxUsageCount > 0 && usageCount >= max(10, maxUsageCount / 5)
                Text("\(usageCount)")
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isStrong ? Color.primary.opacity(0.85) : Color.secondary)
                    .help(
                        "\(usageCount) \(usageCount == 1 ? "use" : "uses") \(model.sortOrder == .mostUsedAllTime ? "(all time)" : "(last 30 days)")"
                    )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .background {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.105) : Color.clear)

                if fillFraction > 0 {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: isSelected
                                ? [
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.14),
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.08 : 0.05)
                                ]
                                : [
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10),
                                    Color.accentColor.opacity(colorScheme == .dark ? 0.05 : 0.03)
                                ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .overlay(alignment: .trailing) {
                            Rectangle()
                                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.34 : 0.24))
                                .frame(width: 1)
                        }
                        .frame(width: max(2, proxy.size.width * fillFraction), height: proxy.size.height)
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering {
                hoveredSkillId = skill.id
            } else if hoveredSkillId == skill.id {
                hoveredSkillId = nil
            }
        }
        .onTapGesture {
            toggleQuickLook(for: skill)
        }
        .accessibilityAddTraits(isQuickLooking ? .isSelected : [])
        .contextMenu {
            Button(isQuickLooking ? "Hide Preview" : "Preview") {
                toggleQuickLook(for: skill)
            }
            Button("Open in Window") {
                openSkillInFullWindow(skill)
            }
            Divider()
            Button("Copy Prompt") {
                copyPrompt(for: skill)
            }
            Button("Reveal in Finder") {
                model.store.revealInFinder(skill.realPath)
            }
        }
    }

    @ViewBuilder
    private func updateBanner(_ updates: AppUpdates) -> some View {
        if case .available = updates.status {
            Divider()
            Button { updates.performAction() } label: {
                Label(updates.title, systemImage: "arrow.down.circle.fill")
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("skillshelf.installUpdate")
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        } else if case .failed(let message) = updates.status {
            Divider()
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
        } else if updates.status == .installing {
            Divider()
            Text(updates.title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.vertical, 5)
        }
    }

    private var footerRail: some View {
        HStack(spacing: 10) {
            HStack(spacing: 12) {
                keyHint("↵", "Open")
                keyHint("Space", "Preview")
                if let skill = activeRowSkill {
                    Button {
                        copyPrompt(for: skill)
                    } label: {
                        keyHint("⌘⇧C", "Copy")
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                }
            }

            Spacer(minLength: 4)

            if presentation == .menuBar {
                HStack(spacing: 2) {
                    Button {
                        onOpenLibrary()
                    } label: {
                        Image(systemName: "macwindow")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TactilePressButtonStyle(pressedScale: 0.95))
                    .accessibilityLabel("Open SkillShelf Window")
                    .help("Open Library Window (⌘⇧L)")

                    Button {
                        onOpenSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .frame(width: 26, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(TactilePressButtonStyle(pressedScale: 0.95))
                    .keyboardShortcut(",", modifiers: [.command])
                    .accessibilityLabel("Settings")
                    .help("Settings (⌘,)")
                }
            } else {
                Button {
                    if quickLookSkillId != nil {
                        setQuickLookSkillId(nil)
                    } else {
                        onClosePopover()
                    }
                } label: {
                    keyHint("Esc", "Close")
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.primary.opacity(0.03))
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4.5)
                .frame(height: 17)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Opt-In Side Quick Look Pane (340pt)

    private func promptLineCount(for skill: Skill) -> Int {
        let trimmed = skill.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        return trimmed.components(separatedBy: .newlines).count
    }

    private func quickLookColumn(_ skill: Skill) -> some View {
        let isCopied = copiedSkillId == skill.id
        let lineCount = promptLineCount(for: skill)

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(skill.name)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text("\(model.displayOriginLabel(for: skill)) · \(lineCount) line\(lineCount == 1 ? "" : "s")")
                        .font(.system(size: 11.5))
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
                .frame(width: 108)

                Button {
                    setQuickLookSkillId(nil)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TactilePressButtonStyle(pressedScale: 0.94))
                .help("Close Preview (Esc)")
            }
            .padding(.horizontal, 14)
            .frame(height: 50)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }

                    if showRawQuickLook {
                        Text(skill.prompt.isEmpty ? "SKILL.md content is empty." : skill.prompt)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        MarkdownDocumentView(source: skill.prompt)
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack(spacing: 6) {
                Button {
                    copyPrompt(for: skill)
                } label: {
                    Label(
                        isCopied ? "Copied" : "Copy Prompt",
                        systemImage: isCopied ? "checkmark" : "doc.on.doc"
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    model.store.revealInFinder(skill.realPath)
                } label: {
                    Label("Reveal", systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 4)

                Button(presentation == .menuBar ? "Open in Window" : "Open Skill") {
                    openSkillInFullWindow(skill)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
        }
        .background(Color.primary.opacity(0.025))
    }
}

// MARK: - Reliable AppKit Auto-Focusing Search Field

private final class SpotlightNSTextField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        claimFocus()
    }

    func claimFocus() {
        guard let window else { return }
        if window.firstResponder !== currentEditor() {
            window.makeFirstResponder(self)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            if window.firstResponder !== self.currentEditor() {
                window.makeFirstResponder(self)
            }
        }
    }
}

private struct SpotlightSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var focusToken: Int
    var onMoveSelection: (Int) -> Void
    var onSubmit: () -> Void
    var onSpaceWhenEmpty: () -> Void
    var onRightArrowWhenEmpty: () -> Void
    var onLeftArrowWhenEmpty: () -> Void
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> SpotlightNSTextField {
        let field = SpotlightNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 15, weight: .regular)
        field.textColor = .labelColor
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.stringValue = text
        field.delegate = context.coordinator
        context.coordinator.lastKnownText = text
        context.coordinator.lastFocusToken = focusToken
        return field
    }

    func updateNSView(_ nsView: SpotlightNSTextField, context: Context) {
        context.coordinator.parent = self
        if nsView.stringValue != text {
            nsView.stringValue = text
            context.coordinator.lastKnownText = text
        }
        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            nsView.claimFocus()
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SpotlightSearchField
        var lastKnownText: String = ""
        var lastFocusToken: Int = 0

        init(parent: SpotlightSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let newValue = field.stringValue
            if lastKnownText.isEmpty && newValue == " " {
                field.stringValue = ""
                parent.onSpaceWhenEmpty()
                return
            }
            lastKnownText = newValue
            if parent.text != newValue {
                parent.text = newValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveSelection(1)
                return true
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveSelection(-1)
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            case #selector(NSResponder.moveRight(_:)):
                if lastKnownText.isEmpty {
                    parent.onRightArrowWhenEmpty()
                    return true
                }
                return false
            case #selector(NSResponder.moveLeft(_:)):
                if lastKnownText.isEmpty {
                    parent.onLeftArrowWhenEmpty()
                    return true
                }
                return false
            default:
                return false
            }
        }
    }
}
