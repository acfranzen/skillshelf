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
    @State private var saveError: String?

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
                        saveError = nil
                        model.deleteSkillSet(existing, onSuccess: { close() }, onFailure: { saveError = $0 })
                    }
                    .controlSize(.small)
                    .disabled(!model.canMutateLibrary)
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
                    TextField("Filter skills…", text: $model.skillSetFilter)

                    ForEach(model.skillSetMatches) { sk in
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
                        Text("Included Skills (\(selectedSlugs.count) of \(model.deduplicatedSkillsBySlug.count))")
                        Spacer()
                        Button("Select Visible") {
                            for sk in model.skillSetMatches { selectedSlugs.insert(sk.slug) }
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
                if let saveError {
                    Text(saveError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction)

                Button("Save & Sync") {
                    saveError = nil
                    model.saveSkillSet(
                        id: existing?.id,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        description: descriptionText,
                        skillSlugs: Array(selectedSlugs),
                        targetHarnesses: Array(selectedHarnesses),
                        mode: mode,
                        onSuccess: { close() },
                        onFailure: { saveError = $0 }
                    )
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canMutateLibrary || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedSlugs.isEmpty)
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
        .onDisappear { model.skillSetFilter = "" }
    }

    private func deliveryLabel(_ kind: HarnessDeliveryKind) -> String {
        switch kind {
        case .localDir: return "Symlink"
        case .localManifest: return "Manifest"
        case .cloudExport: return "Bundle"
        }
    }
}

@MainActor
@Observable
private final class FolderProbe {
    private var completed: (path: String, result: PathProbeResult)?
    private(set) var checkingPath: String?

    func result(for path: String) -> PathProbeResult? {
        completed?.path == path ? completed?.result : nil
    }

    func check(_ path: String, with scanner: SkillScanner) async {
        guard !Task.isCancelled else { return }
        completed = nil
        checkingPath = nil
        guard !path.isEmpty,
              (try? await Task.sleep(for: .milliseconds(250))) != nil,
              !Task.isCancelled else { return }

        checkingPath = path
        let result = await Task.detached(priority: .userInitiated) {
            scanner.probeSkillPath(path)
        }.value
        guard !Task.isCancelled else { return }
        completed = (path, result)
        checkingPath = nil
    }
}

// MARK: - 2. Native System Settings-Style Add Harness Sheet (With Live 250ms Path Probe)

struct AddHarnessModalSheet: View {
    @Bindable var model: AppModel
    @State private var saveError: String?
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
    @State private var folderProbe = FolderProbe()

    private var trimmedPath: String {
        customPath.trimmingCharacters(in: .whitespacesAndNewlines)
    }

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

                    if folderProbe.checkingPath == trimmedPath {
                        ProgressView("Checking folder…").controlSize(.small)
                    } else if let probe = folderProbe.result(for: trimmedPath) {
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
                if let saveError {
                    Text(saveError).font(.caption).foregroundStyle(.red)
                } else if let progress = model.pendingMutation {
                    ProgressView(progress).controlSize(.small)
                }
                Spacer()
                Button("Cancel") { close() }
                    .keyboardShortcut(.cancelAction)

                Button("Add Harness") {
                    saveError = nil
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
                        createFolder: createFolder,
                        onSuccess: { close() },
                        onFailure: { saveError = $0 }
                    )
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedPath.isEmpty || !model.canMutateLibrary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: trimmedPath) {
            await folderProbe.check(trimmedPath, with: model.scanner)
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

    @State private var selectedSkillId: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.secondary)

                TextField("Jump to skill…", text: $model.commandKQuery)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($isFocused)
                    .onSubmit {
                        if let target = selectedSkillId ?? model.commandKMatches.first?.skill.id {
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

            List(model.commandKMatches, id: \.skill.id, selection: $selectedSkillId) { entry in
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
            selectedSkillId = model.commandKMatches.first?.skill.id
        }
        .onChange(of: model.commandKQuery) { _, _ in
            selectedSkillId = model.commandKMatches.first?.skill.id
        }
        .onDisappear { model.commandKQuery = "" }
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
    @State private var folderProbe = FolderProbe()
    @State private var saveError: String?

    private var trimmedPath: String {
        folderInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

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

                        Button("Browse…") {
                            let panel = NSOpenPanel()
                            panel.canChooseDirectories = true
                            panel.canChooseFiles = false
                            if panel.runModal() == .OK, let url = panel.url {
                                folderInput = PathUtils.toTilde(url.path, home: model.store.userHome)
                            }
                        }

                        Button("Add") {
                            let submitted = trimmedPath
                            saveError = nil
                            model.addWatchFolder(submitted, onSuccess: {
                                if trimmedPath == submitted { folderInput = "" }
                            }, onFailure: { saveError = $0 })
                        }
                        .disabled(trimmedPath.isEmpty || !model.canMutateLibrary)
                    }

                    if folderProbe.checkingPath == trimmedPath {
                        ProgressView("Checking folder…").controlSize(.small)
                    } else if let probe = folderProbe.result(for: trimmedPath) {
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
                                    saveError = nil
                                    model.removeWatchFolder(folder, onFailure: { saveError = $0 })
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.plain)
                                .disabled(!model.canMutateLibrary)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                if let saveError {
                    Text(saveError).font(.caption).foregroundStyle(.red)
                } else if let progress = model.pendingMutation {
                    ProgressView(progress).controlSize(.small)
                }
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
        .task(id: trimmedPath) {
            await folderProbe.check(trimmedPath, with: model.scanner)
        }
    }
}
