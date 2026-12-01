import SwiftUI
import SkillShelfCore

/// Native macOS 26 Spotlight-style `⌘⇧S` Floating Liquid Glass Launcher hosted inside `NSGlassEffectView`.
struct QuickLauncherView: View {
    @Bindable var model: AppModel
    var onDismiss: () -> Void
    var onInspectInLibrary: (Skill) -> Void

    @FocusState private var isSearchFocused: Bool

    private var results: [(skill: Skill, locationCount: Int)] {
        model.launcherFilteredSkills
    }

    private var activeEntry: (skill: Skill, locationCount: Int)? {
        guard !results.isEmpty else { return nil }
        let clamped = max(0, min(model.launcherSelectedIndex, results.count - 1))
        return results[clamped]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)

                TextField("Search skills, harnesses, or folders…", text: $model.launcherQuery)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isSearchFocused)
                    .onChange(of: model.launcherQuery) { _, _ in
                        model.launcherSelectedIndex = 0
                    }
                    .onSubmit {
                        if let entry = activeEntry {
                            onInspectInLibrary(entry.skill)
                        }
                    }

                Text("ESC")
                    .font(.caption2.monospaced().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            if results.isEmpty && model.isFindingSkills {
                                ProgressView("Finding skills…")
                                    .padding(.vertical, 36)
                            } else if results.isEmpty {
                                ContentUnavailableView.search(text: model.launcherQuery)
                                    .padding(.vertical, 36)
                            } else {
                                ForEach(Array(results.enumerated()), id: \.element.skill.id) { idx, entry in
                                    let skill = entry.skill
                                    let isSelected = idx == min(model.launcherSelectedIndex, results.count - 1)
                                    Button {
                                        model.launcherSelectedIndex = idx
                                    } label: {
                                        HStack(spacing: 8) {
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(skill.name)
                                                    .font(.callout.weight(isSelected ? .semibold : .regular))
                                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                                    .lineLimit(1)
                                                HStack(spacing: 4) {
                                                    Text(skill.store.label)
                                                        .font(.caption2)
                                                        .foregroundStyle(isSelected ? Color.white.opacity(0.82) : Color.secondary)
                                                        .lineLimit(1)
                                                    if entry.locationCount > 1 {
                                                        Text("· \(entry.locationCount) copies")
                                                            .font(.caption2)
                                                            .foregroundStyle(isSelected ? Color.white.opacity(0.82) : Color.secondary)
                                                    }
                                                }
                                            }
                                            Spacer()
                                            Text("\(skill.activeHarnessCount)")
                                                .font(.caption2.monospacedDigit().weight(.medium))
                                                .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(
                                                    isSelected ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(.quaternary),
                                                    in: Capsule()
                                                )
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(isSelected ? Color.accentColor : Color.clear)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .id(skill.id)
                                }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.launcherSelectedIndex) { _, newIdx in
                        if newIdx >= 0, newIdx < results.count {
                            proxy.scrollTo(results[newIdx].skill.id, anchor: .center)
                        }
                    }
                }
                .frame(width: 280)

                Divider()

                if let entry = activeEntry {
                    selectedSkillDetail(entry.skill)
                } else {
                    Spacer()
                }
            }

            Divider()

            HStack(spacing: 14) {
                shortcutHint("↑↓", "Select")
                shortcutHint("↩", "Open")
                if let entry = activeEntry {
                    let skill = entry.skill
                    Button {
                        model.requestToggleSkillMaster(skill, requireConfirmationOnDisable: false)
                    } label: {
                        if model.isSkillMutationPending(skill) {
                            SkillMutationProgress()
                        } else {
                            shortcutHint("⌘T", "Toggle")
                        }
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("t", modifiers: [.command])
                    .disabled(!model.canMutateLibrary)

                    Button {
                        model.copyToPasteboard(skill.prompt, label: "Prompt")
                        onDismiss()
                    } label: {
                        shortcutHint("⌘C", "Copy Prompt")
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("c", modifiers: [.command])

                    Button {
                        model.store.revealInFinder(skill.realPath)
                        onDismiss()
                    } label: {
                        shortcutHint("⌘O", "Reveal")
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("o", modifiers: [.command])
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(width: 660, height: 440)
        .onAppear {
            isSearchFocused = true
        }
        .onKeyPress(.downArrow) {
            if !results.isEmpty {
                model.launcherSelectedIndex = (model.launcherSelectedIndex + 1) % results.count
            }
            return .handled
        }
        .onKeyPress(.upArrow) {
            if !results.isEmpty {
                model.launcherSelectedIndex = (model.launcherSelectedIndex - 1 + results.count) % results.count
            }
            return .handled
        }
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }

    private func selectedSkillDetail(_ skill: Skill) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        let versionSummary = model.cachedVersionSummary(for: skill)
                        ZStack {
                            if let iconKey = versionSummary?.provenance.iconAppKey {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [Color(white: 0.14), Color(white: 0.08)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(width: 34, height: 34)
                                BrandIconView(appKey: iconKey, size: versionSummary?.isGitHubTracked == true ? 17 : 15)
                                    .foregroundStyle(.white)
                            } else {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.accentColor.gradient)
                                    .frame(width: 34, height: 34)
                                if let appKey = skill.store.appKey {
                                    BrandIconView(appKey: appKey, size: 17)
                                        .foregroundStyle(.white)
                                } else if skill.store.key.hasPrefix("workspace:") {
                                    Image(systemName: "folder.fill")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.white)
                                } else {
                                    BrandIconView(appKey: "skills.sh", size: 16)
                                        .foregroundStyle(.white)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 1) {
                            Text(skill.name)
                                .font(.headline)
                            Text(
                                (versionSummary?.isUpstreamTracked == true ? versionSummary?.provenance.sourceRef : nil)
                                ?? skill.store.label
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()
                    }

                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                }

                Divider()

                Text("Harnesses")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(model.primaryHarnesses.prefix(8)) { app in
                        let enabled = model.isSkillEnabled(skill, in: app.key)
                        HStack(spacing: 7) {
                            BrandIconView(appKey: app.key, size: 13)
                                .foregroundStyle(enabled ? Color.accentColor : Color.secondary)
                                .frame(width: 16)
                            Text(app.label)
                                .font(.callout)
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { enabled },
                                    set: { _ in model.requestToggleSkillApp(skill, appKey: app.key, requireConfirmationOnDisable: false) }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .disabled(!model.canMutateLibrary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.quaternary.opacity(0.45))
                        )
                    }
                }

                HStack(spacing: 8) {
                    Button("Open in Library") {
                        onInspectInLibrary(skill)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Copy Path") {
                        model.copyToPasteboard(PathUtils.toTilde(skill.realPath, home: model.store.userHome), label: "Path")
                        onDismiss()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func shortcutHint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(keys)
                .font(.caption2.monospaced().weight(.semibold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
