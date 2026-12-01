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

    private var hasVariantDrift: Bool {
        let variants = allVariants
        guard variants.count > 1 else { return false }
        return variants.contains { $0.apps.contains { $0.drifted == true } }
            || Set(variants.map { $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines) }).count > 1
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
                        repoScopePill(repo)
                    } else if versionSummary.isForkedFromSkillsSh {
                        HStack(spacing: 4) {
                            Image(systemName: "tuningfork")
                                .font(.system(size: 10.5))
                            Text(versionSummary.provenance.sourceRef.map { "Forked from skills.sh (\($0))" } ?? "Forked from skills.sh")
                                .fontWeight(.medium)
                        }
                        .foregroundStyle(Color.purple)
                    } else if versionSummary.isManagedBySkillsSh {
                        HStack(spacing: 4) {
                            Image(systemName: "shippingbox.fill")
                                .font(.system(size: 10.5))
                            Text(versionSummary.provenance.sourceRef.map { "skills.sh · \($0)" } ?? "skills.sh")
                                .fontWeight(.medium)
                        }
                        .foregroundStyle(colorScheme == .dark ? Color(red: 0.49, green: 0.75, blue: 1.0) : Color.accentColor)
                    } else {
                        Text(skill.store.label)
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

            Spacer(minLength: 12)

            if skill.invalid != true { versionHeaderControls }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(.bar)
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
                        if !summary.history.isEmpty || summary.provenance.kind == .skillsSh {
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

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(summary.isManagedBySkillsSh ? "skills.sh History" : "Version History")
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
                        Text("You edited a skills.sh skill locally")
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

                        Button(isUpdatingThis ? "Reverting…" : "Revert to skills.sh") {
                            Task {
                                showingHistoryPopover = false
                                await model.revertSkillsShSkill(skill)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                        .disabled(isUpdatingThis)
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
                        Text("Review what changed on skills.sh or update directly to the latest version.")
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
                    .disabled(isUpdatingThis)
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

            if summary.provenance.kind == .skillsSh {
                if !summary.isManagedBySkillsSh {
                    Divider()
                }

                HStack {
                    Label(
                        summary.isForkedFromSkillsSh
                            ? (summary.provenance.sourceRef.map { "Forked from skills.sh · \($0)" } ?? "Forked from skills.sh")
                            : (summary.provenance.sourceRef.map { "skills.sh · \($0)" } ?? "skills.sh"),
                        systemImage: summary.isForkedFromSkillsSh ? "tuningfork" : "shippingbox.fill"
                    )
                    .font(.system(size: 13, weight: .semibold))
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
                        .disabled(isUpdatingThis)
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
            guard showingHistoryPopover, summary.provenance.kind == .skillsSh else { return }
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
            }
            .padding(18)
            .background(.bar)

            Divider()

            if let diff = upstreamDiff {
                ScrollView([.vertical, .horizontal], showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(diff.lines) { line in
                            HStack(spacing: 8) {
                                Text(line.type == .add ? "+" : (line.type == .delete ? "-" : " "))
                                    .font(.system(size: 12.5, weight: .bold, design: .monospaced))
                                    .frame(width: 14)
                                Text(line.content)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .textSelection(.enabled)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 2)
                            .background(
                                line.type == .add ? Color.green.opacity(0.14) :
                                    (line.type == .delete ? Color.red.opacity(0.14) : Color.clear)
                            )
                        }
                    }
                    .padding(.vertical, 10)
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

    private var inspectorIconTooltip: String {
        let summary = versionSummary
        guard summary.provenance.kind == .skillsSh else {
            return skill.store.label
        }
        let repo = summary.provenance.sourceRef ?? "skills.sh"
        if summary.isForkedFromSkillsSh {
            let ver = summary.currentVersion?.label ?? "v1"
            return "Forked from a skills.sh skill originally maintained in \(repo) — now tracking your own versions (\(ver))."
        }
        switch summary.state {
        case .updateAvailable:
            return "This skill is a skills.sh skill maintained from \(repo). An update is available."
        case .localEdits:
            return "This skill is a skills.sh skill maintained from \(repo), with local edits."
        default:
            return "This skill is a skills.sh skill maintained from \(repo) (up to date)."
        }
    }

    private var skillIconBadge: some View {
        let summary = versionSummary
        let isSkillsSh = summary.provenance.kind == .skillsSh
        let barCutoutColor = colorScheme == .dark ? Color(nsColor: .windowBackgroundColor) : Color(nsColor: .controlBackgroundColor)

        return ZStack(alignment: .bottomTrailing) {
            ZStack {
                if isSkillsSh {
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
                    BrandIconView(appKey: "skills.sh", size: 18)
                        .foregroundStyle(.white)
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.accentColor.gradient)
                        .frame(width: 44, height: 44)
                    if let appKey = skill.store.appKey {
                        BrandIconView(appKey: appKey, size: 20)
                            .foregroundStyle(.white)
                    } else if repoInfo != nil || skill.store.key.hasPrefix("workspace:") {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            }

            if isSkillsSh {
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

    // MARK: - Multi-Location Switcher Bar

    private var multiLocationSwitcherBar: some View {
        let hasDrift = hasVariantDrift
        return HStack(spacing: 12) {
            Text("Locations (\(allVariants.count))")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.secondary)

            if hasDrift {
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
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(TactilePressButtonStyle())
                        .accessibilityAddTraits(isCurrent ? .isSelected : [])
                    }
                }
            }

            Spacer()

            if hasDrift && allVariants.count >= 2 {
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

    private var harnessAvailabilitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Harnesses")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                let activeCount = model.skillAppEntries(for: skill).count { $0.enabled && $0.kind != .broken }
                Text("\(activeCount) active")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
            }

            if isUniversalSharedSkill {
                let universalKeys = HarnessCatalog.nativeSharedAgentsApps
                let universalApps = model.primaryHarnesses.filter { universalKeys.contains($0.key) }
                let dedicatedApps = model.primaryHarnesses.filter { !universalKeys.contains($0.key) }
                let isUniversalActive = universalApps.contains { model.isSkillEnabled(skill, in: $0.key) }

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
                            .disabled(!model.canMutateLibrary)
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
                Text("Controlled by \(repo.scopeDir)/ inside \(repo.path).")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, -4)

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
        let entry = model.skillAppEntries(for: skill).first { $0.app == app.key }
        let isEnabled = model.isSkillEnabled(skill, in: app.key)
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
            .disabled(!model.canMutateLibrary)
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
                ProgressView(progress).controlSize(.small)
            } else if model.revealingSkillZipID == skill.id, let progress = model.exportProgress {
                ProgressView(progress)
                    .controlSize(.small)
            }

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
