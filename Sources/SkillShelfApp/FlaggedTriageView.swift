import SwiftUI
import SkillShelfCore

// MARK: - Column 2: Native Master List of Flagged Issues

struct FlaggedIssuesListColumn: View {
    @Bindable var model: AppModel

    private var repoBundles: [AppModel.GitHubRepoBundle] { model.gitHubRepoBundles }
    private var brokenIssues: [SkillIssue] { model.issues.filter { $0.type == .broken } }
    private var driftIssues: [SkillIssue] { model.issues.filter { $0.type == .drift } }
    private var duplicateIssues: [SkillIssue] { model.issues.filter { $0.type == .duplicate } }

    var body: some View {
        List(selection: $model.selectedIssueId) {
            if model.issues.isEmpty && repoBundles.isEmpty && !model.isScanningGitHubMatches {
                ContentUnavailableView(
                    "No Flagged Issues",
                    systemImage: "checkmark.seal",
                    description: Text("All shortcuts, copies, and GitHub links are healthy.")
                )
            } else {
                if !repoBundles.isEmpty || model.isScanningGitHubMatches {
                    let matchedSkillCount = repoBundles.reduce(0) { $0 + $1.items.count }
                    Section(
                        repoBundles.isEmpty
                            ? "GitHub Repositories"
                            : "GitHub Repositories (\(repoBundles.count) repo\(repoBundles.count == 1 ? "" : "s") · \(matchedSkillCount) skill\(matchedSkillCount == 1 ? "" : "s"))"
                    ) {
                        ForEach(repoBundles) { bundle in
                            repoBundleRow(bundle)
                                .tag(bundle.id)
                        }
                        if model.isScanningGitHubMatches {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.mini)
                                Text("Scanning local skills for GitHub repos…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
                if !brokenIssues.isEmpty {
                    Section("Broken Shortcuts (\(brokenIssues.count))") {
                        ForEach(brokenIssues) { issue in
                            issueRow(issue, symbol: "link.badge.plus", color: .red)
                                .tag(issue.id)
                        }
                    }
                }
                if !driftIssues.isEmpty {
                    Section("Code Drift (\(driftIssues.count))") {
                        ForEach(driftIssues) { issue in
                            issueRow(issue, symbol: "exclamationmark.triangle.fill", color: .orange)
                                .tag(issue.id)
                        }
                    }
                }
                if !duplicateIssues.isEmpty {
                    Section("Unlinked Duplicates (\(duplicateIssues.count))") {
                        ForEach(duplicateIssues) { issue in
                            issueRow(issue, symbol: "doc.on.doc", color: .accentColor)
                                .tag(issue.id)
                        }
                    }
                }
            }

            Section {
                if !model.isScanningGitHubMatches {
                    Button("Scan Local Skills for GitHub Repos") {
                        model.startBackgroundGitHubMatchScan(force: true)
                    }
                }
                let dismissedCount = (model.state.dismissedIssues ?? []).count
                if dismissedCount > 0 {
                    Button("Restore \(dismissedCount) Dismissed Issue\(dismissedCount == 1 ? "" : "s")") {
                        model.resetDismissedIssues()
                    }
                    .disabled(!model.canMutateLibrary)
                }
            }
        }
        .listStyle(.inset)
    }

    private func repoBundleRow(_ bundle: AppModel.GitHubRepoBundle) -> some View {
        let isLinking = model.linkingGitHubSlug == bundle.repo
        let confTint: Color = bundle.topConfidence >= 90 ? .green : Color.accentColor
        let countLabel = "\(bundle.items.count) local skill\(bundle.items.count == 1 ? "" : "s")"
        let statusLabel = bundle.hasNewerUpstream ? "Newer on GitHub" : "Up to date"

        return HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(white: 0.16), Color(white: 0.09)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 24, height: 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                    )
                BrandIconView(appKey: "github", size: 12.5)
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(bundle.repo)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(bundle.topConfidence)%")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(confTint)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(confTint.opacity(0.15), in: Capsule())
                }
                Text("\(countLabel) · \(statusLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button(isLinking ? "…" : (bundle.items.count > 1 ? "Link All" : "Link")) {
                Task { await model.linkGitHubRepoBundle(bundle) }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
            .disabled(isLinking || !model.canEditSkillVersions)
        }
        .padding(.vertical, 3)
    }

    private func issueRow(_ issue: SkillIssue, symbol: String, color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(issue.name)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Text(issue.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Column 3: Native Grouped Detail Pane for Selected GitHub Repo Bundle

struct FlaggedGitHubBundleDetailPane: View {
    @Bindable var model: AppModel
    let bundle: AppModel.GitHubRepoBundle

    var body: some View {
        let isLinkingBundle = model.linkingGitHubSlug == bundle.repo
        let confTint: Color = bundle.topConfidence >= 90 ? .green : Color.accentColor

        Form {
            Section {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(white: 0.16), Color(white: 0.08)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(width: 42, height: 42)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                                )
                            BrandIconView(appKey: "github", size: 21)
                                .foregroundStyle(.white)
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            if let repoUrl = bundle.repoUrl {
                                Link(destination: repoUrl) {
                                    HStack(spacing: 5) {
                                        Text(bundle.repo)
                                            .font(.title2.weight(.semibold))
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 13, weight: .semibold))
                                    }
                                    .foregroundStyle(Color.accentColor)
                                }
                                .help("Open https://github.com/\(bundle.repo) in browser")
                            } else {
                                Text(bundle.repo)
                                    .font(.title2.weight(.semibold))
                            }

                            HStack(spacing: 8) {
                                Text("We're \(bundle.topConfidence)% confident")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(confTint)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(confTint.opacity(0.14), in: Capsule())

                                Text(bundle.reason)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            Task { await model.linkGitHubRepoBundle(bundle) }
                        } label: {
                            Text(
                                isLinkingBundle
                                    ? "Linking…"
                                    : (bundle.items.count > 1 ? "Link All \(bundle.items.count) Skills" : "Link Repo")
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isLinkingBundle || !model.canEditSkillVersions)

                        if let repoUrl = bundle.repoUrl {
                            Link(destination: repoUrl) {
                                Label("Open on GitHub", systemImage: "arrow.up.right.square")
                            }
                            .buttonStyle(.bordered)
                        }

                        Button("Ignore Repo") {
                            model.dismissGitHubRepoBundle(bundle)
                        }
                        .buttonStyle(.bordered)
                        .disabled(isLinkingBundle)
                    }
                }
                .padding(.vertical, 6)
            }

            Section("Matched Local Skills (\(bundle.items.count))") {
                ForEach(bundle.items) { item in
                    let isLinkingItem = model.linkingGitHubSlug == item.skill.slug || isLinkingBundle
                    let itemTint: Color = item.candidate.confidence >= 90 ? .green : Color.accentColor

                    HStack(spacing: 10) {
                        Circle()
                            .fill(item.candidate.exactMatch ? Color.green : Color.blue)
                            .frame(width: 8, height: 8)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.skill.name)
                                    .font(.body.weight(.semibold))
                                Text("\(item.candidate.confidence)%")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(itemTint)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1)
                                    .background(itemTint.opacity(0.14), in: Capsule())
                            }

                            if let fileUrl = item.fileUrl {
                                Link(destination: fileUrl) {
                                    HStack(spacing: 3) {
                                        Text(item.candidate.skillPath)
                                            .font(.system(.caption, design: .monospaced))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        Image(systemName: "arrow.up.right")
                                            .font(.system(size: 9.5, weight: .semibold))
                                    }
                                    .foregroundStyle(Color.accentColor)
                                }
                                .help("View \(item.candidate.skillPath) on GitHub")
                            } else {
                                Text(item.candidate.skillPath)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }

                        Spacer(minLength: 8)

                        Text(item.candidate.exactMatch ? "Up to date" : "Newer on GitHub")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(item.candidate.exactMatch ? Color.secondary : Color.blue)

                        if bundle.items.count > 1 {
                            Button("Link") {
                                Task {
                                    await model.linkSkillToGitHub(item.skill, candidate: item.candidate, includeSiblings: false)
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(isLinkingItem || !model.canEditSkillVersions)
                        }

                        Button {
                            model.sidebarSelection = .all
                            model.selectedSkillId = item.skill.id
                            model.isInspectorPresented = true
                        } label: {
                            Image(systemName: "arrow.right.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Inspect \(item.skill.name)")
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Column 3: Native Grouped Form Detail Pane for Selected Issue

struct FlaggedIssueDetailPane: View {
    @Bindable var model: AppModel
    let issue: SkillIssue

    var body: some View {
        let matchingBundle = model.gitHubSuggestions[issue.slug.lowercased()].map { cand in
            (repo: cand.repo, confidence: cand.confidence, repoUrl: cand.repoUrl)
        }

        Form {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(issue.name).font(.title2.weight(.semibold))
                    SkillCopyReviewCard(model: model, review: model.copyReview(for: issue))
                        .id(issue.id)

                    if let match = matchingBundle {
                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color(white: 0.12))
                                    .frame(width: 24, height: 24)
                                BrandIconView(appKey: "github", size: 12.5)
                                    .foregroundStyle(.white)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text("Matched GitHub repo:")
                                        .font(.callout.weight(.medium))
                                    if let url = match.repoUrl {
                                        Link(destination: url) {
                                            HStack(spacing: 3) {
                                                Text(match.repo)
                                                    .font(.callout.weight(.semibold))
                                                Image(systemName: "arrow.up.right")
                                                    .font(.system(size: 10, weight: .semibold))
                                            }
                                        }
                                    } else {
                                        Text(match.repo).font(.callout.weight(.semibold))
                                    }
                                }
                                Text("We're \(match.confidence)% confident")
                                    .font(.caption)
                                    .foregroundStyle(match.confidence >= 90 ? Color.green : Color.accentColor)
                            }
                            Spacer()
                            Button("Review Repo") {
                                model.openFlaggedGitHubBundle(forRepo: match.repo)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(11)
                        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                    }

                    if issue.type == .broken {
                        Button("Remove Broken Link", role: .destructive) {
                            _ = model.removeBrokenIssue(issue)
                        }
                        .disabled(!model.canMutateLibrary)
                    } else if issue.type == .duplicate {
                        Button("Dismiss") { model.dismissIssue(issue) }
                            .disabled(!model.canMutateLibrary)
                    }
                }
                .padding(.vertical, 4)
            }

            if !issue.locations.isEmpty {
                Section("Locations (\(issue.locations.count))") {
                    ForEach(issue.locations) { loc in
                        HStack(spacing: 10) {
                            if loc.app == "shared" {
                                Image(systemName: "tray.full")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 18)
                            } else {
                                BrandIconView(appKey: loc.app, size: 14)
                                    .frame(width: 18)
                            }

                            VStack(alignment: .leading, spacing: 1) {
                                Text(loc.app == "shared" ? "Shared (~/.agents)" : loc.appLabel)
                                    .font(.body.weight(.medium))
                                Text(loc.path)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            if let size = loc.size {
                                Text(size)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            Button {
                                model.store.revealInFinder(loc.path)
                            } label: {
                                Image(systemName: "arrow.right.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("Reveal in Finder")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - System-Adaptive Native macOS Diff Sheet

struct SkillDiffInspectorSheet: View {
    let context: DiffInspectorContext
    var onClose: (() -> Void)? = nil

    enum DiffDisplayMode: String, CaseIterable {
        case split = "Side by Side"
        case unified = "Unified"
    }

    @State private var displayMode: DiffDisplayMode = .split

    @State private var showsProgress = false

    var body: some View {
        VStack(spacing: 0) {
            // Native macOS Sheet Header Bar
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if onClose != nil {
                        Text("Compare \(context.skillName)").font(.headline)
                    }
                    if let diff = context.diff, diff.additions == 0, diff.deletions == 0 {
                        Text("No differences in SKILL.md").font(.caption).foregroundStyle(.secondary)
                    } else if let diff = context.diff {
                        HStack(spacing: 8) {
                            Text("+\(diff.additions) additions")
                                .foregroundStyle(.green)
                            Text("−\(diff.deletions) deletions")
                                .foregroundStyle(.red)
                        }
                        .font(.caption.monospacedDigit())
                    }
                }

                Spacer()

                Picker("", selection: $displayMode) {
                    ForEach(DiffDisplayMode.allCases, id: \.self) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
                .disabled(context.diff == nil)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.bar)

            Divider()

            if let diff = context.diff {
                if displayMode == .split {
                    sideBySideView
                } else {
                    unifiedView(diff)
                }
            } else {
                Group {
                    if showsProgress {
                        ProgressView("Comparing copies…")
                    } else {
                        Color.clear
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task(id: context.id) {
                    showsProgress = false
                    guard (try? await Task.sleep(for: .milliseconds(175))) != nil,
                          !Task.isCancelled else { return }
                    showsProgress = true
                }
            }

            if let onClose {
                Divider()
                Button("Close", action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.bar)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var sideBySideView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    if context.appKeyA == "shared" {
                        Image(systemName: "tray.full").font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        BrandIconView(appKey: context.appKeyA, size: 12)
                    }
                    Text("\(context.appKeyA == "shared" ? "Shared (~/.agents)" : context.appLabelA) — \(context.pathA)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)

                Rectangle()
                    .fill(Color.primary.opacity(0.10))
                    .frame(width: 1)

                HStack(spacing: 6) {
                    if context.appKeyB == "shared" {
                        Image(systemName: "tray.full").font(.system(size: 11)).foregroundStyle(.secondary)
                    } else {
                        BrandIconView(appKey: context.appKeyB, size: 12)
                    }
                    Text("\(context.appKeyB == "shared" ? "Shared (~/.agents)" : context.appLabelB) — \(context.pathB)")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
            }
            .frame(height: 28)
            .background(.quaternary.opacity(0.35))

            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(context.splitRows) { row in
                            HStack(spacing: 0) {
                                diffHalfCell(
                                    lineNumber: row.leftLineNumber,
                                    marker: row.leftKind == .delete ? "−" : " ",
                                    content: row.leftContent,
                                    kind: row.leftKind
                                )
                                Rectangle()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(width: 1)
                                diffHalfCell(
                                    lineNumber: row.rightLineNumber,
                                    marker: row.rightKind == .add ? "+" : " ",
                                    content: row.rightContent,
                                    kind: row.rightKind
                                )
                            }
                            .id(row.id)
                        }
                    }
                    .textSelection(.enabled)
                }
                .onAppear {
                    if let firstChange = context.splitRows.first(where: { $0.leftKind != .normal || $0.rightKind != .normal }) {
                        proxy.scrollTo(max(0, firstChange.id - 2), anchor: .top)
                    }
                }
            }
        }
    }

    private func diffHalfCell(
        lineNumber: Int?,
        marker: String,
        content: String?,
        kind: DiffLineKind?
    ) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(lineNumber.map(String.init) ?? "")
                .frame(width: 32, alignment: .trailing)
                .foregroundStyle(.secondary)
            Text(content == nil ? "" : marker)
                .frame(width: 10)
                .foregroundStyle(diffFg(kind))
            Text(content ?? "")
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(diffFg(kind))
        }
        .font(.system(size: 11.5, design: .monospaced))
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(diffBg(kind))
    }

    private func unifiedView(_ diff: SkillDiffResult) -> some View {
        ScrollView {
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
                            .frame(width: 12)
                            .foregroundStyle(diffFg(line.type))
                        Text(line.content)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .foregroundStyle(diffFg(line.type))
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 2)
                    .background(diffBg(line.type))
                }
            }
            .textSelection(.enabled)
        }
    }

    private func diffFg(_ kind: DiffLineKind?) -> Color {
        switch kind {
        case .add: return .green
        case .delete: return .red
        case .normal: return .primary
        case .none: return .clear
        }
    }

    private func diffBg(_ kind: DiffLineKind?) -> Color {
        switch kind {
        case .add: return Color.green.opacity(0.14)
        case .delete: return Color.red.opacity(0.14)
        case .normal: return .clear
        case .none: return Color.secondary.opacity(0.04)
        }
    }
}

// MARK: - FlowLayout Helper

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: usedWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}
