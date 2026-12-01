import SwiftUI
import SkillShelfCore

struct SkillCopyReview: Identifiable {
    let slug: String
    let type: SkillIssueType
    let copies: [Skill]
    let locations: [String]
    let viewedID: String?
    let allowsLinking: Bool

    var id: String { "\(type.rawValue):\(slug):\(type == .broken ? locations.first ?? "" : "")" }

    var title: String {
        switch type {
        case .drift: "Copies differ"
        case .duplicate: "Identical copies"
        case .broken: "Broken shortcut"
        }
    }

    var detail: String {
        switch type {
        case .drift: "\(copies.count) installed folders contain different files."
        case .duplicate: "These folders contain the same files and can change independently."
        case .broken: "This shortcut points to a missing folder."
        }
    }

    var symbol: String {
        switch type {
        case .drift: "arrow.left.arrow.right"
        case .duplicate: "doc.on.doc"
        case .broken: "link.badge.plus"
        }
    }

    var actionTitle: String {
        switch type {
        case .drift: "Choose copy to keep…"
        case .duplicate: "Review linking…"
        case .broken: "Review repair…"
        }
    }
}

struct SkillCopyReviewCard: View {
    let model: AppModel
    let review: SkillCopyReview

    @State private var sheet: ReviewEntry?

    private enum ReviewEntry: String, Identifiable {
        case review, compare
        var id: Self { self }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: review.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(review.type == .broken ? Color.orange : Color.secondary)
                .frame(width: 26, height: 26)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(review.title).font(.headline)
                Text(review.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                FlowLayout(spacing: 7) {
                    if review.allowsLinking {
                        Button(review.actionTitle) { sheet = .review }
                            .buttonStyle(.borderedProminent)
                            .tint(Color.accentColor)
                    }
                    if review.type == .drift && review.copies.count > 1 {
                        Button("Compare SKILL.md") { sheet = .compare }
                            .buttonStyle(.link)
                    }
                }
                .controlSize(.small)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(13)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.quaternary, lineWidth: 1) }
        .sheet(item: $sheet) { entry in
            SkillCopyReviewSheet(model: model, review: review, comparing: entry == .compare)
        }
    }
}

private struct SkillCopyReviewSheet: View {
    let model: AppModel
    let review: SkillCopyReview

    @Environment(\.dismiss) private var dismiss
    @State private var keeper: Skill.ID?
    @State private var stage: Stage
    @State private var first: Skill.ID?
    @State private var second: Skill.ID?
    @State private var diff: DiffInspectorContext?

    private enum Stage {
        case choose, compare, confirm(SkillConsolidationPlan), repair(String, String?)
    }

    private struct Pair: Equatable {
        let first: Skill.ID?
        let second: Skill.ID?
    }

    init(model: AppModel, review: SkillCopyReview, comparing: Bool) {
        self.model = model
        self.review = review
        let initial = review.copies.first(where: { $0.id == review.viewedID }) ?? review.copies.first
        _first = State(initialValue: initial?.id)
        _second = State(initialValue: review.copies.first(where: { $0.id != initial?.id })?.id)
        if comparing {
            _stage = State(initialValue: .compare)
        } else if review.type == .broken, let path = review.locations.first {
            _stage = State(initialValue: .repair(path, model.triage.proposedRepairTarget(brokenPath: path)))
        } else if review.type == .duplicate, let source = review.copies.first {
            _stage = State(initialValue: .confirm(model.planCopyReview(review, keeping: source)))
        } else {
            _stage = State(initialValue: .choose)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch stage {
            case .choose: choose
            case .compare: compare
            case .confirm(let plan): confirmation(plan)
            case .repair(let path, let target): repair(path, target: target)
            }
        }
        .frame(width: 580, height: 440)
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Choose the copy to keep", detail: "Choose which folder will supply the files for the shared vault.")
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(review.copies) { copy in
                        Button {
                            keeper = copy.id
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: keeper == copy.id ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(keeper == copy.id ? Color.accentColor : Color.secondary)
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 2) {
                                    pathRow(copy.store.label, path: copy.realPath)
                                    if let date = try? Date(copy.updatedAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
                                        Text("Updated \(date.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(9)
                            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(keeper == copy.id ? .isSelected : [])
                    }
                }
            }
            HStack(spacing: 8) {
                leaveButton
                Spacer()
                Button("Compare SKILL.md") { stage = .compare }
                    .disabled(review.copies.count < 2)
                Button("Review changes") {
                    guard let source = review.copies.first(where: { $0.id == keeper }) else { return }
                    stage = .confirm(model.planCopyReview(review, keeping: source))
                }
                .buttonStyle(.borderedProminent)
                .disabled(keeper == nil)
            }
        }
        .padding(20)
    }

    private var compare: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 9) {
                header("Compare SKILL.md", detail: "This compares the instructions file. Other files in the folders may also differ.")
                HStack {
                    copyPicker("First copy", selection: $first, excluding: second)
                    copyPicker("Second copy", selection: $second, excluding: first)
                }
            }
            .padding(16)

            Divider()
            if let diff {
                SkillDiffInspectorSheet(context: diff)
                    .id(diff.id)
            } else {
                ProgressView("Comparing copies…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()

            HStack {
                leaveButton
                Spacer()
                if review.allowsLinking {
                    Button("Choose copy to keep…") { stage = .choose }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(16)
        }
        .task(id: Pair(first: first, second: second)) {
            diff = nil
            guard let a = review.copies.first(where: { $0.id == first }),
                  let b = review.copies.first(where: { $0.id == second }) else { return }
            let compared = await model.compareSkillCopies(a, b)
            if !Task.isCancelled { diff = compared }
        }
    }

    private func confirmation(_ plan: SkillConsolidationPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header(
                review.type == .duplicate ? "Link identical copies" : "Review changes",
                detail: plan.linkPaths.isEmpty
                    ? "There are no standalone folders that can be replaced with shortcuts."
                    : "The shared vault will hold the files to keep. The listed locations will be replaced with shortcuts to it."
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    pathRow("Keep files from", path: plan.sourcePath)
                    if plan.sourcePath != plan.vaultPath {
                        pathRow(plan.vaultExists ? "Replace the shared vault copy" : "Create the shared vault copy", path: plan.vaultPath)
                    }
                    ForEach(plan.linkPaths, id: \.self) { path in
                        pathRow("Replace with a shortcut", path: path)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            HStack {
                leaveButton
                Spacer()
                if review.type == .drift {
                    Button("Back") { stage = .choose }
                }
                Button(review.type == .duplicate ? "Link copies" : "Keep and link copies") {
                    if model.applyCopyReview(plan, slug: review.slug) { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canMutateLibrary || plan.linkPaths.isEmpty)
            }
        }
        .padding(20)
    }

    private func repair(_ path: String, target: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            header("Repair shortcut", detail: target == nil
                ? "No installed folder was found for this shortcut."
                : "Point this shortcut to an installed copy of the skill.")
            pathRow("Shortcut", path: path)
            if let target { pathRow("Point to", path: target) }
            Spacer()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let target {
                    Button("Repair shortcut") {
                        if model.applyShortcutRepair(path: path, target: target, slug: review.slug) { dismiss() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canMutateLibrary)
                }
            }
        }
        .padding(20)
    }

    private var leaveButton: some View {
        Button("Leave copies separate") { dismiss() }.keyboardShortcut(.cancelAction)
    }

    private func header(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text(detail).foregroundStyle(.secondary)
        }
    }

    private func pathRow(_ label: String, path: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.callout.weight(.medium))
            Text(PathUtils.toTilde(path, home: model.store.userHome))
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func copyPicker(_ title: String, selection: Binding<Skill.ID?>, excluding: Skill.ID?) -> some View {
        Picker(title, selection: selection) {
            ForEach(review.copies) { copy in
                if copy.id != excluding {
                    Text(PathUtils.toTilde(copy.realPath, home: model.store.userHome)).tag(Optional(copy.id))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

extension AppModel {
    func copyReviews(for skill: Skill, allowsLinking: Bool) -> [SkillCopyReview] {
        let flagged = issues.filter { $0.slug.caseInsensitiveCompare(skill.slug) == .orderedSame }
        var reviews = flagged.filter { $0.type == .broken }.map { copyReview(for: $0) }
        let copies = variants(for: skill).filter { $0.invalid != true }
        if copies.count > 1 {
            let hasDifferentPrompts = Set(copies.map { $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines) }).count > 1
            let differs = hasDifferentPrompts || copies.contains { $0.apps.contains { $0.drifted == true } }
            reviews.insert(makeCopyReview(
                slug: skill.slug, type: differs ? .drift : .duplicate, copies: copies,
                viewedID: skill.id, allowsLinking: allowsLinking
            ), at: 0)
        }
        return reviews
    }

    func copyReview(for issue: SkillIssue) -> SkillCopyReview {
        if issue.type == .broken {
            let path = issue.locations.first(where: { $0.kind == "broken" })?.path ?? issue.locations.first?.path
            return SkillCopyReview(
                slug: issue.slug, type: .broken, copies: [], locations: path.map { [$0] } ?? [],
                viewedID: nil, allowsLinking: path != nil
            )
        }

        let skill = scanResult.skills.first { $0.slug.caseInsensitiveCompare(issue.slug) == .orderedSame }
        let copies = (skill.map { variants(for: $0) } ?? []).filter { $0.invalid != true }
        return makeCopyReview(
            slug: issue.slug, type: issue.type, copies: copies, viewedID: nil,
            allowsLinking: copies.count >= (issue.type == .drift ? 2 : 1)
        )
    }

    func planCopyReview(_ review: SkillCopyReview, keeping source: Skill) -> SkillConsolidationPlan {
        // Native shared harnesses can report an implied path even without a folder there.
        let installedLocations = review.locations.filter {
            FileManager.default.fileExists(atPath: PathUtils.expandTilde($0, home: store.userHome))
        }
        return triage.consolidationPlan(
            slug: review.slug, sourcePath: source.realPath, duplicatePaths: installedLocations,
            matchingCopies: review.type == .duplicate
        )
    }

    private func makeCopyReview(
        slug: String, type: SkillIssueType, copies: [Skill], viewedID: String?, allowsLinking: Bool
    ) -> SkillCopyReview {
        let locations = copies.flatMap { copy in
            [copy.realPath] + copy.apps.filter {
                $0.enabled && $0.kind != .broken && !HarnessCatalog.cloudExportHarnessKeys.contains($0.app)
            }.map(\.path)
        }
        return SkillCopyReview(
            slug: slug, type: type, copies: copies, locations: locations,
            viewedID: viewedID, allowsLinking: allowsLinking
        )
    }
}
