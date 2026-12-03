import AppKit
import SkillShelfCore
import SwiftUI

// MARK: - 3-Step Zero-Terminal Guided Setup Sheet
// Locked design: Step 1 Quiet Native → Step 2 Two Cards → Step 3 2-Card Dry-Run Summary

struct VaultGuidedSetupSheet: View {
    @Bindable var model: AppModel
    var onDismiss: () -> Void

    enum SetupStep: Int {
        case signIn = 1
        case repo = 2
        case syncSkills = 3
    }

    enum RepoChoice: Hashable {
        case existingSkills
        case createNew
    }

    enum Step3Tab {
        case download
        case upload
    }

    @State private var manualStepOverride: SetupStep? = nil
    @State private var repoChoice: RepoChoice = .createNew
    @State private var newRepoVisibility: String = "private"
    @State private var didSeedRepoChoice: Bool = false

    @State private var step3Tab: Step3Tab = .upload
    @State private var step3Query: String = ""
    @State private var selectedUploadSlugs: Set<String> = []
    @State private var didSeedUploadSelection: Bool = false
    @State private var syncedCount: Int? = nil
    @State private var completedDownloadCount: Int = 0

    private var vault: VaultAppState { model.vault }

    private var currentStep: SetupStep {
        if !vault.isSignedIn { return .signIn }
        if let override = manualStepOverride { return override }
        if !vault.localState.repoLinked { return .repo }
        return .syncSkills
    }

    private var sheetWidth: CGFloat {
        switch currentStep {
        case .signIn: return 490
        case .repo: return 600
        case .syncSkills: return 580
        }
    }

    /// Exact `<user>/skills` match (never partial substring matches like `skillshelf` or `skillemetry`).
    private var existingSkillsRepo: VaultGitHubRepoCandidate? {
        let ns = vault.activeDefaultNamespace.lowercased()
        return vault.gitHubRepos.first {
            $0.repo.lowercased() == "skills" && $0.owner.lowercased() == ns
        } ?? vault.gitHubRepos.first { $0.repo.lowercased() == "skills" }
    }

    /// Suggested new repo name: `<user>/skills` when no `/skills` exists; `<user>/skillvault` only as alternative.
    private var suggestedNewRepoShortName: String {
        existingSkillsRepo == nil ? "skills" : "skillvault"
    }

    private var suggestedNewRepoFullName: String {
        "\(vault.activeDefaultNamespace)/\(suggestedNewRepoShortName)"
    }

    private var authoredUploadSkills: [Skill] {
        let ranked = model.scanResult.skills.sorted {
            ShelfHierarchyAnalyzer.rankSkillCopy($0) < ShelfHierarchyAnalyzer.rankSkillCopy($1)
        }
        var seen = Set<String>()
        var authored: [Skill] = []
        for skill in ranked {
            let key = skill.slug.lowercased()
            guard seen.insert(key).inserted else { continue }
            let summary = model.versionSummary(for: skill)
            guard vault.isAuthoredUploadCandidate(skill, versionSummary: summary) else { continue }
            authored.append(skill)
        }
        return authored.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var activeRepoName: String {
        vault.localState.githubRepo ?? suggestedNewRepoFullName
    }

    private var activeRepoVisibility: String {
        if let vis = vault.lastLinkedRepoVisibility, !vis.isEmpty {
            return vis.lowercased()
        }
        if let vis = vault.me?.personalNamespace?.githubVisibility, !vis.isEmpty {
            return vis.lowercased()
        }
        return vault.localState.repoLinked ? "public" : newRepoVisibility
    }

    private var isPublicRepo: Bool {
        activeRepoVisibility == "public"
    }

    var body: some View {
        VStack(spacing: 0) {
            // Minimal header: 3-dot progress pill + close button
            HStack {
                progressDots
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Close")
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 10)

            // Active step content
            Group {
                switch currentStep {
                case .signIn:
                    signInStepView
                case .repo:
                    repoStepView
                case .syncSkills:
                    syncSkillsStepView
                }
            }

            if let err = vault.lastError, !err.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(err)
                }
                .font(.caption)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
            }
        }
        .frame(width: sheetWidth)
        .onAppear {
            vault.lastError = nil
        }
        .task(id: currentStep) {
            if currentStep == .repo {
                if vault.gitHubRepos.isEmpty {
                    await vault.loadGitHubRepos()
                }
                seedRepoChoiceIfNeeded()
            } else if currentStep == .syncSkills {
                seedUploadSelectionIfNeeded()
            }
        }
        .onChange(of: vault.gitHubRepos) { _, _ in
            seedRepoChoiceIfNeeded()
        }
    }

    private func seedRepoChoiceIfNeeded() {
        guard !didSeedRepoChoice else { return }
        if existingSkillsRepo != nil {
            repoChoice = .existingSkills
        } else {
            repoChoice = .createNew
        }
        didSeedRepoChoice = true
    }

    private func seedUploadSelectionIfNeeded() {
        guard !didSeedUploadSelection else { return }
        didSeedUploadSelection = true
        if isPublicRepo {
            // Opt-in by default for any public repo so nothing private leaks unintentionally
            selectedUploadSlugs = []
        } else {
            selectedUploadSlugs = Set(authoredUploadSkills.map(\.slug))
        }
        let hasCloudDownloads = !vault.vaultProfileSkills.isEmpty || !vault.lastImportedSkills.isEmpty
        step3Tab = authoredUploadSkills.isEmpty && hasCloudDownloads ? .download : .upload
    }

    private var progressDots: some View {
        HStack(spacing: 6) {
            ForEach([SetupStep.signIn, .repo, .syncSkills], id: \.rawValue) { step in
                let isDone = currentStep.rawValue > step.rawValue
                let isActive = currentStep == step
                Capsule()
                    .fill(isDone ? Color.green : (isActive ? Color.accentColor : Color.primary.opacity(0.18)))
                    .frame(width: isActive ? 20 : 7, height: 7)
            }
        }
    }

    // MARK: - Step 1: Quiet Native (Locked)

    private var signInStepView: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 52, height: 52)
                    .overlay {
                        Image(systemName: "icloud.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.accentColor)
                    }

                VStack(spacing: 6) {
                    Text("Sync with GitHub")
                        .font(.title3.weight(.semibold))
                    Text("Back up your skills to a GitHub repository and use them across devices.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 340)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 28)

            Divider()

            HStack {
                Button("Cancel") { onDismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    vault.startBrowserSignIn()
                } label: {
                    Text("Sign in with GitHub")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(vault.isBusy)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
    }

    // MARK: - Step 2: Two Cards (Locked)

    private var repoStepView: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 15) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Where should your skills live?")
                            .font(.title3.weight(.semibold))
                        Text(
                            existingSkillsRepo != nil
                                ? "Use your existing \(existingSkillsRepo!.fullName) repo or start a separate one."
                                : "Create \(suggestedNewRepoFullName) on GitHub to back up your skills."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if vault.isLoadingGitHubRepos {
                        ProgressView().controlSize(.small)
                    }
                }

                // Two side-by-side decision cards
                if let existing = existingSkillsRepo {
                    HStack(alignment: .top, spacing: 12) {
                        twoCardOption(
                            isSelected: repoChoice == .existingSkills,
                            action: { repoChoice = .existingSkills }
                        ) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(existing.fullName)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    visibilityPill(existing.visibility)
                                }
                                Text(existing.description?.isEmpty == false ? existing.description! : "Link your existing repo and import its skills.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }

                        twoCardOption(
                            isSelected: repoChoice == .createNew,
                            action: { repoChoice = .createNew }
                        ) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("New \(suggestedNewRepoShortName)")
                                    .font(.callout.weight(.semibold))
                                Text("Create \(suggestedNewRepoFullName) and keep your /skills repo separate.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 4)
                                visibilitySegmentedControl
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    HStack(alignment: .top, spacing: 12) {
                        twoCardOption(
                            isSelected: repoChoice == .createNew && newRepoVisibility == "private",
                            action: {
                                repoChoice = .createNew
                                newRepoVisibility = "private"
                            }
                        ) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(suggestedNewRepoFullName)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    visibilityPill("private")
                                }
                                Text("Visible only to you. Best for work or personal prompts.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }

                        twoCardOption(
                            isSelected: repoChoice == .createNew && newRepoVisibility == "public",
                            action: {
                                repoChoice = .createNew
                                newRepoVisibility = "public"
                            }
                        ) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(suggestedNewRepoFullName)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 6)
                                    visibilityPill("public")
                                }
                                Text("Anyone on GitHub can browse or install your skills.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 6)
            .padding(.bottom, 20)

            Divider()

            HStack {
                Button("Not now") { onDismiss() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await commitSelectedRepo() }
                } label: {
                    if vault.isBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(repoPrimaryButtonLabel)
                            .fontWeight(.semibold)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(vault.isBusy || vault.isLoadingGitHubRepos)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
    }

    private var repoPrimaryButtonLabel: String {
        switch repoChoice {
        case .existingSkills:
            return "Link \(existingSkillsRepo?.fullName ?? suggestedNewRepoFullName)"
        case .createNew:
            return "Create \(suggestedNewRepoFullName) (\(newRepoVisibility))"
        }
    }

    private func commitSelectedRepo() async {
        let ok: Bool
        switch repoChoice {
        case .existingSkills:
            if let existing = existingSkillsRepo {
                ok = await vault.linkOrCreateGitHubRepo(
                    repoName: existing.repo,
                    owner: existing.owner,
                    visibility: existing.visibility,
                    create: false
                )
            } else {
                ok = false
            }
        case .createNew:
            ok = await vault.linkOrCreateGitHubRepo(
                repoName: suggestedNewRepoShortName,
                visibility: newRepoVisibility,
                create: true
            )
        }
        if ok {
            didSeedUploadSelection = false
            syncedCount = nil
            manualStepOverride = .syncSkills
            seedUploadSelectionIfNeeded()
        }
    }

    @ViewBuilder
    private func twoCardOption<Content: View>(
        isSelected: Bool,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Button(action: action) {
            content()
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(
                            isSelected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.1),
                            lineWidth: isSelected ? 1.5 : 1
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var visibilitySegmentedControl: some View {
        HStack(spacing: 2) {
            ForEach(["private", "public"], id: \.self) { vis in
                let active = newRepoVisibility == vis
                Button {
                    repoChoice = .createNew
                    newRepoVisibility = vis
                } label: {
                    Text(vis.capitalized)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(active ? Color.primary.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                        .foregroundStyle(active ? .primary : .secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }

    private func visibilityPill(_ visibility: String) -> some View {
        let isPublic = visibility.lowercased() == "public"
        return Text(isPublic ? "Public" : "Private")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(
                isPublic ? Color.orange.opacity(0.16) : Color.primary.opacity(0.08),
                in: Capsule()
            )
            .foregroundStyle(isPublic ? Color.orange : Color.secondary)
    }

    // MARK: - Step 3: 2-Card Dry-Run Summary (Download & Upload ONLY)

    private var syncSkillsStepView: some View {
        let uploadCandidates = authoredUploadSkills
        let selectedUploads = uploadCandidates.filter { selectedUploadSlugs.contains($0.slug) }
        let downloadItems: [VaultImportedSkillBrief] = {
            var merged: [VaultImportedSkillBrief] = []
            var seenIds = Set<String>()
            // Prefer live profileLock / vault skills so reopening on an already-linked repo stays current
            for entry in vault.vaultProfileSkills {
                if seenIds.insert(entry.vaultId.lowercased()).inserted {
                    merged.append(
                        VaultImportedSkillBrief(
                            slug: entry.slug,
                            vaultId: entry.vaultId,
                            version: entry.label,
                            status: "cloud"
                        )
                    )
                }
            }
            for imported in vault.lastImportedSkills {
                if seenIds.insert(imported.vaultId.lowercased()).inserted {
                    merged.append(imported)
                }
            }
            return merged
        }()
        let downloadCount = downloadItems.count
        let uploadCount = selectedUploads.count

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                if let syncedCount {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Synced with \(activeRepoName)")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.green)
                            Text(doneSummaryText(downloaded: completedDownloadCount, uploaded: syncedCount))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Done") { onDismiss() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    .padding(14)
                    .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.green.opacity(0.3))
                    )
                } else {
                    // Header row
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("What will happen")
                                .font(.title3.weight(.semibold))
                            HStack(spacing: 5) {
                                Text(activeRepoName)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.primary)
                                Text("· \(activeRepoVisibility)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(activeRepoVisibility == "public" ? "Public on GitHub" : "Private")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(
                                activeRepoVisibility == "public" ? Color.orange.opacity(0.16) : Color.primary.opacity(0.08),
                                in: Capsule()
                            )
                            .foregroundStyle(activeRepoVisibility == "public" ? Color.orange : Color.secondary)
                    }

                    if isPublicRepo {
                        Text("This repository is public. Skills start unchecked — pick only what you want visible on GitHub.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.orange.opacity(0.28))
                            )
                    }

                    // 2 equal 50/50 cards: Download to Mac & Upload to GitHub (no 114 built-in card)
                    HStack(spacing: 10) {
                        summaryStatCard(
                            prefix: "↓",
                            count: downloadCount,
                            label: downloadCount == 0 ? "Download to Mac (empty)" : "Download to Mac",
                            accent: downloadCount > 0 ? .green : .secondary,
                            isSelected: step3Tab == .download
                        ) {
                            step3Tab = .download
                        }

                        summaryStatCard(
                            prefix: "↑",
                            count: uploadCount,
                            label: "Upload to GitHub",
                            accent: uploadCount > 0 ? .accentColor : .secondary,
                            isSelected: step3Tab == .upload
                        ) {
                            step3Tab = .upload
                        }
                    }

                    // Focused inset detail list for the active card (scales cleanly to 100+ skills)
                    let trimmedQuery = step3Query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let filteredDownloads = trimmedQuery.isEmpty
                        ? downloadItems
                        : downloadItems.filter {
                            $0.slug.lowercased().contains(trimmedQuery)
                                || $0.vaultId.lowercased().contains(trimmedQuery)
                        }
                    let filteredUploads = trimmedQuery.isEmpty
                        ? uploadCandidates
                        : uploadCandidates.filter {
                            $0.name.lowercased().contains(trimmedQuery)
                                || $0.slug.lowercased().contains(trimmedQuery)
                                || $0.description.lowercased().contains(trimmedQuery)
                        }
                    let activeTotalCount = (step3Tab == .download) ? downloadItems.count : uploadCandidates.count
                    let showListControls = activeTotalCount > 6

                    VStack(spacing: 0) {
                        if showListControls {
                            HStack(spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    TextField("Filter \(activeTotalCount) skills…", text: $step3Query)
                                        .textFieldStyle(.plain)
                                        .font(.caption)
                                    if !step3Query.isEmpty {
                                        Button {
                                            step3Query = ""
                                        } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                                if step3Tab == .upload {
                                    let visibleSlugs = filteredUploads.map(\.slug)
                                    let allVisibleSelected = !visibleSlugs.isEmpty && visibleSlugs.allSatisfy { selectedUploadSlugs.contains($0) }
                                    Button(allVisibleSelected ? "Clear" : "Select all") {
                                        if allVisibleSelected {
                                            for slug in visibleSlugs { selectedUploadSlugs.remove(slug) }
                                        } else {
                                            for slug in visibleSlugs { selectedUploadSlugs.insert(slug) }
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(Color.accentColor)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)

                            Divider()
                        }

                        if step3Tab == .download {
                            if downloadItems.isEmpty {
                                Text("Nothing to download — \(activeRepoName) has no skills yet.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                            } else if filteredDownloads.isEmpty {
                                Text("No matching skills.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 0) {
                                        ForEach(Array(filteredDownloads.enumerated()), id: \.element.id) { idx, item in
                                            if idx > 0 { Divider().padding(.leading, 14) }
                                            HStack {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(formatSkillTitle(item.slug))
                                                        .font(.callout.weight(.medium))
                                                    Text(item.vaultId)
                                                        .font(.caption2.monospaced())
                                                        .foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                Text("Synced")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(.green)
                                                    .padding(.horizontal, 8)
                                                    .padding(.vertical, 2)
                                                    .background(Color.green.opacity(0.14), in: Capsule())
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, showListControls ? 8 : 10)
                                        }
                                    }
                                }
                                .frame(maxHeight: showListControls ? 260 : 220)
                            }
                        } else {
                            if uploadCandidates.isEmpty {
                                Text("No unpublished local skills found — you're ready to go.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                            } else if filteredUploads.isEmpty {
                                Text("No matching skills.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 0) {
                                        ForEach(Array(filteredUploads.enumerated()), id: \.element.id) { idx, skill in
                                            if idx > 0 { Divider().padding(.leading, 14) }
                                            let isChecked = selectedUploadSlugs.contains(skill.slug)
                                            HStack(spacing: 12) {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(skill.name)
                                                        .font(.callout.weight(.medium))
                                                    if !skill.description.isEmpty {
                                                        Text(skill.description)
                                                            .font(.caption)
                                                            .foregroundStyle(.secondary)
                                                            .lineLimit(1)
                                                    }
                                                }
                                                Spacer(minLength: 8)
                                                Toggle("", isOn: Binding(
                                                    get: { isChecked },
                                                    set: { next in
                                                        if next { selectedUploadSlugs.insert(skill.slug) }
                                                        else { selectedUploadSlugs.remove(skill.slug) }
                                                    }
                                                ))
                                                .toggleStyle(.checkbox)
                                                .labelsHidden()
                                            }
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                if isChecked { selectedUploadSlugs.remove(skill.slug) }
                                                else { selectedUploadSlugs.insert(skill.slug) }
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, showListControls ? 8 : 10)
                                        }
                                    }
                                }
                                .frame(maxHeight: showListControls ? 260 : 220)
                            }
                        }
                    }
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09))
                    )
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 4)
            .padding(.bottom, 18)

            if syncedCount == nil {
                Divider()
                HStack {
                    Button("Back") {
                        manualStepOverride = .repo
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)

                    Spacer()

                    if uploadCount > 0 || downloadCount > 0 {
                        Button("Skip") { onDismiss() }
                            .buttonStyle(.bordered)
                    }

                    Button {
                        if uploadCount == 0 && downloadCount == 0 {
                            onDismiss()
                        } else {
                            Task {
                                await vault.performBatch {
                                    var pulled = 0
                                    if downloadCount > 0 {
                                        if let report = await vault.syncAllPinnedSkills() {
                                            pulled = report.synced.count
                                        }
                                    }
                                    var pushed = 0
                                    if uploadCount > 0 && vault.lastError == nil {
                                        pushed = await vault.publishSelectedLocalSkills(selectedUploads)
                                    }
                                    if vault.activeConflict != nil {
                                        // Dismiss setup sheet so Conflict Resolution sheet can present cleanly
                                        onDismiss()
                                    } else if vault.lastError == nil {
                                        completedDownloadCount = pulled
                                        syncedCount = pushed
                                    }
                                }
                            }
                        }
                    } label: {
                        if vault.isBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(step3PrimaryLabel(downloaded: downloadCount, uploadCount: uploadCount))
                                .fontWeight(.semibold)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(vault.isBusy)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
            }
        }
    }

    private func summaryStatCard(
        prefix: String,
        count: Int,
        label: String,
        accent: Color,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(prefix) \(count)")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(accent)
                Text(label)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.14) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.09),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func step3PrimaryLabel(downloaded: Int, uploadCount: Int) -> String {
        if downloaded > 0 && uploadCount > 0 { return "Sync Skills" }
        if uploadCount > 0 { return "Push \(uploadCount) Skill\(uploadCount == 1 ? "" : "s")" }
        if downloaded > 0 { return "Download \(downloaded) Skill\(downloaded == 1 ? "" : "s")" }
        return "Finish"
    }

    private func doneSummaryText(downloaded: Int, uploaded: Int) -> String {
        var parts: [String] = []
        if downloaded > 0 { parts.append("\(downloaded) downloaded") }
        if uploaded > 0 { parts.append("\(uploaded) pushed") }
        return parts.isEmpty ? "Repository linked" : parts.joined(separator: " · ")
    }

    private func formatSkillTitle(_ slug: String) -> String {
        slug.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

// MARK: - Dismissible Library Setup Banner

struct VaultSetupBanner: View {
    @Bindable var vault: VaultAppState

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "icloud.and.arrow.up")
                .foregroundStyle(Color.accentColor)
            Text("Back up and sync your skills across Macs and cloud agents with GitHub.")
                .font(.callout)
            Spacer()
            Button("Set Up Sync") {
                vault.showingSetupSheet = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                vault.dismissSetupBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial)
    }
}

// MARK: - In-Place Cloud Harness Connect Card (Grok Bot, Claude Duet, Dot)

struct CloudHarnessConnectCard: View {
    @Bindable var vault: VaultAppState
    let harnessKey: String
    let harnessLabel: String

    @State private var copiedKind: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BrandIconView(appKey: harnessKey, size: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect \(harnessLabel) via SkillVault")
                        .font(.callout.weight(.semibold))
                    Text(
                        vault.isSignedIn
                            ? "Sync your pinned skills into \(harnessLabel) with a read-only token — your GitHub login stays private."
                            : "Sign in with GitHub once to sync skills into \(harnessLabel) via MCP, 1-line command, or .zip."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if let copiedKind {
                    Text("Copied \(copiedKind)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }
            }

            if vault.isSignedIn {
                HStack(spacing: 8) {
                    Button {
                        Task {
                            if let tok = await vault.ensureHarnessToken(for: harnessKey, label: harnessLabel) {
                                copy(vault.mcpConfigSnippet(token: tok.token), kind: "MCP config")
                            }
                        }
                    } label: {
                        Label("Copy Remote MCP", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(vault.isBusy)

                    Button {
                        Task {
                            if let tok = await vault.ensureHarnessToken(for: harnessKey, label: harnessLabel) {
                                copy(vault.bootstrapCommand(tokenOverride: tok.token), kind: "sync command")
                            }
                        }
                    } label: {
                        Label("Copy 1-Line Sync", systemImage: "terminal")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vault.isBusy)

                    Button {
                        Task { _ = await vault.downloadSignedBundleToDownloads() }
                    } label: {
                        Label("Download .zip", systemImage: "arrow.down.doc")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vault.isBusy)
                }
            } else {
                Button("Set Up Cloud Sync with GitHub") {
                    vault.showingSetupSheet = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func copy(_ text: String, kind: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedKind = kind
    }
}
