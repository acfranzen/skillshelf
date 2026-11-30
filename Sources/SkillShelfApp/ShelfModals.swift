import SwiftUI
import SkillShelfCore

// MARK: - 1. Native System Settings-Style Skill Set Sheet

struct SkillSetModalSheet: View {
    @Bindable var model: AppModel
    let existing: SkillSet?
    let initialSlugs: [String]
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }

    @State private var name: String = ""
    @State private var descriptionText: String = ""
    @State private var mode: SyncReconcileMode = .additive
    @State private var selectedHarnesses: Set<String> = ["claude", "grok", "grok-bot", "claude-duet", "muse", "dot"]
    @State private var selectedSlugs: Set<String> = []
    @State private var skillFilter: String = ""

    private var allHarnesses: [AppDefinition] {
        var base = HarnessCatalog.knownApps(home: model.store.userHome)
        for ch in model.state.customHarnesses ?? [] {
            if let idx = base.firstIndex(where: { $0.key == ch.key }) {
                base[idx].label = ch.label
                base[idx].globalPath = ch.globalPath
                if let dk = ch.deliveryKind { base[idx].deliveryKind = dk }
            } else {
                base.append(AppDefinition(key: ch.key, label: ch.label, globalPath: ch.globalPath, deliveryKind: ch.deliveryKind ?? .localDir))
            }
        }
        return base
    }

    private var deduplicatedSkills: [Skill] {
        model.deduplicatedSkillsBySlug.map(\.skill)
    }

    private var visibleSkills: [Skill] {
        let q = skillFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return deduplicatedSkills }
        return deduplicatedSkills.filter {
            $0.name.lowercased().contains(q) ||
            $0.slug.lowercased().contains(q) ||
            $0.description.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(existing == nil ? "New Skill Set" : "Edit Skill Set")
                        .font(.headline)
                    Text("Sync selected skills into ~/.agents/skills and export bundles.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let existing {
                    Button("Delete Set", role: .destructive) {
                        model.deleteSkillSet(existing)
                        close()
                    }
                    .controlSize(.small)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(.bar)

            Divider()

            Form {
                Section("General") {
                    TextField("Name", text: $name, prompt: Text("Core, Realie, Frontend…"))
                    TextField("Description", text: $descriptionText, prompt: Text("Optional note"))
                    Picker("Sync Mode", selection: $mode) {
                        Text("Additive (keep unlisted skills)").tag(SyncReconcileMode.additive)
                        Text("Exact Mirror (disable unlisted skills)").tag(SyncReconcileMode.mirror)
                    }
                }

                Section("Target Harnesses (\(selectedHarnesses.count) Selected)") {
                    ForEach(allHarnesses) { app in
                        Toggle(
                            isOn: Binding(
                                get: { selectedHarnesses.contains(app.key) },
                                set: { on in
                                    if on { selectedHarnesses.insert(app.key) }
                                    else { selectedHarnesses.remove(app.key) }
                                }
                            )
                        ) {
                            HStack(spacing: 8) {
                                BrandIconView(appKey: app.key, size: 14)
                                    .frame(width: 18)
                                Text(app.label)
                                Spacer()
                                Text(deliveryLabel(app.deliveryKind ?? .localDir))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section {
                    TextField("Filter skills…", text: $skillFilter)

                    ForEach(visibleSkills) { sk in
                        Toggle(
                            isOn: Binding(
                                get: { selectedSlugs.contains(sk.slug) },
                                set: { on in
                                    if on { selectedSlugs.insert(sk.slug) }
                                    else { selectedSlugs.remove(sk.slug) }
                                }
                            )
                        ) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(sk.name)
                                    .font(.body)
                                Text(sk.slug)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Included Skills (\(selectedSlugs.count) of \(deduplicatedSkills.count))")
                        Spacer()
                        Button("Select Visible") {
                            for sk in visibleSkills { selectedSlugs.insert(sk.slug) }
                        }
                        .font(.caption)
                        Button("Clear") {
                            selectedSlugs.removeAll()
                        }
                        .font(.caption)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction)

                Button("Save & Sync") {
                    model.saveSkillSet(
                        id: existing?.id,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        description: descriptionText,
                        skillSlugs: Array(selectedSlugs),
                        targetHarnesses: Array(selectedHarnesses),
                        mode: mode
                    )
                    close()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedSlugs.isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if let existing {
                name = existing.name
                descriptionText = existing.description ?? ""
                mode = existing.mode
                selectedSlugs = Set(existing.skillSlugs)
                selectedHarnesses = Set(existing.targetHarnesses)
            } else if !initialSlugs.isEmpty {
                selectedSlugs = Set(initialSlugs)
            }
        }
    }

    private func deliveryLabel(_ kind: HarnessDeliveryKind) -> String {
        switch kind {
        case .localDir: return "Symlink"
        case .localManifest: return "Manifest"
        case .cloudExport: return "Bundle"
        }
    }
}

// MARK: - 2. Native System Settings-Style Add Harness Sheet (With Live 250ms Path Probe)

struct AddHarnessModalSheet: View {
    @Bindable var model: AppModel
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }

    private let presets = ShelfHierarchyAnalyzer.harnessPresets()

    @State private var selectedPresetKey: String = "cursor"
    @State private var customLabel: String = ""
    @State private var customPath: String = "~/.cursor/skills"
    @State private var createFolder: Bool = true
    @State private var probeResult: PathProbeResult?
    @State private var isProbing: Bool = false
    @State private var probeTask: Task<Void, Never>?

    private var activePreset: HarnessPreset {
        presets.first { $0.key == selectedPresetKey } ?? presets[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Harness")
                        .font(.headline)
                    Text("Configure a local skills directory or cloud export bundle target.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(.bar)

            Divider()

            Form {
                Section {
                    Picker("Harness", selection: $selectedPresetKey) {
                        ForEach(presets) { preset in
                            Label {
                                Text(preset.label)
                            } icon: {
                                BrandIconView(appKey: preset.iconKey, size: 14)
                            }
                            .tag(preset.key)
                        }
                    }
                    .onChange(of: selectedPresetKey) { _, _ in
                        customPath = activePreset.defaultPath
                        triggerDebouncedProbe(for: activePreset.defaultPath)
                    }

                    if selectedPresetKey == "custom" {
                        TextField("Display Name", text: $customLabel, prompt: Text("My Custom Agent"))
                    }
                } header: {
                    Text("Preset")
                } footer: {
                    Text(activePreset.summary)
                }

                Section("Location") {
                    HStack {
                        TextField("Skills Directory", text: $customPath)
                            .font(.system(.body, design: .monospaced))
                            .onChange(of: customPath) { _, val in
                                triggerDebouncedProbe(for: val)
                            }

                        Button("Browse…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            panel.canCreateDirectories = true
                            if panel.runModal() == .OK, let url = panel.url {
                                customPath = PathUtils.toTilde(url.path, home: model.store.userHome)
                            }
                        }
                    }

                    Toggle("Create directory if missing", isOn: $createFolder)

                    if isProbing {
                        LabeledContent("Status") {
                            ProgressView().controlSize(.small)
                        }
                    } else if let probe = probeResult {
                        if probe.exists && probe.skillCount > 0 {
                            LabeledContent("Detected") {
                                Label("\(probe.skillCount) skill\(probe.skillCount == 1 ? "" : "s") found", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        } else if probe.exists {
                            LabeledContent("Detected", value: "Folder exists (0 skills)")
                        } else {
                            LabeledContent("Detected", value: "Will create on save")
                        }
                    }
                }

                if let overrides = model.state.customHarnesses, !overrides.isEmpty {
                    Section("Custom Overrides") {
                        ForEach(overrides) { ch in
                            HStack {
                                BrandIconView(appKey: ch.key, size: 13)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(ch.label)
                                    Text(ch.globalPath)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    model.removeCustomHarness(key: ch.key)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction)

                Button("Add Harness") {
                    let finalKey: String
                    let finalLabel: String
                    if selectedPresetKey == "custom" {
                        let clean = customLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                        finalLabel = clean.isEmpty ? "Custom Harness" : clean
                        finalKey = ShelfSyncEngine.slugifySetId(finalLabel)
                    } else {
                        finalKey = activePreset.key
                        finalLabel = activePreset.label
                    }
                    model.addOrUpdateHarness(
                        key: finalKey,
                        label: finalLabel,
                        globalPath: customPath,
                        deliveryKind: activePreset.deliveryKind,
                        createFolder: createFolder
                    )
                    close()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(customPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            triggerDebouncedProbe(for: customPath)
        }
    }

    private func triggerDebouncedProbe(for path: String) {
        probeTask?.cancel()
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            probeResult = nil
            return
        }
        isProbing = true
        let scanner = model.scanner
        probeTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let result = await Task.detached { scanner.probeSkillPath(trimmed) }.value
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.probeResult = result
                self.isProbing = false
            }
        }
    }
}

// MARK: - 3. Spotlight-Style In-App Quick Jump (`⌘K`)

struct CommandKModalSheet: View {
    @Bindable var model: AppModel
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isFocused: Bool

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }

    @State private var query: String = ""
    @State private var selectedSkillId: String?

    private var matches: [(skill: Skill, locationCount: Int)] {
        let base = model.deduplicatedSkillsBySlug
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { item in
            let sk = item.skill
            return sk.name.lowercased().contains(q) ||
                sk.description.lowercased().contains(q) ||
                sk.slug.lowercased().contains(q) ||
                sk.store.label.lowercased().contains(q) ||
                sk.apps.contains { $0.app.lowercased().contains(q) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)

                TextField("Jump to skill…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .onSubmit {
                        if let target = selectedSkillId ?? matches.first?.skill.id {
                            if model.sidebarSelection == .attention {
                                model.sidebarSelection = .all
                            }
                            model.selectedSkillId = target
                            model.isInspectorPresented = true
                            close()
                        }
                    }

                Button("Done") { close() }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(14)

            Divider()

            List(matches, id: \.skill.id, selection: $selectedSkillId) { entry in
                let sk = entry.skill
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(sk.name)
                            .font(.body.weight(.medium))
                        Text("\(sk.store.label) · \(sk.slug)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(sk.activeHarnessCount) active")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    if model.sidebarSelection == .attention {
                        model.sidebarSelection = .all
                    }
                    model.selectedSkillId = sk.id
                    model.isInspectorPresented = true
                    close()
                }
            }
            .listStyle(.inset)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            isFocused = true
            selectedSkillId = matches.first?.skill.id
        }
        .onChange(of: query) { _, _ in
            selectedSkillId = matches.first?.skill.id
        }
    }
}

// MARK: - 4. Native Destructive Confirmation Sheet

struct DisableConfirmationSheet: View {
    let confirmation: PendingConfirmation
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(confirmation.title)
                    .font(.headline)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(.bar)

            Divider()

            Form {
                Section {
                    Text(confirmation.description)
                        .foregroundStyle(.secondary)
                }

                if !confirmation.operations.isEmpty {
                    Section("Affected Paths") {
                        ForEach(confirmation.operations) { op in
                            LabeledContent(op.label) {
                                Text(op.path)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)

                Button(confirmation.confirmButtonTitle, role: .destructive) {
                    onConfirm()
                }
                .buttonStyle(.borderedProminent)
                .tint(confirmation.isDestructiveDelete ? .red : .accentColor)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 5. Native Grouped Watch Folders Sheet

struct WatchFoldersSheet: View {
    @Bindable var model: AppModel
    var onDismiss: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }

    @State private var folderInput: String = ""
    @State private var probe: PathProbeResult?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Watch Folders")
                        .font(.headline)
                    Text("Additional directories recursively scanned up to 4 levels deep.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(.bar)

            Divider()

            Form {
                Section("Add Folder") {
                    HStack {
                        TextField("~/my-skills", text: $folderInput)
                            .font(.system(.body, design: .monospaced))
                            .onChange(of: folderInput) { _, val in
                                let trimmed = val.trimmingCharacters(in: .whitespaces)
                                probe = trimmed.isEmpty ? nil : model.scanner.probeSkillPath(trimmed)
                            }

                        Button("Browse…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url {
                                folderInput = PathUtils.toTilde(url.path, home: model.store.userHome)
                            }
                        }

                        Button("Add") {
                            let clean = folderInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            model.addWatchFolder(clean)
                            folderInput = ""
                            probe = nil
                        }
                        .disabled(folderInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let probe {
                        LabeledContent("Detected") {
                            Text(probe.exists ? "\(probe.skillCount) skill(s)" : "Folder not found")
                                .foregroundStyle(probe.exists ? .green : .orange)
                        }
                    }
                }

                Section("Watched Folders") {
                    if model.state.customWatchFolders.isEmpty {
                        Text("No custom folders added.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.state.customWatchFolders, id: \.self) { folder in
                            HStack {
                                Label(folder, systemImage: "folder")
                                    .font(.system(.body, design: .monospaced))
                                Spacer()
                                Button {
                                    model.store.revealInFinder(folder)
                                } label: {
                                    Image(systemName: "arrow.right.circle")
                                }
                                .buttonStyle(.plain)

                                Button(role: .destructive) {
                                    model.removeWatchFolder(folder)
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Spacer()
                Button("Done") { close() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
