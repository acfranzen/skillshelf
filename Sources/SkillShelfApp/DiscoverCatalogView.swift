import SwiftUI
import AppKit
import SkillShelfCore

/// Tactile press-scale button style following Emil Kowalski's design engineering craft.
private struct DiscoverPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

/// Native macOS 26 split-pane browser for discovering, previewing, and installing skills from skills.sh.
struct DiscoverCatalogView: View {
    @Bindable var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingHarnessPopover = false
    @State private var showingFilesDrawer = false
    @FocusState private var isSearchFocused: Bool

    private var skillsShTint: Color {
        colorScheme == .dark ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color.accentColor
    }

    var body: some View {
        HSplitView {
            resultsListColumn
                .frame(minWidth: 330, idealWidth: 390, maxWidth: 480)
            previewDetailColumn
                .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            model.ensureDiscoverLoaded()
        }
        .onChange(of: model.selectedDiscoverSkillId) { _, _ in
            showingHarnessPopover = false
            showingFilesDrawer = false
        }
    }

    // MARK: - Left Column: Topic Strip + Catalog Results

    private var resultsListColumn: some View {
        VStack(spacing: 0) {
            catalogSearchAndTopicsHeader
            Divider()

            if model.isSearchingDiscover && model.discoverResults.isEmpty {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text(model.discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "Loading popular skills from skills.sh…"
                         : "Searching skills.sh…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.discoverError, model.discoverResults.isEmpty {
                ContentUnavailableView {
                    Label("Couldn't Reach skills.sh", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") {
                        model.scheduleDiscoverSearch(query: model.discoverQuery, immediate: true)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.discoverResults.isEmpty {
                ContentUnavailableView(
                    "No Matching Skills",
                    systemImage: "magnifyingglass",
                    description: Text("Try a different search term or pick a topic above.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(model.discoverResults) { item in
                            discoverRow(item)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
            }

            Divider()
            catalogAttributionFooter
        }
    }

    private var catalogSearchAndTopicsHeader: some View {
        let queryBinding = Binding<String>(
            get: { model.discoverQuery },
            set: { model.updateDiscoverQuery($0) }
        )

        return VStack(spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isSearchFocused ? Color.primary.opacity(0.8) : Color.secondary)

                TextField("Search skills.sh…", text: queryBinding)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($isSearchFocused)
                    .onSubmit {
                        model.scheduleDiscoverSearch(query: model.discoverQuery, immediate: true)
                    }

                if !model.discoverQuery.isEmpty {
                    Button {
                        model.selectDiscoverTopic(nil)
                        isSearchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                } else if !isSearchFocused {
                    Text("⌘F")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                                )
                        )
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(isSearchFocused ? 0.38 : 0.26) : Color.primary.opacity(0.055))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(
                                isSearchFocused ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.14),
                                lineWidth: isSearchFocused ? 1.2 : 0.9
                            )
                    )
            )
            .background {
                Button("") { isSearchFocused = true }
                    .keyboardShortcut("f", modifiers: .command)
                    .opacity(0)
                    .frame(width: 0, height: 0)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(AppModel.discoverTopics, id: \.label) { topic in
                        let isSelected: Bool = {
                            if let q = topic.query {
                                return model.discoverActiveTopic == q
                                    || model.discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == q.lowercased()
                            }
                            return model.discoverActiveTopic == nil
                                && model.discoverQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        }()
                        Button {
                            model.selectDiscoverTopic(topic.query)
                        } label: {
                            Text(topic.label)
                                .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.85))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(isSelected ? Color.accentColor : Color.primary.opacity(0.07))
                                )
                        }
                        .buttonStyle(DiscoverPressButtonStyle())
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func discoverRow(_ skill: SkillsShCatalogSkill) -> some View {
        let isSelected = model.selectedDiscoverSkill?.id == skill.id
        let isInstalled = model.isCatalogSkillInstalled(skill)
        let isInstalling = model.installingDiscoverSkillIds.contains(skill.id)

        return Button {
            model.selectDiscoverSkill(skill)
        } label: {
            HStack(spacing: 11) {
                ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
                        )
                        .frame(width: 32, height: 32)
                        .overlay {
                            BrandIconView(appKey: "skills.sh", size: 14)
                                .foregroundStyle(Color.white)
                        }

                    if isInstalled {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 9, height: 9)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? Color.accentColor : Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                            )
                            .offset(x: 2, y: 2)
                    }
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 6) {
                        Text(skill.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .lineLimit(1)

                        if isInstalled {
                            Text("Installed")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(isSelected ? Color.white : Color.green)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(isSelected ? Color.white.opacity(0.22) : Color.green.opacity(0.14))
                                )
                        }
                    }

                    Text(skill.source)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.84) : skillsShTint.opacity(0.92))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if isInstalling {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.circle")
                            .font(.system(size: 10.5))
                        Text(skill.formattedInstalls)
                            .font(.system(size: 11.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                    }
                    .foregroundStyle(isSelected ? Color.white.opacity(0.88) : Color.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var catalogAttributionFooter: some View {
        HStack(spacing: 8) {
            BrandIconView(appKey: "skills.sh", size: 11)
                .foregroundStyle(.secondary)
            Text("Catalog by skills.sh")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if model.isSearchingDiscover {
                ProgressView()
                    .controlSize(.mini)
            }
            Spacer()
            if let termsUrl = URL(string: "https://skills.sh/terms") {
                Link("Terms", destination: termsUrl)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Right Column: Editorial Reading-First Details + Split Install Button

    private var previewDetailColumn: some View {
        Group {
            if let skill = model.selectedDiscoverSkill {
                editorialDetail(skill)
            } else {
                ContentUnavailableView(
                    "Explore skills.sh",
                    systemImage: "sparkles",
                    description: Text("Search or pick a skill on the left to preview its SKILL.md and install it in one click.")
                )
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func editorialDetail(_ skill: SkillsShCatalogSkill) -> some View {
        let preview = model.discoverPreviews[skill.id]
        let previewError = model.discoverPreviewErrors[skill.id]
        let isLoadingPreview = model.loadingDiscoverPreviewId == skill.id && preview == nil

        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                editorialHeader(skill: skill, preview: preview)

                Divider()
                    .padding(.top, 22)

                if isLoadingPreview {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Loading SKILL.md from \(skill.source)…")
                            .font(.system(size: 13.5))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 28)
                } else if let preview {
                    if let desc = preview.description, !desc.isEmpty {
                        Text(desc)
                            .font(.system(size: 15.5))
                            .lineSpacing(5)
                            .foregroundStyle(.primary.opacity(0.9))
                            .textSelection(.enabled)
                            .padding(.top, 22)
                            .padding(.bottom, 18)
                    } else {
                        Spacer().frame(height: 16)
                    }

                    editorialMetaBar(skill: skill, preview: preview)

                    if showingFilesDrawer && !preview.files.isEmpty {
                        editorialFilesDrawer(files: preview.files)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }

                    Divider()
                        .padding(.bottom, 24)

                    MarkdownDocumentView(source: preview.markdownBody)
                } else if let previewError {
                    editorialPreviewFallback(skill: skill, message: previewError)
                        .padding(.top, 24)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.horizontal, 36)
            .padding(.top, 32)
            .padding(.bottom, 48)
        }
    }

    private func editorialHeader(skill: SkillsShCatalogSkill, preview: SkillsShSkillPreview?) -> some View {
        HStack(alignment: .top, spacing: 16) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(colorScheme == .dark ? Color(white: 0.14) : Color(white: 0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.9)
                )
                .frame(width: 52, height: 52)
                .overlay {
                    BrandIconView(appKey: "skills.sh", size: 22)
                        .foregroundStyle(Color.white)
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(skill.githubRepoSlug != nil ? "GitHub" : "Verified Site")
                    Text("·")
                    if let sourceUrl = skill.sourceHomeUrl {
                        Link(destination: sourceUrl) {
                            HStack(spacing: 3) {
                                Text(skill.source)
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(skill.source)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(skillsShTint)
                .lineLimit(1)

                Text(preview?.declaredName ?? skill.name)
                    .font(.system(size: 27, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                editorialByline(skill: skill, preview: preview)
                    .padding(.top, 2)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            editorialPrimaryAction(skill: skill)
                .padding(.top, 4)
        }
    }

    private func editorialByline(skill: SkillsShCatalogSkill, preview: SkillsShSkillPreview?) -> some View {
        var parts: [String] = []
        if let author = cleanAuthor(preview?.author) {
            parts.append("by \(author)")
        }
        if let ver = preview?.declaredVersion, !ver.isEmpty {
            let clean = ver.replacingOccurrences(of: "^v", with: "", options: .regularExpression)
            parts.append("v\(clean)")
        }
        if let license = cleanLicense(preview?.license) {
            parts.append(license)
        }
        parts.append("\(skill.formattedInstalls) installs")

        return Text(parts.joined(separator: "  ·  "))
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func editorialPrimaryAction(skill: SkillsShCatalogSkill) -> some View {
        let isInstalled = model.isCatalogSkillInstalled(skill)
        let isInstalling = model.installingDiscoverSkillIds.contains(skill.id)

        if isInstalling {
            HStack(spacing: 7) {
                ProgressView()
                    .controlSize(.small)
                Text("Installing…")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor.opacity(0.85))
            )
        } else if isInstalled {
            HStack(spacing: 8) {
                Button {
                    model.openInstalledCatalogSkill(skill)
                } label: {
                    Label("Open in Library", systemImage: "checkmark")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.green)
                        .padding(.horizontal, 13)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.green.opacity(0.14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(Color.green.opacity(0.35), lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(DiscoverPressButtonStyle())

                Menu {
                    Button {
                        Task { await model.installDiscoverSkill(skill) }
                    } label: {
                        Label("Reinstall from \(skill.source)", systemImage: "arrow.clockwise")
                    }
                    if let installed = model.installedSkillForCatalog(skill) {
                        Button {
                            model.store.revealInFinder(installed.realPath)
                        } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                                )
                        )
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More actions")
            }
        } else {
            // Unified macOS Split Button: left = 1-click instant install, right chevron = harness popover
            HStack(spacing: 0) {
                Button {
                    showingHarnessPopover = false
                    Task { await model.installDiscoverSkill(skill) }
                } label: {
                    Label("Install Skill", systemImage: "arrow.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.leading, 13)
                        .padding(.trailing, 11)
                        .frame(height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Install now to \(model.discoverTotalEnabledHarnessCount) harness\(model.discoverTotalEnabledHarnessCount == 1 ? "" : "es")")

                Rectangle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 1, height: 18)

                Button {
                    showingHarnessPopover.toggle()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .rotationEffect(.degrees(showingHarnessPopover ? 180 : 0))
                        .animation(reduceMotion ? nil : .spring(duration: 0.2, bounce: 0), value: showingHarnessPopover)
                        .frame(width: 30, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Choose target harnesses (\(model.discoverTotalEnabledHarnessCount))")
            }
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor)
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.22), radius: 2, y: 1)
            )
            .popover(isPresented: $showingHarnessPopover, arrowEdge: .bottom) {
                harnessTargetPopover(skill: skill)
            }
        }
    }

    private func harnessTargetPopover(skill: SkillsShCatalogSkill) -> some View {
        let linkable = model.discoverLinkableHarnesses
        let autoApps = model.discoverAutoHarnesses
        let allSelected = !linkable.isEmpty && linkable.allSatisfy { model.discoverSelectedHarnesses.contains($0.key) }

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Target Harnesses")
                    .font(.system(size: 13, weight: .semibold))
                Text("~/.agents/skills/\(skill.skillId)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.top, 13)
            .padding(.bottom, 10)

            Divider()

            if !linkable.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("ALSO LINK TO")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button(allSelected ? "Clear" : "Select all") {
                            model.setAllDiscoverLinkHarnesses(!allSelected)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(skillsShTint)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 4)

                    ForEach(linkable) { app in
                        let isOn = model.discoverSelectedHarnesses.contains(app.key)
                        Button {
                            model.toggleDiscoverHarness(app.key)
                        } label: {
                            HStack(spacing: 9) {
                                BrandIconView(appKey: app.key, size: 13)
                                    .frame(width: 20, height: 20)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                                            .fill(Color.primary.opacity(0.07))
                                    )
                                Text(app.label)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.primary)
                                Spacer()
                                ZStack {
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(isOn ? Color.accentColor : Color.clear)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                .strokeBorder(
                                                    isOn ? Color.accentColor : Color.primary.opacity(0.24),
                                                    lineWidth: 1.2
                                                )
                                        )
                                        .frame(width: 17, height: 17)
                                    if isOn {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.top, 10)
                .padding(.bottom, 8)
            }

            if !autoApps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("Auto-enabled via ~/.agents/skills")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    HStack(spacing: 5) {
                        ForEach(autoApps.prefix(5)) { app in
                            Text(app.label)
                                .font(.system(size: 11))
                                .foregroundStyle(.primary.opacity(0.8))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                )
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }

            Divider()

            HStack {
                Text("Saved as your default")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showingHarnessPopover = false
                    Task { await model.installDiscoverSkill(skill) }
                } label: {
                    Text("Install (\(model.discoverTotalEnabledHarnessCount))")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .frame(width: 304)
    }

    private func editorialMetaBar(skill: SkillsShCatalogSkill, preview: SkillsShSkillPreview) -> some View {
        HStack(spacing: 8) {
            editorialMetaPill("\(preview.lineCount) line\(preview.lineCount == 1 ? "" : "s")")
            editorialMetaPill("~/.agents/skills/\(skill.skillId)", monospaced: true)

            if let canonicalUrl = skill.canonicalUrl {
                Link(destination: canonicalUrl) {
                    HStack(spacing: 4) {
                        Text("Audit on skills.sh")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(skillsShTint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.045))
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8))
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 8)

            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    showingFilesDrawer.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Text("\(preview.files.count) file\(preview.files.count == 1 ? "" : "s")")
                    Image(systemName: showingFilesDrawer ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(showingFilesDrawer ? 0.1 : 0.04))
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.9))
                )
            }
            .buttonStyle(DiscoverPressButtonStyle())
        }
        .padding(.bottom, 16)
    }

    private func editorialMetaPill(_ text: String, monospaced: Bool = false) -> some View {
        Text(text)
            .font(monospaced ? .system(size: 11, design: .monospaced) : .system(size: 11.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(Color.primary.opacity(0.045))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
            )
    }

    private func editorialFilesDrawer(files: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(files, id: \.self) { file in
                HStack(spacing: 5) {
                    Image(systemName: file == "SKILL.md" ? "doc.text.fill" : "doc")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Text(file)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.8))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.03))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
        .padding(.bottom, 18)
    }

    private func editorialPreviewFallback(skill: SkillsShCatalogSkill, message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Preview Unavailable", systemImage: "doc.text.magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Retry Preview") {
                    model.loadDiscoverPreviewIfNeeded(for: skill, force: true)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if let canonicalUrl = skill.canonicalUrl {
                    Button("View on skills.sh ↗") {
                        NSWorkspace.shared.open(canonicalUrl)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    private func cleanAuthor(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let stripped = raw
            .replacingOccurrences(of: #"\s*<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return stripped.isEmpty ? nil : stripped
    }

    private func cleanLicense(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let short = raw.split(separator: ";", maxSplits: 1).first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        return short.isEmpty ? nil : short
    }
}
