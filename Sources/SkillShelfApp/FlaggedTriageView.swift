import SwiftUI
import SkillShelfCore

// MARK: - Column 2: Native Master List of Flagged Issues

struct FlaggedIssuesListColumn: View {
    @Bindable var model: AppModel

    private var brokenIssues: [SkillIssue] { model.issues.filter { $0.type == .broken } }
    private var driftIssues: [SkillIssue] { model.issues.filter { $0.type == .drift } }
    private var duplicateIssues: [SkillIssue] { model.issues.filter { $0.type == .duplicate } }

    var body: some View {
        List(selection: $model.selectedIssueId) {
            if model.issues.isEmpty {
                ContentUnavailableView(
                    "No Flagged Issues",
                    systemImage: "checkmark.seal",
                    description: Text("All shortcuts and copies are healthy.")
                )
            } else {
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

            let dismissedCount = (model.state.dismissedIssues ?? []).count
            if dismissedCount > 0 {
                Section {
                    Button("Restore \(dismissedCount) Dismissed Issue\(dismissedCount == 1 ? "" : "s")") {
                        model.resetDismissedIssues()
                    }
                    .disabled(!model.canMutateLibrary)
                }
            }
        }
        .listStyle(.inset)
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

// MARK: - Column 3: Native Grouped Form Detail Pane for Selected Issue

struct FlaggedIssueDetailPane: View {
    @Bindable var model: AppModel
    let issue: SkillIssue

    @State private var selectedWinnerPath: String = ""

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: issueIcon)
                            .font(.title2)
                            .foregroundStyle(issueTint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.name)
                                .font(.title2.weight(.semibold))
                            Text(issue.typeLabel)
                                .font(.subheadline)
                                .foregroundStyle(issueTint)
                        }
                    }

                    Text(issue.detail)
                        .font(.body)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        switch issue.type {
                        case .broken:
                            Button("Repair Shortcut") {
                                _ = model.repairIssue(issue)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(!model.canMutateLibrary)

                            Button("Remove Broken Link", role: .destructive) {
                                _ = model.removeBrokenIssue(issue)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!model.canMutateLibrary)

                        case .drift:
                            Button("Consolidate to Vault") {
                                _ = model.consolidateIssue(
                                    issue,
                                    preferredSourcePath: selectedWinnerPath.isEmpty ? nil : selectedWinnerPath
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(!model.canMutateLibrary)

                            if issue.locations.count >= 2 {
                                Button("Compare Diff…") {
                                    model.showDiff(for: issue)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                        case .duplicate:
                            Button("Link Copies to Vault") {
                                _ = model.linkDuplicateIssue(issue)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(!model.canMutateLibrary)

                            Button("Dismiss") {
                                model.dismissIssue(issue)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!model.canMutateLibrary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            if issue.type == .drift && issue.locations.count >= 2 {
                Section("Master Copy to Promote") {
                    Picker("Winning Copy", selection: $selectedWinnerPath) {
                        ForEach(issue.locations) { loc in
                            Text("\(loc.appLabel) — \(loc.path)\(loc.size.map { " (\($0))" } ?? "")")
                                .tag(loc.path)
                        }
                    }
                    .pickerStyle(.inline)
                }
            }

            if !issue.locations.isEmpty {
                Section("Locations (\(issue.locations.count))") {
                    ForEach(issue.locations) { loc in
                        HStack(spacing: 10) {
                            BrandIconView(appKey: loc.app, size: 14)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(loc.appLabel)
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

            Section("Recommended Action") {
                Text(issue.recommendation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { syncDefaultWinner() }
        .onChange(of: issue.id) { _, _ in syncDefaultWinner() }
    }

    private func syncDefaultWinner() {
        selectedWinnerPath = issue.locations.first(where: { $0.app == "shared" })?.path
            ?? issue.locations.first?.path
            ?? ""
    }

    private var issueIcon: String {
        switch issue.type {
        case .broken: return "link.badge.plus"
        case .drift: return "exclamationmark.triangle.fill"
        case .duplicate: return "doc.on.doc.fill"
        }
    }

    private var issueTint: Color {
        switch issue.type {
        case .broken: return .red
        case .drift: return .orange
        case .duplicate: return .accentColor
        }
    }
}

// MARK: - System-Adaptive Native macOS Diff Sheet

struct SkillDiffInspectorSheet: View {
    let context: DiffInspectorContext
    let model: AppModel
    let onClose: () -> Void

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
                    Text("Compare \(context.skillName)")
                        .font(.headline)
                    if let diff = context.diff {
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

            Divider()

            // Standard macOS Sheet Footer Bar
            HStack(spacing: 10) {
                let sameLabel = context.appLabelA == context.appLabelB
                let labelA = sameLabel ? "\(context.appLabelA) (Left)" : context.appLabelA
                let labelB = sameLabel ? "\(context.appLabelB) (Right)" : context.appLabelB

                Button("Close") { onClose() }
                    .keyboardShortcut(.cancelAction)

                if model.pendingSkillSlugs.contains(context.slug.lowercased()), let progress = model.pendingMutation {
                    ProgressView(progress).controlSize(.small)
                }

                Spacer()

                Button("Keep \(labelA)") {
                    model.consolidateDiff(context, keeping: context.pathA)
                }
                .buttonStyle(.bordered)
                .disabled(context.diff == nil || !model.canMutateLibrary)

                Button("Keep \(labelB)") {
                    model.consolidateDiff(context, keeping: context.pathB)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(context.diff == nil || !model.canMutateLibrary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var sideBySideView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    BrandIconView(appKey: context.appKeyA, size: 12)
                    Text("\(context.appLabelA) — \(context.pathA)")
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
                    BrandIconView(appKey: context.appKeyB, size: 12)
                    Text("\(context.appLabelB) — \(context.pathB)")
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
