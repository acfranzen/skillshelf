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
    var initialUsageChartExpanded: Bool = false

    @State private var showRawPrompt: Bool = false
    @State private var isSummaryExpanded: Bool = false
    @State private var copiedFeedback: Bool = false
    @State private var showingPublishPopover: Bool = false
    @State private var publishFailed = false
    @State private var showingHistoryPopover: Bool = false
    @State private var showingScopePopover: Bool = false
    @State private var confirmingGlobalMove: Bool = false
    @State private var publishNote: String = ""
    @State private var upstreamHistoryError: (key: AppModel.UpstreamHistoryKey, message: String)?
    @State private var upstreamHistoryRetry = 0
    @State private var refreshingUpstreamHistory: AppModel.UpstreamHistoryKey?
    @State private var upstreamDiff: SkillDiffResult?
    @State private var showingUpstreamDiffSheet = false
    @State private var upstreamDiffError: String?
    @State private var upstreamDiffRetry = 0
    @State private var showingManualGitHubSheet = false
    @State private var showingGitHubMatchPopover = false
    @State private var manualGitHubInput = ""
    @State private var manualGitHubError: String?
    @State private var isLinkingManualGitHub = false
    @State private var isUsageChartExpanded = false
    @State private var isHoveringMiniStrip = false
    @State private var isHoveringUniversalRow = false
    @State private var selectedChartHarnessFilter: String? = nil
    @State private var hoveredChartDayKey: String? = nil
    @State private var miniStripDailyBuckets: [UsageDailyBucket] = []
    @State private var modalDailyBuckets: [UsageDailyBucket] = []
    @State private var modalRecentRuns: [SkillInvocationRecord] = []
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct UpstreamHistoryRequest: Equatable {
        let key: AppModel.UpstreamHistoryKey
        let retry: Int
    }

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

    private var usageChartRefreshKey: String {
        "\(skill.slug.lowercased())|\(model.usageTimeRange.rawValue)|\(selectedChartHarnessFilter ?? "all")|\(model.usageIndexStatus.totalInvocations)"
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar

            Divider()

            GeometryReader { geometry in
                if geometry.size.width >= 740 {
                    HStack(alignment: .top, spacing: 28) {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 18) {
                                copyReviewCards
                                descriptionSection
                                usageMiniStrip
                                harnessAvailabilitySection
                            }
                            .padding(.trailing, 2)
                        }
                        .frame(width: min(375, geometry.size.width * 0.35))

                        instructionsColumn(scrolls: true)
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            copyReviewCards
                            descriptionSection
                            usageMiniStrip
                            instructionsColumn(scrolls: false)
                            harnessAvailabilitySection
                        }
                        .padding(20)
                    }
                }
            }

            Divider()

            bottomFooterBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            FastModalHost(
                isPresented: isUsageChartExpanded,
                maxWidth: 560,
                maxHeight: 472,
                onDismiss: { isUsageChartExpanded = false }
            ) {
                usageChartExpandedModalBody
            }
        }
        .onAppear {
            if initialUsageChartExpanded && !isUsageChartExpanded {
                isUsageChartExpanded = true
            }
            reloadChartData()
        }
        .onChange(of: usageChartRefreshKey) { _, _ in
            reloadChartData()
        }
        .onKeyPress(.escape) {
            guard isUsageChartExpanded else { return .ignored }
            isUsageChartExpanded = false
            return .handled
        }
        .task(id: skill.id) {
            guard skill.invalid != true,
                  repoInfo == nil,
                  !versionSummary.isUpstreamTracked,
                  model.vault.skillCloudStatus(for: skill) == .localUnsynced
            else { return }
            await model.detectGitHubMatch(for: skill)
        }
        .sheet(isPresented: $showingManualGitHubSheet) {
            manualGitHubLinkSheet
        }
    }

    private func setUsageChartExpanded(_ expanded: Bool) {
        if expanded {
            hoveredChartDayKey = nil
            reloadChartData()
        }
        isUsageChartExpanded = expanded
    }

    private func reloadChartData() {
        hoveredChartDayKey = nil
        if let activeFilter = selectedChartHarnessFilter {
            let summary = model.usageSummary(for: skill)
            if (summary?.count(forHarness: activeFilter) ?? 0) == 0 {
                selectedChartHarnessFilter = nil
            }
        }
        miniStripDailyBuckets = model.usageBuckets(
            for: skill,
            range: model.usageTimeRange,
            maxBuckets: 12
        )
        modalDailyBuckets = model.usageBuckets(
            for: skill,
            range: model.usageTimeRange,
            harness: selectedChartHarnessFilter,
            maxBuckets: 35
        )
        modalRecentRuns = model.recentUsageInvocations(for: skill, harness: selectedChartHarnessFilter, limit: 5)
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        let variants = allVariants
        return Group {
            if variants.count > 1 && skill.invalid != true {
                ViewThatFits(in: .horizontal) {
                    headerRow(variants: variants, fitsIdentity: true)

                    VStack(alignment: .leading, spacing: 10) {
                        headerIdentity(variants: variants)
                        headerTrailingControls
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                headerRow(variants: variants)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.bar)
    }

    private var headerTrailingControls: some View {
        let isVaultManaged = model.vault.skillCloudStatus(for: skill) != .localUnsynced
        return HStack(spacing: 8) {
            VaultSkillInspectorControls(vault: model.vault, skill: skill, versionSummary: versionSummary)
            if !isVaultManaged {
                gitHubMatchHeaderPill
                versionHeaderControls
            }
        }
    }

    private func headerRow(variants: [Skill], fitsIdentity: Bool = false) -> some View {
        HStack(spacing: 14) {
            headerIdentity(variants: variants)
                .fixedSize(horizontal: fitsIdentity, vertical: false)

            Spacer(minLength: 12)

            if skill.invalid != true { headerTrailingControls }
        }
    }

    private func headerIdentity(variants: [Skill]) -> some View {
        HStack(alignment: .center, spacing: 14) {
            skillIconBadge

            VStack(alignment: .leading, spacing: 3) {
                Text(skill.name)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if variants.count > 1 {
                        viewedCopyPicker(variants)
                            .layoutPriority(1)
                    }
                    if let repo = repoInfo {
                        repoScopePill(repo)
                    } else if case .skillVault(let status) = model.originTier(for: skill) {
                        let vaultRepo: String = {
                            switch status {
                            case .synced(let ns, _, _), .localDraft(let ns, _, _), .updateAvailable(let ns, _, _, _):
                                return model.vault.displayRepoOrNamespace(for: ns)
                            case .localUnsynced:
                                return "SkillVault"
                            }
                        }()
                        let fullLabel = model.builtInOrPluginSubtitle(for: skill).map { "\(vaultRepo) · \($0)" } ?? vaultRepo
                        HStack(spacing: 4.5) {
                            FlightNodeGlyph(size: 11.5, color: colorScheme == .dark ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color.accentColor)
                            Text(fullLabel)
                                .fontWeight(.medium)
                        }
                        .foregroundStyle(colorScheme == .dark ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color.accentColor)
                    } else if versionSummary.isForkedFromSkillsSh {
                        let sourceName = versionSummary.provenance.displaySourceName
                        HStack(spacing: 4) {
                            Image(systemName: "tuningfork")
                                .font(.system(size: 10.5))
                            Text(versionSummary.provenance.sourceRef.map { "Forked from \(sourceName) (\($0))" } ?? "Forked from \(sourceName)")
                                .fontWeight(.medium)
                        }
                        .foregroundStyle(Color.purple)
                    } else if versionSummary.isManagedBySkillsSh {
                        let sourceName = versionSummary.provenance.displaySourceName
                        HStack(spacing: 4) {
                            if versionSummary.isGitHubTracked {
                                BrandIconView(appKey: "github", size: 11.5)
                            } else {
                                Image(systemName: "shippingbox.fill")
                                    .font(.system(size: 10.5))
                            }
                            Text(versionSummary.provenance.sourceRef.map { "\(sourceName) · \($0)" } ?? sourceName)
                                .fontWeight(.medium)
                        }
                        .foregroundStyle(colorScheme == .dark ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color.accentColor)
                    } else if case .trackedExternal(let iconKey, let sourceRef, _, _, _, _) = model.originTier(for: skill) {
                        HStack(spacing: 4) {
                            if iconKey == "github" {
                                BrandIconView(appKey: "github", size: 11.5)
                            } else {
                                Image(systemName: "shippingbox.fill")
                                    .font(.system(size: 10.5))
                            }
                            Text(sourceRef?.isEmpty == false ? sourceRef! : (iconKey == "github" ? "GitHub" : "skills.sh"))
                                .fontWeight(.medium)
                        }
                        .foregroundStyle(colorScheme == .dark ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color.accentColor)
                    } else if variants.count <= 1 {
                        let fallbackLabel = model.builtInOrPluginSubtitle(for: skill)
                            ?? (skill.store.key == "shared" ? "Local folder" : skill.store.label)
                        Text(fallbackLabel)
                            .fontWeight(.medium)
                    }
                    Text("·")
                    Text("\(promptLineCount) line\(promptLineCount == 1 ? "" : "s")")
                    Text("·")
                    Text("Updated \(formattedDate(skill.updatedAt))")
                }
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .help(PathUtils.toTilde(skill.realPath, home: model.store.userHome))
            }
        }
    }

    // MARK: - Invisible Versioning Header Controls (Publish + History)

    private var versionSummary: SkillVersionSummary {
        model.versionSummary(for: skill)
    }

    private var nextPublishLabel: String {
        let nextNum = (versionSummary.latestVersion?.versionNumber ?? 0) + 1
        return "v\(nextNum)"
    }

    private var promptLineCount: Int {
        let trimmed = skill.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        return trimmed.components(separatedBy: .newlines).count
    }

    private var versionHeaderControls: some View {
        let summary = versionSummary
        let isUpdatingThis = model.isUpdatingSkillsShSlug == skill.slug
        let isLoadingVersion = skill.invalid != true && model.cachedVersionSummary(for: skill) == nil
        let versionWork = model.versionOperationSlug == skill.slug
            ? model.versionOperationTitle
            : (isLoadingVersion ? "Loading versions…" : nil)
        let isBusy = isUpdatingThis || versionWork != nil
        let dotColor: Color = {
            switch summary.state {
            case .updateAvailable: return .blue
            case .draft, .unpublished, .localEdits: return .orange
            case .clean: return .green
            }
        }()

        return HStack(spacing: 8) {
            Button {
                showingHistoryPopover.toggle()
            } label: {
                HStack(spacing: 6) {
                    if isBusy {
                        ProgressView()
                            .controlSize(.mini)
                        Text(versionWork ?? "Updating…")
                            .font(.system(size: 12.5, weight: .medium))
                    } else {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)
                        Text(summary.statusBadgeText)
                            .font(.system(size: 12.5, weight: .medium))
                        if !summary.history.isEmpty || summary.isUpstreamTracked {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(isBusy)
            .help("View version history and updates")
            .popover(isPresented: $showingHistoryPopover, arrowEdge: .bottom) {
                versionHistoryPopover(summary: summary)
            }

            if summary.hasUnpublishedChanges {
                Button {
                    publishNote = ""
                    publishFailed = false
                    showingPublishPopover = true
                } label: {
                    Label("Publish \(nextPublishLabel)", systemImage: "arrow.up.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.regular)
                .disabled(!model.canEditSkillVersions)
                .popover(isPresented: $showingPublishPopover, arrowEdge: .bottom) {
                    publishVersionPopover
                }
            }
        }
        .sheet(isPresented: $showingUpstreamDiffSheet) {
            upstreamDiffSheet
        }
    }

    private var publishVersionPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Publish \(nextPublishLabel)")
                .font(.system(size: 15, weight: .semibold))

            Text("Saves a clean snapshot of \(skill.name) so you can compare results in Skillemetry or restore later.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("What changed? (optional)", text: $publishNote)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    submitPublish()
                }

            if publishFailed, let error = model.statusBanner {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    showingPublishPopover = false
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)

                Button(model.versionOperationSlug == skill.slug ? "Publishing…" : "Publish \(nextPublishLabel)") {
                    submitPublish()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(!model.canEditSkillVersions)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func submitPublish() {
        guard model.canEditSkillVersions else { return }
        let trimmed = publishNote.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await model.publishSkillVersion(skill, note: trimmed.isEmpty ? nil : trimmed) != nil {
                publishNote = ""
                showingPublishPopover = false
            } else {
                publishFailed = true
            }
        }
    }

    private func installedCommitSha(in commits: [UpstreamCommitEntry], updatedAtIso: String?) -> String? {
        guard let updatedAtIso,
              let installedDate = Self.isoFractionalFormatter.date(from: updatedAtIso) ?? Self.isoBasicFormatter.date(from: updatedAtIso)
        else { return nil }
        for commit in commits {
            if let commitDate = Self.isoFractionalFormatter.date(from: commit.date) ?? Self.isoBasicFormatter.date(from: commit.date),
               commitDate <= installedDate.addingTimeInterval(60) {
                return commit.sha
            }
        }
        return nil
    }

    private func versionHistoryPopover(summary: SkillVersionSummary) -> some View {
        let isUpdatingThis = model.isUpdatingSkillsShSlug == skill.slug
        let historyKey = model.upstreamHistoryKey(for: skill, provenance: summary.provenance)
        let commits = model.cachedUpstreamHistory(for: historyKey)
        let historyError = upstreamHistoryError?.key == historyKey ? upstreamHistoryError?.message : nil
        let installedSha = installedCommitSha(in: commits ?? [], updatedAtIso: summary.provenance.upstreamUpdatedAt)
        let sourceName = summary.provenance.displaySourceName

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(summary.isManagedBySkillsSh ? "\(sourceName) History" : "Version History")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                if summary.state == .localEdits {
                    Text("Local edits")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                } else if summary.state == .updateAvailable {
                    Text("Update available")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                } else if summary.isForkedFromSkillsSh {
                    Text("Forked")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.purple)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.purple.opacity(0.14), in: Capsule())
                } else if summary.hasUnpublishedChanges {
                    Text("Draft")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                }
            }

            if summary.isManagedBySkillsSh && summary.state == .localEdits {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You edited a \(sourceName) skill locally")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Fork it to track your own versions (v1, v2…), or revert back to the clean upstream copy.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 8) {
                        Button("Fork as My Skill (v1)") {
                            showingHistoryPopover = false
                            Task { await model.forkSkillsShSkill(skill) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.purple)
                        .controlSize(.regular)
                        .disabled(!model.canEditSkillVersions)

                        Button(isUpdatingThis ? "Reverting…" : "Revert to \(sourceName)") {
                            Task {
                                showingHistoryPopover = false
                                await model.revertSkillsShSkill(skill)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(isUpdatingThis || !model.canEditSkillVersions)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
                )
            } else if summary.isManagedBySkillsSh && summary.state == .updateAvailable {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("A newer version is available")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Review what changed on \(sourceName) or update directly to the latest version.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("What Changed") {
                        upstreamDiff = nil
                        upstreamDiffError = nil
                        showingHistoryPopover = false
                        showingUpstreamDiffSheet = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(isUpdatingThis)

                    Button {
                        Task {
                            showingHistoryPopover = false
                            await model.updateSkillsShSkill(skill)
                        }
                    } label: {
                        Label(isUpdatingThis ? "Updating…" : "Update", systemImage: "arrow.down.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.blue)
                    .controlSize(.regular)
                    .disabled(isUpdatingThis || !model.canEditSkillVersions)
                }
                .padding(12)
                .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.blue.opacity(0.22), lineWidth: 1)
                )
            }

            if !summary.isManagedBySkillsSh {
                if summary.history.isEmpty {
                    Text("No published versions yet. Click Publish to save v1.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(summary.history) { record in
                                let isCurrent = summary.currentVersion?.versionNumber == record.versionNumber && !summary.hasUnpublishedChanges
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(record.label)
                                                .font(.system(size: 13.5, weight: .semibold))
                                            Text("·")
                                                .foregroundStyle(.secondary)
                                            Text(formattedDate(record.publishedAt))
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(.secondary)
                                            if isCurrent {
                                                Text("Current")
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundStyle(Color.green)
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 1)
                                                    .background(Color.green.opacity(0.14), in: Capsule())
                                            }
                                        }
                                        if let note = record.note, !note.isEmpty {
                                            Text(note)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(2)
                                        }
                                    }
                                    Spacer(minLength: 8)
                                    if !isCurrent {
                                        Button("Restore") {
                                            showingHistoryPopover = false
                                            Task { await model.restoreSkillVersion(skill, versionLabel: record.label) }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(!model.canEditSkillVersions)
                                    }
                                }
                                .padding(11)
                                .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                    .frame(maxHeight: 220)
                }
            }

            if summary.isUpstreamTracked {
                if !summary.isManagedBySkillsSh {
                    Divider()
                }

                HStack {
                    HStack(spacing: 6) {
                        if summary.isForkedFromSkillsSh {
                            Image(systemName: "tuningfork")
                                .font(.system(size: 12, weight: .semibold))
                        } else if summary.isGitHubTracked {
                            BrandIconView(appKey: "github", size: 13)
                        } else {
                            Image(systemName: "shippingbox.fill")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        Text(
                            summary.isForkedFromSkillsSh
                                ? (summary.provenance.sourceRef.map { "Forked from \(sourceName) · \($0)" } ?? "Forked from \(sourceName)")
                                : (summary.provenance.sourceRef.map { "\(sourceName) · \($0)" } ?? sourceName)
                        )
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    }
                    .foregroundStyle(summary.isForkedFromSkillsSh ? Color.purple : Color.blue)
                    Spacer()
                    if summary.isForkedFromSkillsSh {
                        Button(isUpdatingThis ? "Resetting…" : "Reset to Upstream") {
                            Task {
                                showingHistoryPopover = false
                                await model.revertSkillsShSkill(skill)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isUpdatingThis || !model.canEditSkillVersions)
                    } else {
                        Button(model.isCheckingSkillsShUpdates ? "Checking…" : "Check Updates") {
                            Task {
                                await model.checkSkillsShUpdates(for: skill.slug, silent: false)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isCheckingSkillsShUpdates)
                    }
                }

                if let historyError {
                    HStack {
                        Text(historyError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry") { upstreamHistoryRetry += 1 }
                    }
                } else if commits == nil || refreshingUpstreamHistory == historyKey {
                    ProgressView("Loading upstream history…").controlSize(.small)
                }
                if commits?.isEmpty == true {
                    Text("No upstream commits found.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                if let commits, !commits.isEmpty {
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(commits) { commit in
                                let isInstalled = summary.isManagedBySkillsSh && installedSha == commit.sha
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(alignment: .top, spacing: 6) {
                                        Text(commit.message)
                                            .font(.system(size: 13, weight: .medium))
                                            .fixedSize(horizontal: false, vertical: true)
                                        Spacer(minLength: 4)
                                        if isInstalled {
                                            Text("Installed")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(Color.green)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(Color.green.opacity(0.14), in: Capsule())
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        Text(commit.author)
                                        Text("·")
                                        Text(formattedDate(commit.date))
                                    }
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                                .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                    }
                    .frame(minHeight: 200, maxHeight: 340)
                }
            }
        }
        .padding(20)
        .frame(width: 480)
        .task(id: UpstreamHistoryRequest(key: historyKey, retry: upstreamHistoryRetry)) {
            guard showingHistoryPopover, summary.isUpstreamTracked else { return }
            let force = historyError != nil
            upstreamHistoryError = nil
            refreshingUpstreamHistory = historyKey
            defer {
                if !Task.isCancelled { refreshingUpstreamHistory = nil }
            }
            do {
                try await model.fetchSkillsShUpstreamHistory(for: skill, key: historyKey, force: force)
            } catch {
                guard !Task.isCancelled else { return }
                upstreamHistoryError = (historyKey, error.localizedDescription)
            }
        }
    }

    private var upstreamDiffSheet: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("What Changed — \(skill.name)")
                        .font(.system(size: 16, weight: .semibold))
                    if let diff = upstreamDiff {
                        Text("\(diff.fileA) → \(diff.fileB)  (+\(diff.additions) / -\(diff.deletions))")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Close") {
                    showingUpstreamDiffSheet = false
                }
                .buttonStyle(.bordered)

                Button("Update Now") {
                    showingUpstreamDiffSheet = false
                    Task { await model.updateSkillsShSkill(skill) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.blue)
                .disabled(!model.canEditSkillVersions)
            }
            .padding(18)
            .background(.bar)

            Divider()

            if let diff = upstreamDiff {
                if diff.additions == 0 && diff.deletions == 0 {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                        Text("SKILL.md is identical — upstream changes are in companion files inside this skill folder.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.secondary.opacity(0.08))
                    Divider()
                }

                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(diff.lines) { line in
                            HStack(alignment: .top, spacing: 8) {
                                Text(line.lineA.map(String.init) ?? "")
                                    .frame(width: 34, alignment: .trailing)
                                    .foregroundStyle(.secondary)
                                Text(line.lineB.map(String.init) ?? "")
                                    .frame(width: 34, alignment: .trailing)
                                    .foregroundStyle(.secondary)
                                Text(line.type == .add ? "+" : (line.type == .delete ? "−" : " "))
                                    .fontWeight(.bold)
                                    .frame(width: 14, alignment: .center)
                                    .foregroundStyle(upstreamDiffForeground(line.type))
                                Text(line.content)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .foregroundStyle(upstreamDiffForeground(line.type))
                            }
                            .font(.system(size: 12, design: .monospaced))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                line.type == .add ? Color.green.opacity(0.14) :
                                    (line.type == .delete ? Color.red.opacity(0.14) : Color.clear)
                            )
                        }
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                VStack(spacing: 10) {
                    if let upstreamDiffError {
                        Text(upstreamDiffError).foregroundStyle(.secondary)
                        Button("Retry") {
                            self.upstreamDiffError = nil
                            upstreamDiffRetry += 1
                        }
                    } else {
                        ProgressView("Loading changes…").controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 720, height: 520)
        .task(id: upstreamDiffRetry) {
            do {
                let diff = try await model.fetchSkillsShUpstreamDiff(for: skill)
                guard !Task.isCancelled else { return }
                upstreamDiff = diff
            } catch {
                guard !Task.isCancelled else { return }
                upstreamDiffError = error.localizedDescription
            }
        }
    }

    private func upstreamDiffForeground(_ kind: DiffLineKind) -> Color {
        switch kind {
        case .add: return .green
        case .delete: return .red
        case .normal: return .primary
        }
    }

    private var inspectorIconTooltip: String {
        let summary = versionSummary
        if case .skillVault(let status) = model.originTier(for: skill) {
            let label = model.displayOriginLabel(for: skill)
            switch status {
            case .synced(_, _, let ver): return "Synced via SkillVault (\(label) · \(ver))."
            case .localDraft: return "Local edits ready to push to SkillVault (\(label))."
            case .updateAvailable(_, _, _, let remote): return "SkillVault update \(remote) available from \(label)."
            case .localUnsynced: break
            }
        }
        guard summary.isUpstreamTracked else {
            return model.displayOriginLabel(for: skill)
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

    private var skillIconBadge: some View {
        let summary = versionSummary
        let originTier = model.originTier(for: skill)
        let isUpstream = summary.isUpstreamTracked
        let barCutoutColor = colorScheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color(nsColor: .controlBackgroundColor)

        return ZStack(alignment: .bottomTrailing) {
            ZStack {
                if case .skillVault = originTier {
                    FlightNodeAppIconView(size: 44)
                } else if case .trackedExternal(let trackedIconKey, _, _, _, _, _) = originTier {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.14), Color(white: 0.08)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 44, height: 44)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                    BrandIconView(appKey: trackedIconKey, size: trackedIconKey == "github" ? 20 : 18)
                        .foregroundStyle(.white)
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

            if case .trackedExternal = originTier, isUpstream {
                Group {
                    if summary.isForkedFromSkillsSh {
                        ZStack {
                            Circle().fill(Color.purple).frame(width: 18, height: 18)
                            Image(systemName: "tuningfork")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .overlay(Circle().strokeBorder(barCutoutColor, lineWidth: 2))
                    } else if summary.state == .updateAvailable {
                        ZStack {
                            Circle().fill(Color.accentColor).frame(width: 18, height: 18)
                            Image(systemName: "arrow.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                        .overlay(Circle().strokeBorder(barCutoutColor, lineWidth: 2))
                    } else if summary.state == .localEdits {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().strokeBorder(barCutoutColor, lineWidth: 2))
                    } else {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().strokeBorder(barCutoutColor, lineWidth: 2))
                    }
                }
                .offset(x: 4, y: 4)
            }
        }
        .help(inspectorIconTooltip)
    }

    // MARK: - Installed copies

    private func viewedCopyPicker(_ variants: [Skill]) -> some View {
        Picker("Viewing", selection: Binding(
            get: { skill.id },
            set: { model.selectedSkillId = $0 }
        )) {
            ForEach(variants) { variant in
                let repo = ShelfHierarchyAnalyzer.skillRepoInfo(for: variant, apps: model.scanResult.apps, home: model.store.userHome)
                Text(repo.map { "\($0.name) (\($0.scopeDir))" } ?? model.displayOriginLabel(for: variant))
                    .tag(variant.id)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.small)
    }

    private var copyReviewCards: some View {
        ForEach(model.copyReviews(for: skill, allowsLinking: repoInfo == nil)) { review in
            SkillCopyReviewCard(model: model, review: review)
        }
    }

    @ViewBuilder
    private var gitHubMatchHeaderPill: some View {
        if skill.invalid != true, repoInfo == nil, !versionSummary.isUpstreamTracked {
            if let candidate = model.gitHubSuggestion(for: skill) {
                let confTint: Color = candidate.confidence >= 90 ? .green : Color.accentColor
                Button {
                    showingGitHubMatchPopover.toggle()
                } label: {
                    HStack(spacing: 6) {
                        BrandIconView(appKey: "github", size: 12.5)
                        Text("Link \(candidate.repo)?")
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(candidate.confidence)%")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(confTint)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(confTint.opacity(colorScheme == .dark ? 0.14 : 0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(confTint.opacity(0.34), lineWidth: 1)
                    )
                }
                .buttonStyle(TactilePressButtonStyle())
                .help("We're \(candidate.confidence)% confident this skill is from \(candidate.repo)")
                .popover(isPresented: $showingGitHubMatchPopover, arrowEdge: .bottom) {
                    gitHubMatchPopover(candidate: candidate)
                }
                .onChange(of: skill.id) { _, _ in
                    showingGitHubMatchPopover = false
                }
            } else if model.isDetectingGitHubMatch(for: skill) {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Checking GitHub…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }

    private func gitHubMatchPopover(candidate: GitHubRepoCandidate) -> some View {
        let isLinking = model.linkingGitHubSlug == skill.slug
        let confTint: Color = candidate.confidence >= 90 ? .green : Color.accentColor

        return VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.16), Color(white: 0.09)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 32, height: 32)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )
                    BrandIconView(appKey: "github", size: 16)
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 4) {
                    if let repoUrl = candidate.repoUrl {
                        Link(destination: repoUrl) {
                            HStack(spacing: 4) {
                                Text("Is this \(candidate.repo)?")
                                    .font(.system(size: 14, weight: .semibold))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundStyle(Color.accentColor)
                        }
                        .help("Open https://github.com/\(candidate.repo)")
                    } else {
                        Text("Is this \(candidate.repo)?")
                            .font(.system(size: 14, weight: .semibold))
                    }

                    Text("We're \(candidate.confidence)% confident")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(confTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(confTint.opacity(0.14), in: Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.reason)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let fileUrl = candidate.skillFileUrl {
                    Link(destination: fileUrl) {
                        HStack(spacing: 4) {
                            Text(candidate.skillPath)
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                    .help("View \(candidate.skillPath) on GitHub")
                }

                if !candidate.siblings.isEmpty {
                    Text("Also found \(candidate.siblings.count) other local skill\(candidate.siblings.count == 1 ? "" : "s") in this repo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Button(isLinking ? "Linking…" : "Link Repo") {
                    showingGitHubMatchPopover = false
                    Task {
                        await model.linkSkillToGitHub(skill, candidate: candidate, includeSiblings: false)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.small)
                .disabled(isLinking || !model.canEditSkillVersions)

                if !candidate.siblings.isEmpty {
                    Button("Link All \(1 + candidate.siblings.count)") {
                        showingGitHubMatchPopover = false
                        Task {
                            await model.linkSkillToGitHub(skill, candidate: candidate, includeSiblings: true)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLinking || !model.canEditSkillVersions)
                }

                Button("Not this one") {
                    showingGitHubMatchPopover = false
                    model.dismissGitHubMatch(for: skill, repo: candidate.repo)
                }
                .buttonStyle(.link)
                .foregroundStyle(.secondary)
                .controlSize(.small)
                .disabled(isLinking)

                Spacer(minLength: 4)

                Button("Other…") {
                    showingGitHubMatchPopover = false
                    manualGitHubInput = ""
                    manualGitHubError = nil
                    showingManualGitHubSheet = true
                }
                .buttonStyle(.link)
                .controlSize(.small)
                .disabled(isLinking)
            }
        }
        .padding(16)
        .frame(width: 368)
    }

    private var manualGitHubLinkSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(white: 0.16), Color(white: 0.09)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 34, height: 34)
                    BrandIconView(appKey: "github", size: 17)
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Link \(skill.name) to GitHub")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Track upstream updates, diffs, and 1-click updates from a GitHub repo.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }

            TextField("owner/repo or https://github.com/owner/repo", text: $manualGitHubInput)
                .textFieldStyle(.roundedBorder)
                .onSubmit { submitManualGitHubLink() }

            if let error = manualGitHubError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    showingManualGitHubSheet = false
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)

                Button(isLinkingManualGitHub ? "Verifying…" : "Link Repo") {
                    submitManualGitHubLink()
                }
                .buttonStyle(.borderedProminent)
                .disabled(
                    isLinkingManualGitHub
                        || !model.canEditSkillVersions
                        || manualGitHubInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func submitManualGitHubLink() {
        let trimmed = manualGitHubInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isLinkingManualGitHub else { return }
        isLinkingManualGitHub = true
        manualGitHubError = nil
        Task {
            defer { isLinkingManualGitHub = false }
            do {
                try await model.linkSkillToManualGitHub(skill, repoInput: trimmed)
                showingManualGitHubSheet = false
                manualGitHubInput = ""
            } catch {
                manualGitHubError = error.localizedDescription
            }
        }
    }

    // MARK: - Project Scope Header Pill & Popover

    private func repoScopePill(_ repo: SkillRepoInfo) -> some View {
        let isOpen = showingScopePopover
        let fillOpacity: Double = colorScheme == .dark ? (isOpen ? 0.14 : 0.07) : (isOpen ? 0.10 : 0.05)
        let borderOpacity: Double = colorScheme == .dark ? (isOpen ? 0.24 : 0.12) : (isOpen ? 0.18 : 0.10)
        let tintBase: Color = colorScheme == .dark ? .white : .black

        return Button {
            showingScopePopover.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "folder")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(repo.path)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
                    .animation(SkillemetryMotion.disclosure(expanding: isOpen, reduceMotion: reduceMotion), value: isOpen)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tintBase.opacity(fillOpacity), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(tintBase.opacity(borderOpacity), lineWidth: 1)
            )
        }
        .buttonStyle(TactilePressButtonStyle())
        .help("Inspect folder scope and path")
        .popover(isPresented: $showingScopePopover, arrowEdge: .bottom) {
            projectScopePopover(repo)
        }
        .onChange(of: showingScopePopover) { _, open in
            if !open {
                confirmingGlobalMove = false
            }
        }
        .onChange(of: skill.id) { _, _ in
            showingScopePopover = false
            confirmingGlobalMove = false
        }
    }

    private func projectScopePopover(_ repo: SkillRepoInfo) -> some View {
        let loadedByText: String = {
            let labels = repo.harnesses.map(\.label)
            if labels.isEmpty {
                return repo.scopeDir
            }
            return "\(labels.joined(separator: ", ")) (\(repo.scopeDir))"
        }()
        let badgeTint = colorScheme == .dark ? Color(red: 0.35, green: 0.78, blue: 0.98) : Color.accentColor

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text("Project-Scoped Skill")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Text(isPromotedInSession ? "Shared globally" : "1 folder")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isPromotedInSession ? Color.green : badgeTint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(
                        (isPromotedInSession ? Color.green : badgeTint).opacity(0.13),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder((isPromotedInSession ? Color.green : badgeTint).opacity(0.24), lineWidth: 1)
                    )
            }

            Text("Active only when working inside \(repo.name). Keeps repo-specific workflows isolated and version-controlled with the project.")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 7) {
                scopeDetailRow(label: "Folder", value: repo.path)
                scopeDetailRow(label: "Path", value: repo.relativeSkillPath)
                scopeDetailRow(label: "Loaded by", value: loadedByText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(cardBorderColor, lineWidth: 1)
            )

            HStack(spacing: 8) {
                Button("Reveal") {
                    showingScopePopover = false
                    model.store.revealInFinder(skill.realPath)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Copy Path") {
                    model.copyToPasteboard(skill.realPath, label: "Path")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 8)

                if isPromotedInSession {
                    Label("Promoted", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.green)
                } else if !confirmingGlobalMove {
                    Button("Move to Global…") {
                        withAnimation(SkillemetryMotion.disclosure(expanding: true, reduceMotion: reduceMotion)) {
                            confirmingGlobalMove = true
                        }
                    }
                    .buttonStyle(TactilePressButtonStyle())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .disabled(!model.canMutateLibrary)
                }
            }

            if confirmingGlobalMove && !isPromotedInSession {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Move to ~/.agents/skills/\(skill.slug) and link \(repo.relativeSkillPath) to it so every workspace can use this skill?")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Spacer()
                        Button("Cancel") {
                            withAnimation(SkillemetryMotion.disclosure(expanding: false, reduceMotion: reduceMotion)) {
                                confirmingGlobalMove = false
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("Share Globally") {
                            confirmingGlobalMove = false
                            showingScopePopover = false
                            model.promoteToGlobal(skill)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .disabled(!model.canMutateLibrary)
                    }
                }
                .padding(11)
                .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(cardBorderColor, lineWidth: 1)
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -3)))
            }
        }
        .padding(16)
        .frame(width: 368)
    }

    private func scopeDetailRow(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .frame(width: 64, alignment: .leading)

            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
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

    // MARK: - Compact Usage Mini Strip + Shared-Element Chart Modal

    private var usageRangeChartPeriodLabel: String {
        switch model.usageTimeRange {
        case .last7Days: return "Last 7 days"
        case .last30Days: return "Last 30 days"
        case .allTime: return "All time"
        }
    }

    private var usageMiniStripContent: some View {
        let summary = model.usageSummary(for: skill)
        let total = summary?.totalCount ?? 0
        let maxDay = max(1, miniStripDailyBuckets.map(\.totalCount).max() ?? 1)

        return HStack(spacing: 6) {
            Button {
                setUsageChartExpanded(true)
            } label: {
                HStack(spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(total)")
                            .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(total > 0 ? .primary : .secondary)
                        Text(total == 1 ? "use" : "uses")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize()

                    // Compact range-matched sparkline preview
                    HStack(alignment: .bottom, spacing: 1.5) {
                        let barWidth: CGFloat = miniStripDailyBuckets.count <= 10 ? 3 : 2.5
                        ForEach(Array(miniStripDailyBuckets.enumerated()), id: \.element.id) { idx, bucket in
                            let isLast = idx == miniStripDailyBuckets.count - 1
                            let fraction = bucket.totalCount == 0
                                ? 0.14
                                : max(0.22, Double(bucket.totalCount) / Double(maxDay))
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(
                                    bucket.totalCount == 0
                                        ? Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.12)
                                        : (isLast ? Color.accentColor : Color.accentColor.opacity(0.65))
                                )
                                .frame(width: barWidth, height: max(2, CGFloat(fraction) * 16))
                        }
                    }
                    .frame(height: 16, alignment: .bottom)
                    .fixedSize()

                    if model.isIndexingUsage {
                        ProgressView()
                            .controlSize(.mini)
                    } else if let lastUsed = summary?.lastUsedAt {
                        Text(relativeUsageTime(lastUsed))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text("Unused")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer(minLength: 2)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(TactilePressButtonStyle(pressedScale: 0.985))
            .help("Open interactive usage chart")

            Picker("Time Range", selection: $model.usageTimeRange) {
                ForEach(UsageTimeRange.allCases) { range in
                    Text(range.label).tag(range)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.mini)
            .frame(width: 100)
        }
        .padding(.horizontal, 9)
        .frame(height: 36)
    }

    private var usageMiniStrip: some View {
        usageMiniStripContent
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isHoveringMiniStrip
                            ? (colorScheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.05))
                            : cardSurfaceColor
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isHoveringMiniStrip
                            ? (colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.16))
                            : cardBorderColor,
                        lineWidth: 1
                    )
            )
            .onHover { hovering in
                withAnimation(SkillemetryMotion.hover) {
                    isHoveringMiniStrip = hovering
                }
            }
    }

    private var usageChartExpandedModalBody: some View {
        let summary = model.usageSummary(for: skill)
        let totalInRange = selectedChartHarnessFilter.map { summary?.count(forHarness: $0) ?? 0 } ?? (summary?.totalCount ?? 0)
        let sortedHarnesses = (summary?.byHarness ?? [:]).sorted { lhs, rhs in
            lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
        }
        let maxDayCount = max(1, modalDailyBuckets.map(\.totalCount).max() ?? 1)
        let peakBucket = modalDailyBuckets.max { $0.totalCount < $1.totalCount }
        let hoveredBucket = hoveredChartDayKey.flatMap { key in modalDailyBuckets.first(where: { $0.dayKey == key }) }

        return VStack(alignment: .leading, spacing: 16) {
            // Modal header
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(totalInRange)")
                            .font(.system(size: 24, weight: .bold).monospacedDigit())
                            .foregroundStyle(.primary)
                        Text(totalInRange == 1 ? "use" : "uses")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                        if let lastUsed = (selectedChartHarnessFilter == nil ? summary?.lastUsedAt : modalRecentRuns.first?.invokedAt) {
                            Text("· Last \(relativeUsageTime(lastUsed).lowercased())")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    let modalSubtitle: String = {
                        if let activeHarness = selectedChartHarnessFilter {
                            let surfaces = model.usageSurfaceBreakdown(for: skill, in: activeHarness)
                            if !surfaces.isEmpty {
                                let detail = surfaces.map { "\($0.label) \($0.count)" }.joined(separator: " · ")
                                return "\(HarnessCatalog.appLabel(for: activeHarness)) · \(detail)"
                            }
                        }
                        return "\(skill.name) local activity"
                    }()
                    Text(modalSubtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }

                Spacer(minLength: 8)

                Picker("Time Range", selection: $model.usageTimeRange) {
                    ForEach(UsageTimeRange.allCases) { range in
                        Text(range.label).tag(range)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 128)

                Button {
                    setUsageChartExpanded(false)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(TactilePressButtonStyle())
                .help("Close usage chart (Esc)")
            }

            // Interactive harness filter chips
            if !sortedHarnesses.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        chartFilterChip(
                            label: "All",
                            appKey: nil,
                            count: summary?.totalCount ?? 0,
                            isSelected: selectedChartHarnessFilter == nil
                        ) {
                            selectedChartHarnessFilter = nil
                        }
                        ForEach(sortedHarnesses, id: \.key) { item in
                            let surfaceDetail = model.usageSurfaceBreakdown(for: skill, in: item.key)
                                .map { "\($0.label) \($0.count)" }
                                .joined(separator: " · ")
                            chartFilterChip(
                                label: HarnessCatalog.appLabel(for: item.key),
                                appKey: item.key,
                                count: item.value,
                                isSelected: selectedChartHarnessFilter == item.key
                            ) {
                                selectedChartHarnessFilter = (selectedChartHarnessFilter == item.key) ? nil : item.key
                            }
                            .help(surfaceDetail.isEmpty ? "\(HarnessCatalog.appLabel(for: item.key)): \(item.value)" : "\(HarnessCatalog.appLabel(for: item.key)): \(surfaceDetail)")
                        }
                    }
                }
            }

            // Interactive bar chart card
            VStack(alignment: .leading, spacing: 10) {
                // Live hover / summary readout line
                HStack(spacing: 6) {
                    if let active = hoveredBucket {
                        Text(active.label)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("\(active.totalCount) \(active.totalCount == 1 ? "use" : "uses")")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.accentColor)
                        if active.totalCount > 0 && selectedChartHarnessFilter == nil {
                            let breakdown = active.byHarness
                                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                                .prefix(3)
                                .map { "\(HarnessCatalog.appLabel(for: $0.key)) \($0.value)" }
                                .joined(separator: ", ")
                            if !breakdown.isEmpty {
                                Text("· \(breakdown)")
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else if let peak = peakBucket, peak.totalCount > 0 {
                        Text(usageRangeChartPeriodLabel)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("Peak \(peak.totalCount) · \(peak.label)")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No invocations recorded in this period.")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                }
                .frame(height: 18)

                // Bars area
                GeometryReader { chartGeo in
                    let barHeightMax = max(24, chartGeo.size.height - 20)
                    VStack(spacing: 6) {
                        ZStack(alignment: .bottom) {
                            // Subtle top and mid guide hairlines
                            VStack {
                                Divider().opacity(0.35)
                                Spacer()
                                Divider().opacity(0.22)
                                Spacer()
                                Divider().opacity(0.45)
                            }
                            .frame(height: barHeightMax)

                            HStack(alignment: .bottom, spacing: modalDailyBuckets.count <= 14 ? 6 : 3) {
                                ForEach(Array(modalDailyBuckets.enumerated()), id: \.element.id) { idx, bucket in
                                    let isHovered = hoveredChartDayKey == bucket.dayKey
                                    let isLatest = idx == modalDailyBuckets.count - 1
                                    let frac: CGFloat = bucket.totalCount == 0
                                        ? 0.04
                                        : max(0.08, CGFloat(bucket.totalCount) / CGFloat(maxDayCount))

                                    VStack(spacing: 0) {
                                        Spacer(minLength: 0)
                                        RoundedRectangle(cornerRadius: modalDailyBuckets.count <= 14 ? 4 : 2.5, style: .continuous)
                                            .fill(
                                                bucket.totalCount == 0
                                                    ? Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.08)
                                                    : (isHovered
                                                        ? Color.accentColor
                                                        : (isLatest
                                                            ? Color.accentColor.opacity(0.90)
                                                            : Color.accentColor.opacity(0.58)))
                                            )
                                            .frame(height: max(3, barHeightMax * frac))
                                            .animation(
                                                reduceMotion ? nil : SkillemetryMotion.easeOut(duration: 0.20),
                                                value: frac
                                            )
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: barHeightMax)
                                    .contentShape(Rectangle())
                                    .onHover { hovering in
                                        if hovering {
                                            hoveredChartDayKey = bucket.dayKey
                                        } else if hoveredChartDayKey == bucket.dayKey {
                                            hoveredChartDayKey = nil
                                        }
                                    }
                                }
                            }
                            .frame(height: barHeightMax, alignment: .bottom)
                        }

                        // X-axis edge + mid labels
                        HStack {
                            Text(modalDailyBuckets.first?.label ?? "")
                            Spacer()
                            if modalDailyBuckets.count >= 5 {
                                Text(modalDailyBuckets[modalDailyBuckets.count / 2].label)
                                Spacer()
                            }
                            Text("Today")
                        }
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                    }
                }
                .frame(height: 146)
            }
            .padding(14)
            .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(cardBorderColor, lineWidth: 1)
            )

            // Recent runs footer
            VStack(alignment: .leading, spacing: 7) {
                Text("Recent Runs")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                if modalRecentRuns.isEmpty {
                    Text("No recent local runs for this filter.")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(modalRecentRuns) { run in
                            HStack(spacing: 8) {
                                BrandIconView(appKey: run.harness, size: 13)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                Text(HarnessCatalog.appLabel(for: run.harness))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                if let surface = run.surface, !surface.isEmpty {
                                    Text("· \(SkillInvocationRecord.surfaceLabel(for: surface))")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                if let proj = run.projectPath, !proj.isEmpty {
                                    Text("· \((proj as NSString).lastPathComponent)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer(minLength: 6)
                                Text(relativeUsageTime(run.invokedAt))
                                    .font(.system(size: 11.5).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(
                                colorScheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.025),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                        }
                    }
                }
            }
        }
        .padding(20)
    }

    private func chartFilterChip(
        label: String,
        appKey: String?,
        count: Int,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let appKey {
                    BrandIconView(appKey: appKey, size: 12)
                }
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                Text("\(count)")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
            }
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                isSelected ? Color.accentColor.opacity(colorScheme == .dark ? 0.20 : 0.13) : cardSurfaceColor,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : cardBorderColor,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(TactilePressButtonStyle())
    }

    private func relativeUsageTime(_ iso: String) -> String {
        guard let date = UsageDateFormat.parseISO(iso) else { return formattedDate(iso) }
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3_600 { return "\(Int(seconds / 60))m ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600))h ago" }
        let days = Int(seconds / 86_400)
        if days < 30 { return "\(days)d ago" }
        return Self.shortDateFormatter.string(from: date)
    }

    private func rankedHarnesses(_ apps: [DetectedApp]) -> [DetectedApp] {
        apps.sorted { lhs, rhs in
            let cA = model.usageCount(for: skill, in: lhs.key)
            let cB = model.usageCount(for: skill, in: rhs.key)
            if cA != cB { return cA > cB }
            let onA = model.isSkillEnabled(skill, in: lhs.key)
            let onB = model.isSkillEnabled(skill, in: rhs.key)
            if onA != onB { return onA && !onB }
            return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
        }
    }

    private var harnessAvailabilitySection: some View {
        let totalSkillUses = max(1, model.usageCount(for: skill))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Harnesses")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                let projectActiveKeys: Set<String> = {
                    guard let repo = repoInfo else { return [] }
                    var keys = Set(repo.harnesses.map(\.harnessKey))
                    if keys.contains("skills.sh") {
                        keys.formUnion(HarnessCatalog.nativeSharedAgentsApps)
                    }
                    return keys
                }()
                let activeCount: Int = {
                    if repoInfo != nil {
                        return model.primaryHarnesses.count { projectActiveKeys.contains($0.key) }
                    }
                    return model.skillAppEntries(for: skill).count { $0.enabled && $0.kind != .broken }
                }()
                Text("\(activeCount) active")
                    .font(.system(size: 13.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if let repo = repoInfo {
                let activeKeys: Set<String> = {
                    var keys = Set(repo.harnesses.map(\.harnessKey))
                    if keys.contains("skills.sh") {
                        keys.formUnion(HarnessCatalog.nativeSharedAgentsApps)
                    }
                    return keys
                }()
                Text("Controlled by \(repo.scopeDir)/ inside \(repo.path).")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -4)

                let rankedRepoApps = rankedHarnesses(model.primaryHarnesses)
                VStack(spacing: 0) {
                    ForEach(Array(rankedRepoApps.enumerated()), id: \.element.id) { index, app in
                        let isActive = activeKeys.contains(app.key)
                        let count = model.usageCount(for: skill, in: app.key)
                        let share: CGFloat = count > 0 ? max(0.03, CGFloat(count) / CGFloat(totalSkillUses)) : 0
                        let pct = count > 0 ? max(1, Int((Double(count) / Double(totalSkillUses) * 100.0).rounded())) : 0

                        HStack(spacing: 11) {
                            BrandIconView(appKey: app.key, size: 16)
                                .foregroundStyle(isActive ? .primary : .secondary)
                                .frame(width: 20)

                            Text(app.label)
                                .font(.system(size: 14.5, weight: .medium))
                                .foregroundStyle(isActive ? .primary : .secondary)
                                .lineLimit(1)

                            Spacer(minLength: 6)

                            if count > 0 {
                                Text("\(pct)%")
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                Text("\(count)")
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.primary.opacity(0.07), in: Capsule())
                            }

                            Text(isActive ? "Active" : "Inactive")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background {
                            if count > 0 {
                                proportionalShareFill(share: share, isUniversal: false)
                            }
                        }

                        if index < rankedRepoApps.count - 1 {
                            Divider()
                                .padding(.leading, 46)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(cardBorderColor, lineWidth: 1)
                )
            } else {
                groupedHarnessList(rankedHarnesses(model.primaryHarnesses), totalSkillUses: totalSkillUses)
            }
        }
    }

    private func groupedHarnessList(_ apps: [DetectedApp], totalSkillUses: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                harnessSwitchRow(app, totalSkillUses: totalSkillUses)

                if index < apps.count - 1 {
                    Divider()
                        .padding(.leading, 46)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorderColor, lineWidth: 1)
        )
    }

    private func proportionalShareFill(share: CGFloat, isUniversal: Bool) -> some View {
        GeometryReader { barProxy in
            LinearGradient(
                colors: [
                    Color.accentColor.opacity(colorScheme == .dark ? (isUniversal ? 0.22 : 0.17) : (isUniversal ? 0.14 : 0.10)),
                    Color.accentColor.opacity(colorScheme == .dark ? (isUniversal ? 0.08 : 0.06) : (isUniversal ? 0.05 : 0.03))
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.34 : 0.24))
                    .frame(width: 1.5)
            }
            .frame(width: barProxy.size.width, height: barProxy.size.height)
            .scaleEffect(x: min(1.0, max(0.0, share)), y: 1.0, anchor: .leading)
            .animation(reduceMotion ? nil : SkillemetryMotion.easeOut(duration: 0.24), value: share)
        }
        .allowsHitTesting(false)
    }

    private func harnessSwitchRow(_ app: DetectedApp, totalSkillUses: Int) -> some View {
        let entry = model.skillAppEntries(for: skill).first { $0.app == app.key }
        let isUniversalRow = isUniversalSharedSkill && HarnessCatalog.nativeSharedAgentsApps.contains(app.key)
        let isEnabled: Bool = {
            if isUniversalRow {
                return model.primaryHarnesses
                    .filter { HarnessCatalog.nativeSharedAgentsApps.contains($0.key) }
                    .contains { model.isSkillEnabled(skill, in: $0.key) }
            }
            return model.isSkillEnabled(skill, in: app.key)
        }()
        let pathText = entry?.path ?? "\(app.path)/\(skill.slug)"
        let harnessUsageCount = model.usageCount(for: skill, in: app.key)
        let share: CGFloat = harnessUsageCount > 0
            ? max(0.03, CGFloat(harnessUsageCount) / CGFloat(max(1, totalSkillUses)))
            : 0
        let pct = harnessUsageCount > 0
            ? max(1, Int((Double(harnessUsageCount) / Double(max(1, totalSkillUses)) * 100.0).rounded()))
            : 0
        let surfaceBreakdown = model.usageSurfaceBreakdown(for: skill, in: app.key)
        let usageHelpText: String = {
            let base = "\(harnessUsageCount) \(harnessUsageCount == 1 ? "use" : "uses") (\(pct)%) in \(app.label)"
            guard !surfaceBreakdown.isEmpty else { return base }
            let detail = surfaceBreakdown.map { "\($0.label) \($0.count)" }.joined(separator: " · ")
            return "\(base) — \(detail)"
        }()
        let rowHelpText: String = {
            let tildePath = PathUtils.toTilde(pathText, home: model.store.userHome)
            guard app.key == "claude", let surfaces = entry?.surfaces, !surfaces.isEmpty else {
                return tildePath
            }
            let hasCode = surfaces.contains("Code")
            let hasCowork = surfaces.contains("Cowork")
            if hasCode && hasCowork {
                return "\(tildePath) · Active in Claude Code (Desktop & CLI) and Cowork"
            } else if hasCowork {
                return "\(tildePath) · Active in Claude Desktop (Cowork / My Uploads)"
            } else {
                return "\(tildePath) · Claude Code (Desktop & CLI)"
            }
        }()

        return HStack(spacing: 10) {
            BrandIconView(appKey: app.key, size: 16)
                .foregroundStyle(isEnabled ? .primary : .secondary)
                .frame(width: 20)

            HStack(spacing: 6) {
                Text(app.label)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(isEnabled ? .primary : .secondary)
                    .lineLimit(1)

                if isUniversalRow {
                    Image(systemName: "globe")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 17, height: 17)
                        .background(Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.12), in: Circle())
                        .help("Universal harness — shared via ~/.agents/skills. Toggles together with other Universal harnesses.")
                }

                if entry?.kind == .broken {
                    Text("Broken")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.14), in: Capsule())
                }
            }

            Spacer(minLength: 6)

            if harnessUsageCount > 0 {
                HStack(spacing: 6) {
                    Text("\(pct)%")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Text("\(harnessUsageCount)")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .help(usageHelpText)
            } else if app.deliveryKind == .cloudExport {
                Text("—")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.tertiary)
                    .help("Local usage stats unavailable for cloud harnesses")
            }

            Toggle(
                app.label,
                isOn: Binding(
                    get: { isEnabled },
                    set: { newValue in
                        if isUniversalRow {
                            model.requestToggleUniversalHarnesses(skill, enabled: newValue)
                        } else {
                            model.requestToggleSkillApp(skill, appKey: app.key)
                        }
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(Color.accentColor)
            .disabled(!model.canMutateLibrary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            ZStack {
                if harnessUsageCount > 0 {
                    proportionalShareFill(share: share, isUniversal: isUniversalRow)
                }
                if isUniversalRow && isHoveringUniversalRow {
                    Color.accentColor.opacity(colorScheme == .dark ? 0.08 : 0.05)
                }
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            if isUniversalRow {
                withAnimation(SkillemetryMotion.hover) {
                    isHoveringUniversalRow = hovering
                }
            }
        }
        .help(rowHelpText)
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

    private func instructionsColumn(scrolls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("Instructions")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Picker("Instructions Format", selection: $showRawPrompt) {
                    Text("Rendered").tag(false)
                    Text("Raw").tag(true)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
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

            Group {
                if scrolls {
                    ScrollView { instructionsContent }
                        .frame(maxHeight: .infinity)
                } else {
                    instructionsContent
                }
            }
            .frame(maxWidth: .infinity)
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

    private var instructionsContent: some View {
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

    // MARK: - Bottom Footer Bar

    private var bottomFooterBar: some View {
        ViewThatFits(in: .horizontal) {
            footerActions(compact: false)
            footerActions(compact: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
        .background(.bar)
    }

    private func footerActions(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                model.store.revealInFinder(skill.realPath)
            } label: {
                if compact { Label("Reveal in Finder", systemImage: "folder").labelStyle(.iconOnly) }
                else { Text("Reveal in Finder") }
            }
            .help("Reveal in Finder")
            .buttonStyle(.bordered)
            .controlSize(.large)

            Button {
                model.store.openInDefaultEditor(skill.realPath)
            } label: {
                if compact { Label("Open SKILL.md", systemImage: "doc.text").labelStyle(.iconOnly) }
                else { Text("Open SKILL.md") }
            }
            .help("Open SKILL.md")
            .buttonStyle(.bordered)
            .controlSize(.large)

            Menu {
                if let repoUrl = versionSummary.provenance.githubRepoUrl {
                    Button("Open on GitHub") {
                        NSWorkspace.shared.open(repoUrl)
                    }
                }
                if versionSummary.isGitHubTracked {
                    Button("Unlink GitHub Repo") {
                        Task { await model.unlinkSkillFromGitHub(skill) }
                    }
                    .disabled(!model.canEditSkillVersions)
                    Divider()
                } else if !versionSummary.isUpstreamTracked
                    && model.vault.skillCloudStatus(for: skill) == .localUnsynced
                    && repoInfo == nil
                    && skill.invalid != true
                    && !GitHubSkillMatcher.isBuiltInHarnessSkill(realPath: skill.realPath, storeKey: skill.store.key)
                {
                    Button("Link to GitHub Repo…") {
                        manualGitHubInput = ""
                        manualGitHubError = nil
                        showingManualGitHubSheet = true
                    }
                    .disabled(!model.canEditSkillVersions)
                    Button("Find Matching GitHub Repo") {
                        Task { await model.detectGitHubMatch(for: skill, force: true) }
                    }
                    Divider()
                }
                Button("Copy Skill Path") {
                    model.copyToPasteboard(skill.realPath, label: "Path")
                }
                Button("Reveal .zip Archive") {
                    model.revealSkillZip(skill)
                }
                .disabled(!model.canMutateLibrary)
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

            if model.isSkillMutationPending(skill), let progress = model.pendingMutation {
                footerProgress(progress, compact: compact)
            } else if model.revealingSkillZipID == skill.id, let progress = model.exportProgress {
                footerProgress(progress, compact: compact)
            }

            Spacer()

            Button {
                model.openSkillemetryEvaluation(for: skill)
            } label: {
                Text(compact ? "Evaluate" : "Evaluate in Skillemetry →")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.accentColor)
            .controlSize(.large)

            if let onClose {
                let shouldCaptureCancel = model.pendingConfirmation == nil && !model.showingCommandK && !isUsageChartExpanded
                if shouldCaptureCancel {
                    Button("Done") {
                        onClose()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .keyboardShortcut(.cancelAction)
                } else {
                    Button("Done") {
                        onClose()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
        }
    }

    @ViewBuilder
    private func footerProgress(_ message: String, compact: Bool) -> some View {
        if compact {
            ProgressView().controlSize(.small).accessibilityLabel(message).help(message)
        } else {
            ProgressView(message).controlSize(.small)
        }
    }

    private func formattedDate(_ iso: String) -> String {
        let date = Self.isoFractionalFormatter.date(from: iso) ?? Self.isoBasicFormatter.date(from: iso)
        guard let date else { return "Unknown" }
        return Self.shortDateFormatter.string(from: date)
    }
}
