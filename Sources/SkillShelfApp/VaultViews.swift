import AppKit
import SkillShelfCore
import SwiftUI

// MARK: - Settings → SkillVault Tab

struct VaultSettingsTabView: View {
    @Bindable var vault: VaultAppState
    @State private var baseUrlDraft: String = ""
    @State private var manualTokenDraft: String = ""
    @State private var showingAdvanced: Bool = false
    @State private var repoNameDraft: String = "skillvault"
    @State private var repoVisibility: String = "private"
    @State private var copiedLabel: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            accountCard

            if vault.isSignedIn {
                namespaceAndRepoCard
                cloudHarnessesCard
            }

            advancedCard

            if let error = vault.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let notice = vault.lastNotice, !notice.isEmpty {
                Label(notice, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            baseUrlDraft = vault.baseUrl
            Task { await vault.refreshStatus(onlyIfMissingProfile: true) }
        }
    }

    private var accountCard: some View {
        cardGroup {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vault.isSignedIn ? "Connected to SkillVault" : "Sign in with GitHub")
                        .font(.callout.weight(.medium))
                    Text(
                        vault.isSignedIn
                            ? "Signed in as \(vault.me?.user.handle ?? vault.localState.accountHandle ?? "user")"
                            : "Connect your GitHub account to sync skills across devices and cloud agents."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if vault.isSignedIn {
                    Button("Refresh") {
                        Task { await vault.refreshStatus() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vault.isBusy)

                    Button("Sign Out") {
                        vault.signOut()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vault.isBusy)
                } else {
                    Button("Sign in with GitHub") {
                        vault.startBrowserSignIn()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(vault.isBusy)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var advancedCard: some View {
        cardGroup {
            DisclosureGroup(isExpanded: $showingAdvanced) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Server")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField(VaultLocalState.defaultServiceBaseUrl, text: $baseUrlDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .onSubmit {
                                vault.updateBaseUrl(baseUrlDraft)
                                baseUrlDraft = vault.baseUrl
                            }
                        if baseUrlDraft.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) != vault.baseUrl {
                            Button("Save") {
                                vault.updateBaseUrl(baseUrlDraft)
                                baseUrlDraft = vault.baseUrl
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }

                    if !vault.isSignedIn {
                        HStack(spacing: 8) {
                            SecureField("Paste CLI token (sv_...)", text: $manualTokenDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption.monospaced())
                            Button("Connect") {
                                let token = manualTokenDraft
                                manualTokenDraft = ""
                                Task { await vault.signInWithToken(token, baseUrl: baseUrlDraft) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(manualTokenDraft.trimmingCharacters(in: .whitespaces).isEmpty || vault.isBusy)
                        }
                    }
                }
                .padding(.top, 8)
            } label: {
                Text("Advanced (self-hosted server or CLI token)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private var namespaceAndRepoCard: some View {
        cardGroup {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Default Namespace")
                        .font(.callout.weight(.medium))
                    Text("Published skills use <namespace>--<slug> on disk.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Picker(
                    "",
                    selection: Binding(
                        get: { vault.activeDefaultNamespace },
                        set: { vault.setDefaultNamespace($0) }
                    )
                ) {
                    ForEach(vault.availableNamespaces, id: \.self) { ns in
                        Text(ns).tag(ns)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().padding(.leading, 14)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("GitHub Skills Repo")
                        .font(.callout.weight(.medium))
                    if vault.localState.repoLinked, let repo = vault.localState.githubRepo {
                        Text(repo)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Create a private repo to store skill versions in GitHub.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if !vault.localState.repoLinked {
                    Picker("", selection: $repoVisibility) {
                        Text("Private").tag("private")
                        Text("Public").tag("public")
                    }
                    .labelsHidden()
                    .frame(width: 82)

                    Button("Create Repo") {
                        Task {
                            await vault.linkOrCreateGitHubRepo(
                                repoName: repoNameDraft,
                                visibility: repoVisibility,
                                create: true
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vault.isBusy)
                } else {
                    Text("Linked")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var cloudHarnessesCard: some View {
        cardGroup {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cloud Harnesses & Remote MCP")
                            .font(.callout.weight(.medium))
                        Text("Scoped read-only tokens for Grok Bot, Dot, Claude Duet, and MCP.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let copiedLabel {
                        Text("Copied \(copiedLabel)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                }

                HStack(spacing: 8) {
                    Button("Mint & Copy Token") {
                        Task {
                            if let minted = await vault.mintCloudHarnessToken(name: "skillshelf-cloud") {
                                copyToPasteboard(minted.token, label: "token")
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(vault.isBusy)

                    Button("Copy curl Bootstrap") {
                        copyToPasteboard(vault.bootstrapCommand(), label: "bootstrap")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Copy MCP URL") {
                        copyToPasteboard(vault.mcpEndpointUrl, label: "MCP URL")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    private func copyToPasteboard(_ text: String, label: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedLabel = label
    }

    private func cardGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - Add SkillVault Pack Sheet (Sidebar → Packs `+`)

struct AddVaultPackSheet: View {
    @Bindable var vault: VaultAppState
    var onDismiss: () -> Void

    @State private var input: String = ""
    @State private var pinCurrentRelease: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Add SkillVault Pack")
                    .font(.headline)
                Spacer()
                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            Text("Enter a team pack slug (e.g. realie/marketing) or paste a shareable invite token.")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("realie/marketing or svi_...", text: $input)
                .textFieldStyle(.roundedBorder)
                .font(.body.monospaced())
                .onSubmit { submit() }

            Toggle("Pin current release (do not track automatic updates)", isOn: $pinCurrentRelease)
                .font(.caption)

            if let error = vault.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { onDismiss() }
                    .buttonStyle(.bordered)
                Button(vault.isBusy ? "Subscribing…" : "Add Pack") { submit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vault.isBusy)
            }
        }
        .onAppear {
            vault.lastError = nil
            if !vault.pendingPackInviteInput.isEmpty {
                input = vault.pendingPackInviteInput
                vault.pendingPackInviteInput = ""
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    private func submit() {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !vault.isBusy else { return }
        Task {
            if await vault.subscribePack(rawInput: trimmed, pinned: pinCurrentRelease) {
                onDismiss()
            }
        }
    }
}

// MARK: - Human-Readable Update Freshness Formatter (Count + Date)

enum VaultUpdateCopyFormatter {
    static func parseISODate(_ raw: String?) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = fractional.date(from: raw) {
            return parsed
        }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    static func shortDateLabel(
        from date: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        guard let date else { return nil }
        if calendar.isDate(date, inSameDayAs: now) {
            return "today"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? "MMM d" : "MMM d, yyyy"
        return formatter.string(from: date)
    }

    static func shortDateLabel(
        fromISO raw: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        shortDateLabel(from: parseISODate(raw), now: now, calendar: calendar)
    }

    static func externalUpdateSubtitle(
        updatesBehind: Int?,
        latestCommittedAt: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let count = max(1, updatesBehind ?? 1)
        let countText = "\(count) update\(count == 1 ? "" : "s")"
        if let dateStr = shortDateLabel(fromISO: latestCommittedAt, now: now, calendar: calendar) {
            return "\(countText) · Updated \(dateStr)"
        }
        return "\(countText) available"
    }

    static func personalUpdateSubtitle(
        currentLabel: String,
        remoteLabel: String,
        localVersionNumber: Int?,
        remoteVersionNumber: Int,
        publishedAt: String?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let inferredLocal = localVersionNumber
            ?? Int(currentLabel.lowercased().replacingOccurrences(of: "v", with: ""))
        let delta = inferredLocal.map { max(1, remoteVersionNumber - $0) } ?? 1
        let versionPart = delta > 1
            ? "\(currentLabel) → \(remoteLabel) (\(delta) updates)"
            : "\(currentLabel) → \(remoteLabel)"
        if let dateStr = shortDateLabel(fromISO: publishedAt, now: now, calendar: calendar) {
            return "\(versionPart) · Updated \(dateStr)"
        }
        return versionPart
    }

    static func localDraftSubtitle(
        baseLabel: String?,
        editedDate: Date?,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> String {
        let nextLabel: String? = {
            guard let baseLabel,
                  let num = Int(baseLabel.lowercased().replacingOccurrences(of: "v", with: ""))
            else { return nil }
            return "v\(num + 1)"
        }()
        let editedPart: String = {
            if let dateStr = shortDateLabel(from: editedDate, now: now, calendar: calendar) {
                return "Edited \(dateStr)"
            }
            return "Edited locally"
        }()
        if let nextLabel {
            return "\(editedPart) · ready for \(nextLabel)"
        }
        return "\(editedPart) · ready to push"
    }

    static func latestModificationDate(at directoryPath: String) -> Date? {
        let fm = FileManager.default
        let skillMd = (directoryPath as NSString).appendingPathComponent("SKILL.md")
        var newest = (try? fm.attributesOfItem(atPath: skillMd)[.modificationDate]) as? Date
        guard let enumerator = fm.enumerator(atPath: directoryPath) else {
            return newest
        }
        var scanned = 0
        while let rel = enumerator.nextObject() as? String {
            if rel.hasPrefix(".git") || rel.hasPrefix(".DS_Store") { continue }
            scanned += 1
            if scanned > 64 { break }
            let full = (directoryPath as NSString).appendingPathComponent(rel)
            if let mtime = (try? fm.attributesOfItem(atPath: full)[.modificationDate]) as? Date {
                if newest == nil || mtime > newest! {
                    newest = mtime
                }
            }
        }
        return newest
    }
}

// MARK: - Toolbar Cloud Badge (Directional) & Vault-Only Popover (Count + Date)

struct CloudPopoverSyncedRow: Identifiable {
    enum StateKind {
        case synced(subtitle: String)
        case pullRemote(namespace: String, slug: String, version: String, subtitle: String)
        case pullExternal(entry: VaultLockSkillEntry, subtitle: String)
        case pushDraft(skill: Skill, namespace: String)
        case updateExternal(id: String, vaultId: String, subtitle: String)
    }

    let id: String
    let title: String
    let sourceTag: String
    let subtitle: String
    let state: StateKind
    let isExternal: Bool
    let externalId: String?
    let externalVaultId: String?
    let externalTrackMode: String?

    var isUpdate: Bool {
        switch state {
        case .pullRemote, .pullExternal, .updateExternal: return true
        case .pushDraft, .synced: return false
        }
    }

    var isPush: Bool {
        if case .pushDraft = state { return true }
        return false
    }

    var isPending: Bool {
        isUpdate || isPush
    }

    var sortPriority: Int {
        switch state {
        case .updateExternal: return 0
        case .pullRemote, .pullExternal: return 1
        case .pushDraft: return 2
        case .synced: return 3
        }
    }
}

struct VaultToolbarStatusButton: View {
    @Bindable var model: AppModel
    @Binding var isPresented: Bool

    private var vault: VaultAppState { model.vault }

    var body: some View {
        let sum = vault.isSignedIn
            ? model.cachedToolbarVaultSummary {
                VaultCloudPopoverView.computeDetailedSummary(model: model)
            }
            : (total: 0, updates: 0, pushes: 0)

        Button {
            isPresented.toggle()
        } label: {
            if vault.isSignedIn {
                if vault.isBusy {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Syncing…")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 6)
                } else if sum.updates > 0 && sum.pushes > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "icloud")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text("↓ \(sum.updates)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .monospacedDigit()
                        Text("·")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.tertiary)
                        Text("↑ \(sum.pushes)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 6)
                } else if sum.updates > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "icloud")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text("↓ \(sum.updates)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 6)
                } else if sum.pushes > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "icloud")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.primary)
                        Text("↑ \(sum.pushes)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.primary)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 6)
                } else {
                    Image(systemName: "checkmark.icloud")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            } else {
                HStack(spacing: 5) {
                    FlightNodeGlyph(size: 13, color: .secondary)
                    Text("SkillVault")
                        .font(.system(size: 12.5, weight: .medium))
                }
                .padding(.horizontal, 4)
            }
        }
        .help(toolbarTooltip(sum: sum))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VaultCloudPopoverView(model: model) {
                isPresented = false
            }
        }
    }

    private func toolbarTooltip(sum: (total: Int, updates: Int, pushes: Int)) -> String {
        guard vault.isSignedIn else { return "Set up Cloud Sync" }
        if vault.isBusy { return "Syncing SkillVault…" }
        if sum.updates > 0 && sum.pushes > 0 {
            return "\(sum.updates) update\(sum.updates == 1 ? "" : "s") · \(sum.pushes) to push"
        }
        if sum.updates > 0 {
            return "\(sum.updates) update\(sum.updates == 1 ? "" : "s") available"
        }
        if sum.pushes > 0 {
            return "\(sum.pushes) local edit\(sum.pushes == 1 ? "" : "s") to push"
        }
        return "SkillVault · Up to date"
    }
}

struct VaultCloudPopoverView: View {
    @Bindable var model: AppModel
    var onDismiss: () -> Void

    private var vault: VaultAppState { model.vault }

    static func computeSummary(model: AppModel) -> (synced: Int, pending: Int) {
        let detailed = computeDetailedSummary(model: model)
        return (synced: detailed.total, pending: detailed.updates + detailed.pushes)
    }

    static func computeDetailedSummary(model: AppModel) -> (total: Int, updates: Int, pushes: Int) {
        let rows = buildSyncedRows(model: model)
        return (
            total: rows.count,
            updates: rows.filter(\.isUpdate).count,
            pushes: rows.filter(\.isPush).count
        )
    }

    static func buildSyncedRows(model: AppModel) -> [CloudPopoverSyncedRow] {
        let vault = model.vault
        // Rank duplicate copies by store priority so Vault popover always inspects & pushes the canonical copy.
        let rankedSkills = model.scanResult.skills.sorted {
            ShelfHierarchyAnalyzer.rankSkillCopy($0) < ShelfHierarchyAnalyzer.rankSkillCopy($1)
        }
        let localCopiesBySlug = Dictionary(grouping: rankedSkills, by: { $0.slug.lowercased() })
        let localBySlug = Dictionary(
            rankedSkills.map { ($0.slug.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let localByCanonicalPath = Dictionary(
            rankedSkills.map { skill -> (String, Skill) in
                let expanded = PathUtils.expandTilde(skill.realPath, home: vault.client.store.userHome)
                return (URL(fileURLWithPath: expanded).standardizedFileURL.path, skill)
            },
            uniquingKeysWith: { first, _ in first }
        )

        var rows: [CloudPopoverSyncedRow] = []

        for entry in vault.allProfileSkills {
            if entry.isExternal, let ext = entry.external {
                let sourceLabel = ext.sourceKind == "skills_sh" ? "skills.sh" : "GitHub"
                let localSkill = localBySlug[entry.folderName.lowercased()] ?? localBySlug[entry.slug.lowercased()]
                let displayTitle = entry.vaultId

                if ext.updateAvailable {
                    let sub = VaultUpdateCopyFormatter.externalUpdateSubtitle(
                        updatesBehind: ext.updatesBehind,
                        latestCommittedAt: ext.latestCommittedAt
                    )
                    rows.append(CloudPopoverSyncedRow(
                        id: entry.id,
                        title: displayTitle,
                        sourceTag: sourceLabel,
                        subtitle: sub,
                        state: .updateExternal(id: ext.id, vaultId: entry.vaultId, subtitle: sub),
                        isExternal: true,
                        externalId: ext.id,
                        externalVaultId: entry.vaultId,
                        externalTrackMode: ext.trackMode
                    ))
                } else if localSkill == nil {
                    let sub: String = {
                        if let dateStr = VaultUpdateCopyFormatter.shortDateLabel(
                            fromISO: ext.committedAt ?? entry.publishedAt
                        ) {
                            return "Ready to download · Updated \(dateStr)"
                        }
                        return "Ready to download"
                    }()
                    rows.append(CloudPopoverSyncedRow(
                        id: entry.id,
                        title: displayTitle,
                        sourceTag: sourceLabel,
                        subtitle: sub,
                        state: .pullExternal(entry: entry, subtitle: sub),
                        isExternal: true,
                        externalId: ext.id,
                        externalVaultId: entry.vaultId,
                        externalTrackMode: ext.trackMode
                    ))
                } else {
                    let sub = ext.isAutoTrack ? "Auto-updating · Up to date" : "Pinned · Up to date"
                    rows.append(CloudPopoverSyncedRow(
                        id: entry.id,
                        title: displayTitle,
                        sourceTag: sourceLabel,
                        subtitle: sub,
                        state: .synced(subtitle: sub),
                        isExternal: true,
                        externalId: ext.id,
                        externalVaultId: entry.vaultId,
                        externalTrackMode: ext.trackMode
                    ))
                }
            } else {
                let folderLower = entry.folderName.lowercased()
                let syncedRecord = vault.localState.syncedSkills[folderLower]
                let pathMatchedLocal: Skill? = {
                    guard let savedLocal = syncedRecord?.localPath, !savedLocal.isEmpty else { return nil }
                    let expanded = PathUtils.expandTilde(savedLocal, home: vault.client.store.userHome)
                    let canonical = URL(fileURLWithPath: expanded).standardizedFileURL.path
                    return localByCanonicalPath[canonical]
                }()
                let localSkill: Skill? = {
                    if let matched = pathMatchedLocal { return matched }
                    if let namespaced = localBySlug[folderLower] { return namespaced }
                    let bareCopies = localCopiesBySlug[entry.slug.lowercased()] ?? []
                    // Prefer any copy whose canonical disk hash matches the Vault snapshot verbatim
                    if !entry.contentHash.isEmpty,
                       let exactMatch = bareCopies.first(where: { copy in
                           let dir = PathUtils.expandTilde(copy.realPath, home: vault.client.store.userHome)
                           return vault.cachedCanonicalHash(at: dir) == entry.contentHash
                       })
                    {
                        return exactMatch
                    }
                    if let bare = bareCopies.first,
                       vault.skillCloudStatus(for: bare) != .localUnsynced
                    {
                        return bare
                    }
                    return nil
                }()
                let displayTitle = localSkill?.name ?? formatTitle(entry.slug)
                let ownerTag = entry.sourcePack != nil ? "Shared" : "Yours"

                if let localSkill {
                    let cloudStatus = vault.skillCloudStatus(for: localSkill)
                    switch cloudStatus {
                    case .updateAvailable(let ns, let slug, let currentLabel, let remoteLabel):
                        let sub = VaultUpdateCopyFormatter.personalUpdateSubtitle(
                            currentLabel: currentLabel,
                            remoteLabel: remoteLabel,
                            localVersionNumber: syncedRecord?.versionNumber,
                            remoteVersionNumber: entry.versionNumber,
                            publishedAt: entry.publishedAt
                        )
                        rows.append(CloudPopoverSyncedRow(
                            id: entry.id,
                            title: displayTitle,
                            sourceTag: ownerTag,
                            subtitle: sub,
                            state: .pullRemote(namespace: ns, slug: slug, version: remoteLabel, subtitle: sub),
                            isExternal: false,
                            externalId: nil,
                            externalVaultId: nil,
                            externalTrackMode: nil
                        ))
                    case .localDraft(let ns, _, let baseLabel):
                        let resolvedDir = PathUtils.expandTilde(localSkill.realPath, home: vault.client.store.userHome)
                        let editedDate = VaultUpdateCopyFormatter.latestModificationDate(at: resolvedDir)
                        let sub = VaultUpdateCopyFormatter.localDraftSubtitle(
                            baseLabel: baseLabel ?? entry.label,
                            editedDate: editedDate
                        )
                        rows.append(CloudPopoverSyncedRow(
                            id: entry.id,
                            title: displayTitle,
                            sourceTag: ownerTag,
                            subtitle: sub,
                            state: .pushDraft(skill: localSkill, namespace: ns),
                            isExternal: false,
                            externalId: nil,
                            externalVaultId: nil,
                            externalTrackMode: nil
                        ))
                    case .synced(_, _, let label):
                        let sub = "\(label) · Up to date"
                        rows.append(CloudPopoverSyncedRow(
                            id: entry.id,
                            title: displayTitle,
                            sourceTag: ownerTag,
                            subtitle: sub,
                            state: .synced(subtitle: sub),
                            isExternal: false,
                            externalId: nil,
                            externalVaultId: nil,
                            externalTrackMode: nil
                        ))
                    case .localUnsynced:
                        let resolvedDir = PathUtils.expandTilde(localSkill.realPath, home: vault.client.store.userHome)
                        let workingHash = vault.cachedCanonicalHash(at: resolvedDir)
                        if workingHash == entry.contentHash {
                            let sub = "\(entry.label) · Up to date"
                            rows.append(CloudPopoverSyncedRow(
                                id: entry.id,
                                title: displayTitle,
                                sourceTag: ownerTag,
                                subtitle: sub,
                                state: .synced(subtitle: sub),
                                isExternal: false,
                                externalId: nil,
                                externalVaultId: nil,
                                externalTrackMode: nil
                            ))
                        } else {
                            let sub: String = {
                                if let dateStr = VaultUpdateCopyFormatter.shortDateLabel(fromISO: entry.publishedAt) {
                                    return "\(entry.label) · Updated \(dateStr)"
                                }
                                return "\(entry.label) · Ready to download"
                            }()
                            rows.append(CloudPopoverSyncedRow(
                                id: entry.id,
                                title: displayTitle,
                                sourceTag: ownerTag,
                                subtitle: sub,
                                state: .pullRemote(
                                    namespace: entry.namespace,
                                    slug: entry.slug,
                                    version: entry.label,
                                    subtitle: sub
                                ),
                                isExternal: false,
                                externalId: nil,
                                externalVaultId: nil,
                                externalTrackMode: nil
                            ))
                        }
                    }
                } else {
                    let sub: String = {
                        if let dateStr = VaultUpdateCopyFormatter.shortDateLabel(fromISO: entry.publishedAt) {
                            return "\(entry.label) · Updated \(dateStr)"
                        }
                        return "\(entry.label) · Ready to download"
                    }()
                    rows.append(CloudPopoverSyncedRow(
                        id: entry.id,
                        title: displayTitle,
                        sourceTag: ownerTag,
                        subtitle: sub,
                        state: .pullRemote(
                            namespace: entry.namespace,
                            slug: entry.slug,
                            version: entry.label,
                            subtitle: sub
                        ),
                        isExternal: false,
                        externalId: nil,
                        externalVaultId: nil,
                        externalTrackMode: nil
                    ))
                }
            }
        }

        return rows.sorted { a, b in
            if a.sortPriority != b.sortPriority { return a.sortPriority < b.sortPriority }
            return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
        }
    }

    private static func formatTitle(_ slug: String) -> String {
        slug.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    var body: some View {
        Group {
            if vault.isSignedIn {
                signedInContent
            } else {
                signedOutContent
            }
        }
        .task {
            await vault.refreshStatus()
        }
    }

    private var signedOutContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                cloudBrandTile
                VStack(alignment: .leading, spacing: 2) {
                    Text("SkillVault Cloud")
                        .font(.callout.weight(.semibold))
                    Text("Sync your skills across Macs and cloud agents.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                onDismiss()
                vault.showingSetupSheet = true
            } label: {
                Text("Set Up Cloud Sync")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
        .padding(16)
        .frame(width: 320)
    }

    private var signedInContent: some View {
        let syncedRows = Self.buildSyncedRows(model: model)
        let updatesCount = syncedRows.filter(\.isUpdate).count
        let pushesCount = syncedRows.filter(\.isPush).count
        let actionCount = updatesCount + pushesCount
        let repoTitle = vault.localState.githubRepo
            ?? vault.me?.user.handle
            ?? vault.localState.accountHandle
            ?? "SkillVault"

        let headerStatus: (text: String, color: Color) = {
            if vault.isBusy {
                return ("Syncing…", Color.accentColor)
            }
            if updatesCount > 0 && pushesCount > 0 {
                return (
                    "\(updatesCount) update\(updatesCount == 1 ? "" : "s") · \(pushesCount) to push",
                    Color.accentColor
                )
            }
            if updatesCount > 0 {
                return (
                    "\(updatesCount) update\(updatesCount == 1 ? "" : "s") available",
                    Color.accentColor
                )
            }
            if pushesCount > 0 {
                return (
                    "\(pushesCount) local edit\(pushesCount == 1 ? "" : "s") to push",
                    .secondary
                )
            }
            return ("Up to date", .green)
        }()

        let footerCtaLabel: String = {
            if vault.isBusy { return "Syncing…" }
            if updatesCount > 0 && pushesCount == 0 {
                return "Update All (\(updatesCount))"
            }
            if pushesCount > 0 && updatesCount == 0 {
                return "Push All (\(pushesCount))"
            }
            return "Sync All"
        }()

        return VStack(spacing: 0) {
            // Header (Vault-only — no Local tab clutter)
            HStack(alignment: .center, spacing: 10) {
                cloudBrandTile

                VStack(alignment: .leading, spacing: 1) {
                    Text(repoTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(headerStatus.text)
                        .font(.system(size: 11))
                        .foregroundStyle(headerStatus.color)
                }

                Spacer(minLength: 8)

                Text("\(syncedRows.count) in Vault")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            // Vault skills list
            if syncedRows.isEmpty {
                emptyStateView(
                    title: "No skills in Vault",
                    subtitle: "Open any skill in your library and choose Add to Cloud."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(syncedRows.enumerated()), id: \.element.id) { idx, row in
                            if idx > 0 { Divider().padding(.leading, 14) }
                            syncedRowView(row)
                        }
                    }
                }
                .frame(maxHeight: 340)
            }

            if let error = vault.lastError, !error.isEmpty {
                Divider()
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
            }

            Divider()

            // Footer
            HStack(spacing: 8) {
                Button("View in Library") {
                    model.sidebarSelection = .vaultCloud
                    onDismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    onDismiss()
                    vault.showingSetupSheet = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Cloud Sync Setup")

                Spacer(minLength: 8)

                if actionCount > 0 {
                    Button(footerCtaLabel) {
                        Task { await syncAllPending(rows: syncedRows) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(vault.isBusy)
                } else {
                    HStack(spacing: 6) {
                        Text("All synced")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.green)
                        Button {
                            Task {
                                await vault.performBatch {
                                    _ = await vault.checkExternalUpdates(applyPinned: false, silent: true)
                                    await vault.refreshStatus()
                                }
                            }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("Check for updates")
                        .disabled(vault.isBusy)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 432)
    }

    private var cloudBrandTile: some View {
        FlightNodeAppIconView(size: 28)
    }

    private func emptyStateView(title: String, subtitle: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.callout.weight(.medium))
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.vertical, 28)
    }

    private func syncedRowView(_ row: CloudPopoverSyncedRow) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.title)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(row.sourceTag)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
                Text(row.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(row.isUpdate ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            switch row.state {
            case .pullRemote(let ns, let slug, let version, _):
                Button("Pull ↓") {
                    Task {
                        _ = await vault.pullSkill(namespace: ns, slug: slug, version: version)
                        await vault.refreshStatus()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(vault.isBusy)

            case .pullExternal(let entry, _):
                Button("Pull ↓") {
                    Task {
                        _ = await vault.pullExternalSkillToDisk(entry)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(vault.isBusy)

            case .updateExternal(let id, let vaultId, _):
                Button("Update") {
                    Task { _ = await vault.applyExternalSkillUpdate(id: id, vaultId: vaultId) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(vault.isBusy)

            case .pushDraft(let skill, let ns):
                Button("Push ↑") {
                    Task {
                        _ = await vault.publishSkill(
                            skill,
                            targetNamespace: ns,
                            note: "Updated from SkillShelf",
                            force: false,
                            migrateIfLegacy: false
                        )
                        await vault.refreshStatus()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(vault.isBusy)

            case .synced:
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.green)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            if case .pushDraft(let skill, let ns) = row.state {
                let rawSlug = VaultNamespaceHelper.parseFolderName(skill.slug)?.slug ?? skill.slug.lowercased()
                Button("Revert to cloud version (Pull)") {
                    Task {
                        _ = await vault.pullSkill(namespace: ns, slug: rawSlug, version: "default")
                        await vault.refreshStatus()
                    }
                }
                .disabled(vault.isBusy)
            }
            if row.isExternal, let extId = row.externalId, let extVaultId = row.externalVaultId {
                let nextMode = row.externalTrackMode == "auto" ? "pinned" : "auto"
                Button(nextMode == "auto" ? "Switch to Auto-track" : "Switch to Pinned") {
                    Task { _ = await vault.setExternalSkillTrackMode(id: extId, trackMode: nextMode) }
                }
                .disabled(vault.isBusy)
                Divider()
                Button("Remove from Cloud Profile", role: .destructive) {
                    Task { _ = await vault.removeExternalSkillFromProfile(id: extId, vaultId: extVaultId) }
                }
                .disabled(vault.isBusy)
            }
        }
    }

    private func syncAllPending(rows: [CloudPopoverSyncedRow]) async {
        await vault.performBatch {
            var firstError: String?
            for row in rows {
                switch row.state {
                case .pullRemote(let ns, let slug, let version, _):
                    _ = await vault.pullSkill(namespace: ns, slug: slug, version: version)
                case .pullExternal(let entry, _):
                    _ = await vault.pullExternalSkillToDisk(entry)
                case .updateExternal(let id, let vaultId, _):
                    _ = await vault.applyExternalSkillUpdate(id: id, vaultId: vaultId)
                case .pushDraft(let skill, let ns):
                    _ = await vault.publishSkill(
                        skill,
                        targetNamespace: ns,
                        note: "Synced from SkillShelf",
                        force: false,
                        migrateIfLegacy: false
                    )
                case .synced:
                    break
                }
                if firstError == nil, let err = vault.lastError, !err.isEmpty {
                    firstError = err
                }
            }
            await vault.refreshStatus()
            if let firstError, (vault.lastError ?? "").isEmpty {
                vault.lastError = firstError
            }
        }
    }
}

// MARK: - Skill Inspector → SkillVault Controls & Conflict Sheet

struct VaultSkillInspectorControls: View {
    @Bindable var vault: VaultAppState
    let skill: Skill
    let versionSummary: SkillVersionSummary

    @State private var showingPublishPopover = false
    @State private var showingExternalPopover = false
    @State private var publishNote = ""
    @State private var selectedNamespace = ""
    @State private var migrateLegacy = true

    private var status: VaultSkillCloudStatus {
        vault.skillCloudStatus(for: skill)
    }

    private var externalDescriptor: VaultAddExternalSkillRequest? {
        vault.externalTargetDescriptor(for: skill, versionSummary: versionSummary)
    }

    private var matchedExternal: VaultLockSkillEntry? {
        vault.matchedExternalEntry(for: skill, versionSummary: versionSummary)
    }

    var body: some View {
        HStack(spacing: 6) {
            if status != .localUnsynced {
                vaultOwnedControls
            } else if matchedExternal != nil || versionSummary.provenance.isManagedUpstream {
                externalCloudControls
            } else {
                vaultOwnedControls
            }
        }
    }

    @ViewBuilder
    private var externalCloudControls: some View {
        if vault.isSignedIn {
            if let entry = matchedExternal, let ext = entry.external {
                Button {
                    showingExternalPopover = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: ext.updateAvailable ? "icloud.and.arrow.down.fill" : "checkmark.icloud.fill")
                            .font(.system(size: 11.5))
                        Text(ext.updateAvailable ? "Cloud Update" : "Cloud · \(ext.isAutoTrack ? "Auto" : "Pinned")")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .buttonStyle(.bordered)
                .tint(ext.updateAvailable ? .orange : .accentColor)
                .controlSize(.regular)
                .disabled(vault.isBusy)
                .popover(isPresented: $showingExternalPopover, arrowEdge: .bottom) {
                    externalProfilePopover(entry: entry, ext: ext)
                }
            } else if externalDescriptor != nil {
                Button {
                    Task {
                        _ = await vault.toggleExternalSkillInCloudProfile(
                            skill,
                            versionSummary: versionSummary,
                            include: true,
                            trackMode: "auto"
                        )
                    }
                } label: {
                    Label("Add to Cloud", systemImage: "icloud.and.arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(vault.isBusy)
                .help("Include in Cloud Profile without duplicating into your personal GitHub repo")
            }
        }
    }

    private func externalProfilePopover(
        entry: VaultLockSkillEntry,
        ext: VaultExternalSkillMetadata
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Cloud Profile")
                    .font(.system(size: 14, weight: .semibold))
                Text(entry.vaultId)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            Picker(
                "Updates",
                selection: Binding(
                    get: { ext.trackMode },
                    set: { next in
                        Task { _ = await vault.setExternalSkillTrackMode(id: ext.id, trackMode: next) }
                    }
                )
            ) {
                Text("Auto-track").tag("auto")
                Text("Pinned").tag("pinned")
            }
            .pickerStyle(.segmented)
            .disabled(vault.isBusy)

            HStack(spacing: 6) {
                Text("Synced version")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(
                    VaultUpdateCopyFormatter.shortDateLabel(fromISO: ext.committedAt ?? entry.publishedAt)
                        .map { "Updated \($0)" } ?? "Up to date"
                )
                .font(.caption)
                .foregroundStyle(.primary)
            }

            if ext.updateAvailable {
                Text(
                    VaultUpdateCopyFormatter.externalUpdateSubtitle(
                        updatesBehind: ext.updatesBehind,
                        latestCommittedAt: ext.latestCommittedAt
                    )
                )
                .font(.caption)
                .foregroundStyle(Color.accentColor)

                Button {
                    Task {
                        let ok = await vault.applyExternalSkillUpdate(id: ext.id, vaultId: entry.vaultId)
                        if ok { showingExternalPopover = false }
                    }
                } label: {
                    Label("Apply Update", systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(vault.isBusy)
            }

            if let error = vault.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }

            Divider()

            HStack {
                Button("Remove", role: .destructive) {
                    Task {
                        let ok = await vault.removeExternalSkillFromProfile(id: ext.id, vaultId: entry.vaultId)
                        if ok { showingExternalPopover = false }
                    }
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.red)
                .disabled(vault.isBusy)

                Spacer()

                Button("Done") { showingExternalPopover = false }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    @ViewBuilder
    private var vaultOwnedControls: some View {
        if let ns = status.namespaceBadge {
            Text(ns)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
        }

        switch status {
        case .updateAvailable(let ns, let slug, _, let remoteLabel):
            Button {
                Task { _ = await vault.pullSkill(namespace: ns, slug: slug, version: remoteLabel) }
            } label: {
                Label("Pull \(remoteLabel)", systemImage: "icloud.and.arrow.down.fill")
                    .font(.system(size: 12, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.blue)
            .controlSize(.regular)
            .disabled(vault.isBusy)

        case .synced(_, _, let label):
            Label("Synced \(label)", systemImage: "checkmark.icloud")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())

        case .localDraft(_, _, let baseLabel):
            if vault.isSignedIn {
                let nextLabel: String = {
                    if let baseLabel,
                       let num = Int(baseLabel.lowercased().replacingOccurrences(of: "v", with: ""))
                    {
                        return "Push v\(num + 1)"
                    }
                    return "Push Update"
                }()
                Button {
                    selectedNamespace = status.namespaceBadge ?? vault.activeDefaultNamespace
                    publishNote = ""
                    showingPublishPopover = true
                } label: {
                    Label(nextLabel, systemImage: "arrow.up.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .controlSize(.regular)
                .disabled(vault.isBusy)
                .popover(isPresented: $showingPublishPopover, arrowEdge: .bottom) {
                    publishToVaultPopover
                }
            }

        case .localUnsynced:
            if vault.isSignedIn {
                Button {
                    selectedNamespace = status.namespaceBadge ?? vault.activeDefaultNamespace
                    publishNote = ""
                    showingPublishPopover = true
                } label: {
                    Label("Add to Vault", systemImage: "icloud.and.arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(vault.isBusy)
                .popover(isPresented: $showingPublishPopover, arrowEdge: .bottom) {
                    publishToVaultPopover
                }
            }
        }
    }

    private var isDirectGlobalLegacyFolder: Bool {
        guard VaultNamespaceHelper.parseFolderName(skill.slug) == nil else { return false }
        let expanded = PathUtils.expandTilde(skill.realPath, home: vault.client.store.userHome)
        let normalized = URL(fileURLWithPath: expanded).standardizedFileURL.path
        let globalAgentsRoot = URL(
            fileURLWithPath: (vault.client.store.userHome as NSString).appendingPathComponent(".agents/skills")
        ).standardizedFileURL.path
        return (normalized as NSString).deletingLastPathComponent == globalAgentsRoot
    }

    private var publishToVaultPopover: some View {
        let canMigrate = status == .localUnsynced && isDirectGlobalLegacyFolder
        return VStack(alignment: .leading, spacing: 12) {
            Text("Publish to SkillVault")
                .font(.system(size: 15, weight: .semibold))

            if status == .localUnsynced && !vault.availableNamespaces.isEmpty {
                Picker("Namespace", selection: $selectedNamespace) {
                    ForEach(vault.availableNamespaces, id: \.self) { ns in
                        Text(ns).tag(ns)
                    }
                }
            }

            TextField("Release note (optional)", text: $publishNote)
                .textFieldStyle(.roundedBorder)

            if canMigrate {
                Toggle(
                    "Migrate folder to \(selectedNamespace.isEmpty ? "ns" : selectedNamespace)--\(skill.slug)",
                    isOn: $migrateLegacy
                )
                .font(.caption)
            }

            if let error = vault.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Cancel") { showingPublishPopover = false }
                    .buttonStyle(.bordered)
                Button(vault.isBusy ? "Publishing…" : "Publish") {
                    Task {
                        let ok = await vault.publishSkill(
                            skill,
                            targetNamespace: selectedNamespace,
                            note: publishNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : publishNote,
                            force: false,
                            migrateIfLegacy: canMigrate && migrateLegacy
                        )
                        if ok {
                            showingPublishPopover = false
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(vault.isBusy)
            }
        }
        .onAppear {
            vault.lastError = nil
        }
        .padding(16)
        .frame(width: 310)
    }
}

struct VaultConflictResolutionSheet: View {
    @Bindable var vault: VaultAppState
    let conflict: VaultPublishConflictState

    private var personalNamespace: String? {
        vault.me?.personalNamespace?.slug ?? vault.localState.accountHandle
    }

    private var canForkToPersonal: Bool {
        guard let personal = personalNamespace, !personal.isEmpty else { return false }
        return conflict.namespace.lowercased() != personal.lowercased()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Version Conflict", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)

            Text(
                "A teammate already published \(conflict.info.latestVersion ?? "a newer version") of \(conflict.namespace)/\(conflict.slug). Choose how to proceed:"
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                Button {
                    Task {
                        _ = await vault.publishSkill(
                            conflict.skill,
                            targetNamespace: conflict.namespace,
                            note: conflict.note,
                            force: true,
                            migrateIfLegacy: false
                        )
                    }
                } label: {
                    HStack {
                        Image(systemName: "arrow.up.circle.fill")
                        Text("Keep mine (publish over \(conflict.info.latestVersion ?? "latest"))")
                        Spacer()
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(vault.isBusy)

                Button {
                    Task {
                        _ = await vault.pullSkill(
                            namespace: conflict.namespace,
                            slug: conflict.slug,
                            version: conflict.info.latestVersion ?? "latest",
                            targetDirOverride: conflict.skill.realPath
                        )
                    }
                } label: {
                    HStack {
                        Image(systemName: "arrow.down.circle")
                        Text("Pull teammate's \(conflict.info.latestVersion ?? "latest") (backs up local draft)")
                        Spacer()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(vault.isBusy)

                if canForkToPersonal, let personal = personalNamespace {
                    Button {
                        Task {
                            _ = await vault.forkConflictToPersonal(conflict)
                        }
                    } label: {
                        HStack {
                            Image(systemName: "tuningfork")
                            Text("Fork to personal namespace (\(personal))")
                            Spacer()
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(vault.isBusy)
                }
            }

            if let error = vault.lastError, !error.isEmpty {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    vault.activeConflict = nil
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear {
            vault.lastError = nil
        }
        .padding(20)
        .frame(width: 420)
    }
}
