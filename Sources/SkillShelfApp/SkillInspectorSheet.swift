import SwiftUI
import SkillShelfCore

/// Clean, spacious two-column skill inspector designed for effortless reading:
/// - Header with icon tile, 24pt title, and compact metadata subtitle
/// - Left column (365pt): 15pt Summary prose + grouped Apple Settings-style Harnesses switches
/// - Right column (flexible): Spacious 15.5pt Instructions reader with Rendered/Raw toggle & Copy
/// - Balanced footer bar with secondary file actions on the left and primary actions on the right
struct SkillDetailPane: View {
    @Bindable var model: AppModel
    let skill: Skill
    var onClose: (() -> Void)? = nil

    @State private var showRawPrompt: Bool = false
    @State private var isSummaryExpanded: Bool = false
    @State private var copiedFeedback: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasicFormatter = ISO8601DateFormatter()

    private static let shortDateFormatter: DateFormatter = {
        let out = DateFormatter()
        out.dateStyle = .short
        out.timeStyle = .none
        return out
    }()

    private var allVariants: [Skill] {
        model.variants(for: skill)
    }

    private var hasVariantDrift: Bool {
        guard allVariants.count > 1 else { return false }
        let prompts = Set(allVariants.map { $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines) })
        return prompts.count > 1 || allVariants.contains { v in v.apps.contains { $0.drifted == true } }
    }

    private var repoInfo: SkillRepoInfo? {
        ShelfHierarchyAnalyzer.skillRepoInfo(for: skill, apps: model.scanResult.apps, home: model.store.userHome)
    }

    private var isPromotedInSession: Bool {
        model.promotedRepoSlugs.contains(skill.slug.lowercased())
    }

    private var isUniversalSharedSkill: Bool {
        repoInfo == nil && (
            skill.store.key == "shared" ||
            skill.realPath.contains("/.agents/skills/") ||
            skill.realPath.contains("/.config/agents/skills/")
        )
    }

    private var cardSurfaceColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.03)
    }

    private var cardBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.09)
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar

            Divider()

            if allVariants.count > 1 {
                multiLocationSwitcherBar
                Divider()
            }

            if let repo = repoInfo {
                workspaceIsolationBanner(repo)
                Divider()
            }

            HStack(alignment: .top, spacing: 28) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 26) {
                        descriptionSection
                        harnessAvailabilitySection
                    }
                    .padding(.trailing, 2)
                }
                .frame(width: 365)

                rightPromptColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            bottomFooterBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        HStack(alignment: .center, spacing: 14) {
            skillIconBadge

            VStack(alignment: .leading, spacing: 3) {
                Text(skill.name)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let repo = repoInfo {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                        Text(repo.path)
                            .fontWeight(.medium)
                            .foregroundStyle(Color.orange)
                    } else {
                        Text(skill.store.label)
                            .fontWeight(.medium)
                    }
                    Text("·")
                    Text("\(max(1, skill.fileCount)) file\(skill.fileCount == 1 ? "" : "s")")
                    Text("·")
                    Text(PathUtils.formatBytes(skill.sizeBytes))
                    Text("·")
                    Text("Updated \(formattedDate(skill.updatedAt))")
                }
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(PathUtils.toTilde(skill.realPath, home: model.store.userHome))
            }

            Spacer(minLength: 12)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.bar)
    }

    private var skillIconBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.accentColor.gradient)
                .frame(width: 44, height: 44)
            if let appKey = skill.store.appKey {
                BrandIconView(appKey: appKey, size: 22)
                    .foregroundStyle(.white)
            } else if repoInfo != nil || skill.store.key.hasPrefix("workspace:") {
                Image(systemName: "folder.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                BrandIconView(appKey: "skills.sh", size: 20)
                    .foregroundStyle(.white)
            }
        }
    }

    // MARK: - Multi-Location Switcher Bar

    private var multiLocationSwitcherBar: some View {
        HStack(spacing: 12) {
            Text("Locations (\(allVariants.count))")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.secondary)

            if hasVariantDrift {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                    Text("Drifted")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.orange.opacity(0.14), in: Capsule())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(allVariants) { variant in
                        let vRepo = ShelfHierarchyAnalyzer.skillRepoInfo(for: variant, apps: model.scanResult.apps, home: model.store.userHome)
                        let vLabel = vRepo.map { "\($0.name) (\($0.scopeDir))" } ?? variant.store.label
                        let isCurrent = variant.id == skill.id

                        Button {
                            model.selectedSkillId = variant.id
                        } label: {
                            Text(vLabel)
                                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? Color.white : Color.primary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(
                                    isCurrent ? Color.accentColor : cardSurfaceColor,
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(isCurrent ? Color.accentColor : cardBorderColor, lineWidth: 1)
                                )
                        }
                        .buttonStyle(TactilePressButtonStyle())
                    }
                }
            }

            Spacer()

            if hasVariantDrift && allVariants.count >= 2 {
                Button("Compare Drift…") {
                    model.showDiffBetweenVariants(allVariants[0], allVariants[1])
                }
                .controlSize(.regular)
            }

            if repoInfo == nil {
                Button("Consolidate") {
                    model.promoteToGlobal(skill)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 11)
        .background(cardSurfaceColor)
    }

    // MARK: - Workspace Isolation Banner

    private func workspaceIsolationBanner(_ repo: SkillRepoInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(.system(size: 14))
                .foregroundStyle(Color.orange)

            Text("Scoped to \(repo.path) (\(repo.relativeSkillPath))")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(colorScheme == .dark ? Color.orange : Color(red: 0.60, green: 0.20, blue: 0.07))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            Button(isPromotedInSession ? "Promoted" : "Promote to Global") {
                model.promoteToGlobal(skill)
            }
            .buttonStyle(.borderedProminent)
            .tint(isPromotedInSession ? .green : .accentColor)
            .controlSize(.regular)
            .disabled(isPromotedInSession)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 11)
        .background(Color.orange.opacity(colorScheme == .dark ? 0.12 : 0.10))
    }

    // MARK: - Left Column Sections

    private var descriptionSection: some View {
        let fullText = skill.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let isLongSummary = fullText.count > 190

        return VStack(alignment: .leading, spacing: 8) {
            Text("Summary")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)

            Text(fullText.isEmpty ? "No description provided." : fullText)
                .font(.system(size: 15))
                .foregroundStyle(.primary.opacity(0.92))
                .lineSpacing(4.5)
                .lineLimit(isSummaryExpanded ? nil : 4)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isLongSummary {
                Button(isSummaryExpanded ? "Show less" : "Show more") {
                    let expanding = !isSummaryExpanded
                    withAnimation(SkillemetryMotion.disclosure(expanding: expanding, reduceMotion: reduceMotion)) {
                        isSummaryExpanded = expanding
                    }
                }
                .buttonStyle(TactilePressButtonStyle())
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    private var harnessAvailabilitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Harnesses")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Text("\(skill.activeHarnessCount) active")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
            }

            if isUniversalSharedSkill {
                let universalKeys = HarnessCatalog.nativeSharedAgentsApps
                let universalApps = model.primaryHarnesses.filter { universalKeys.contains($0.key) }
                let dedicatedApps = model.primaryHarnesses.filter { !universalKeys.contains($0.key) }
                let isUniversalActive = skill.apps.contains {
                    universalKeys.contains($0.app) && $0.enabled && $0.kind != .broken
                }

                VStack(alignment: .leading, spacing: 14) {
                    // Universal Harnesses Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Image(systemName: "globe")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(isUniversalActive ? Color.accentColor : Color.secondary)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Universal Harnesses")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.primary)
                                Text("Shared via ~/.agents/skills")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Toggle(
                                "Universal Harnesses",
                                isOn: Binding(
                                    get: { isUniversalActive },
                                    set: { newValue in model.requestToggleUniversalHarnesses(skill, enabled: newValue) }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Color.accentColor)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(universalApps) { app in
                                HStack(spacing: 7) {
                                    BrandIconView(appKey: app.key, size: 14)
                                        .foregroundStyle(isUniversalActive ? .primary : .secondary)
                                    Text(app.label)
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(isUniversalActive ? .primary : .secondary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.85),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                )
                            }
                        }
                    }
                    .padding(16)
                    .background(
                        isUniversalActive ? Color.accentColor.opacity(0.08) : cardSurfaceColor,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(isUniversalActive ? Color.accentColor.opacity(0.28) : cardBorderColor, lineWidth: 1)
                    )

                    // Individual Harnesses Grouped List
                    if !dedicatedApps.isEmpty {
                        groupedHarnessList(dedicatedApps)
                    }
                }
            } else if let repo = repoInfo {
                let activeKeys = Set(repo.harnesses.map(\.harnessKey))
                VStack(spacing: 0) {
                    ForEach(Array(model.primaryHarnesses.enumerated()), id: \.element.id) { index, app in
                        let isActive = activeKeys.contains(app.key)
                        HStack(spacing: 12) {
                            BrandIconView(appKey: app.key, size: 17)
                                .foregroundStyle(isActive ? .primary : .secondary)
                                .frame(width: 22)

                            Text(app.label)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(isActive ? .primary : .secondary)

                            Spacer()

                            Text(isActive ? "Active" : "Inactive")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)

                        if index < model.primaryHarnesses.count - 1 {
                            Divider()
                                .padding(.leading, 50)
                        }
                    }
                }
                .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(cardBorderColor, lineWidth: 1)
                )
            } else {
                groupedHarnessList(model.primaryHarnesses)
            }
        }
    }

    private func groupedHarnessList(_ apps: [DetectedApp]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                harnessSwitchRow(app)

                if index < apps.count - 1 {
                    Divider()
                        .padding(.leading, 50)
                }
            }
        }
        .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorderColor, lineWidth: 1)
        )
    }

    private func harnessSwitchRow(_ app: DetectedApp) -> some View {
        let entry = skill.apps.first { $0.app == app.key }
        let isEnabled = entry?.enabled == true && entry?.kind != .broken
        let pathText = entry?.path ?? "\(app.path)/\(skill.slug)"

        return HStack(spacing: 12) {
            BrandIconView(appKey: app.key, size: 17)
                .foregroundStyle(isEnabled ? .primary : .secondary)
                .frame(width: 22)

            Text(app.label)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if entry?.kind == .broken {
                Text("Broken")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.red.opacity(0.14), in: Capsule())
            } else if entry?.drifted == true {
                Text("Drifted")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.14), in: Capsule())
            }

            Spacer(minLength: 8)

            Toggle(
                app.label,
                isOn: Binding(
                    get: { isEnabled },
                    set: { _ in model.requestToggleSkillApp(skill, appKey: app.key) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .tint(Color.accentColor)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .help(PathUtils.toTilde(pathText, home: model.store.userHome))
        .contextMenu {
            Button("Reveal Folder in Finder") {
                model.store.revealInFinder(pathText)
            }
            Button("Copy Harness Path") {
                model.copyToPasteboard(pathText, label: "\(app.label) path")
            }
        }
    }

    // MARK: - Right Column: Instructions

    private var rightPromptColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("Instructions")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Picker("Format", selection: $showRawPrompt) {
                    Text("Rendered").tag(false)
                    Text("Raw").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.regular)
                .frame(width: 154)

                Button {
                    model.copyToPasteboard(skill.prompt, label: "Prompt")
                    copiedFeedback = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        copiedFeedback = false
                    }
                } label: {
                    Label(copiedFeedback ? "Copied" : "Copy", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }

            ScrollView(.vertical, showsIndicators: true) {
                Group {
                    if skill.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("No instructions found in SKILL.md.")
                            .font(.system(size: 15.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else if showRawPrompt {
                        Text(skill.prompt)
                            .font(.system(size: 14, design: .monospaced))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        MarkdownDocumentView(source: skill.prompt)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(26)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                colorScheme == .dark
                    ? Color(red: 0.095, green: 0.102, blue: 0.114)
                    : Color(red: 0.992, green: 0.985, blue: 0.974)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(cardBorderColor, lineWidth: 1)
            )
        }
    }

    // MARK: - Bottom Footer Bar

    private var bottomFooterBar: some View {
        HStack(spacing: 10) {
            Button("Reveal in Finder") {
                model.store.revealInFinder(skill.realPath)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Button("Open SKILL.md") {
                model.store.openInDefaultEditor(skill.realPath)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Menu {
                Button("Copy Skill Path") {
                    model.copyToPasteboard(skill.realPath, label: "Path")
                }
                if let zipURL = model.prepareSkillZipURL(skill) {
                    Button("Reveal .zip Archive") {
                        model.store.revealInFinder(zipURL.path)
                    }
                }
                Divider()
                Button("Delete Skill…", role: .destructive) {
                    model.requestDeleteSkill(skill)
                }
            } label: {
                Label("More", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help("More actions")

            Spacer()

            Button {
                model.openSkillemetryEvaluation(for: skill)
            } label: {
                Text("Evaluate in Skillemetry →")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentColor)
            .controlSize(.large)

            if let onClose {
                Button("Done") {
                    onClose()
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 15)
        .background(.bar)
    }

    private func formattedDate(_ iso: String) -> String {
        let date = Self.isoFractionalFormatter.date(from: iso) ?? Self.isoBasicFormatter.date(from: iso)
        guard let date else { return "Unknown" }
        return Self.shortDateFormatter.string(from: date)
    }
}
