import AppKit
import SwiftUI
import SkillShelfCore

/// Dedicated macOS Settings window (`⌘,`) housing toggles and background options
/// removed from the menu bar search popover.
struct SettingsWindowView: View {
    @Bindable var model: AppModel
    var updates: AppUpdates? = nil
    var onOpenLibrary: () -> Void
    var onOpenFlaggedTriage: () -> Void

    enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "General"
        case sync = "Sync"
        case vault = "SkillVault"
        case alerts = "Alerts"

        var id: String { rawValue }
    }

    @State private var selectedTab: SettingsTab

    init(
        model: AppModel,
        updates: AppUpdates? = nil,
        initialTab: SettingsTab = .general,
        onOpenLibrary: @escaping () -> Void,
        onOpenFlaggedTriage: @escaping () -> Void
    ) {
        self.model = model
        self.updates = updates
        self._selectedTab = State(initialValue: initialTab)
        self.onOpenLibrary = onOpenLibrary
        self.onOpenFlaggedTriage = onOpenFlaggedTriage
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 18)
            .padding(.top, 14)
            .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .general:
                        generalSection
                    case .sync:
                        syncSection
                    case .vault:
                        VaultSettingsTabView(vault: model.vault)
                    case .alerts:
                        alertsSection
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 460, height: 396)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup {
                settingsRow(
                    title: "Launch at Login",
                    subtitle: "Start SkillShelf quietly in the menu bar when macOS starts."
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { model.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(model.isChangingLaunchAtLogin)
                }

                Divider().padding(.leading, 14)

                settingsRow(
                    title: "Global Search Shortcut",
                    subtitle: "Open quick search from any app."
                ) {
                    Text("⌘⇧S")
                        .font(.caption.monospaced().weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }

                if let updates {
                    Divider().padding(.leading, 14)

                    settingsRow(
                        title: "Automatically Check for Updates",
                        subtitle: "Check quietly every hour and when your Mac wakes."
                    ) {
                        Toggle(
                            "",
                            isOn: Binding(
                                get: { updates.automaticallyChecksForUpdates },
                                set: { updates.automaticallyChecksForUpdates = $0 }
                            )
                        )
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }

                    Divider().padding(.leading, 14)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Software Updates")
                                    .font(.callout.weight(.medium))
                                if let versionBadge = appVersionBadge {
                                    Text(versionBadge)
                                        .font(.caption2.monospaced().weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.quaternary, in: Capsule())
                                }
                            }
                            Text(updatesSubtitle(for: updates))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        Button(updates.title) {
                            updates.performAction()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!updates.enabled)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                }
            }

            settingsGroup {
                settingsRow(
                    title: "SkillShelf Library",
                    subtitle: "Manage harnesses, skill sets, and flagged issues."
                ) {
                    Button("Open Window") {
                        onOpenLibrary()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            HStack {
                Text(footerMetadataText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .textSelection(.enabled)
                Spacer()
                Button("Quit SkillShelf") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.top, 2)
        }
    }

    private var syncSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup {
                settingsRow(
                    title: "Auto-Sync Skill Sets",
                    subtitle: "Automatically sync saved Skill Sets when skill files change."
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { model.autoSyncWatcherEnabled },
                            set: { model.setAutoSyncWatcher($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!model.canMutateLibrary)
                }

                Divider().padding(.leading, 14)

                settingsRow(
                    title: "Background Watcher",
                    subtitle: "Watches skill folders only and ignores agent logs, caches, and sessions."
                ) {
                    Text("Active")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }

            settingsGroup {
                settingsRow(
                    title: "Local Usage Index",
                    subtitle: usageIndexSubtitle
                ) {
                    HStack(spacing: 6) {
                        Button("Refresh") {
                            model.refreshUsageIndex(reindex: false)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isIndexingUsage)

                        Button("Rebuild") {
                            model.refreshUsageIndex(reindex: true)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(model.isIndexingUsage)
                    }
                }
            }

            settingsGroup {
                settingsRow(
                    title: "Rescan Folders",
                    subtitle: "Refresh the list from disk without changing any files."
                ) {
                    Button {
                        Task { await model.refreshScan(reason: .manual) }
                    } label: {
                        Label(model.rescanActionTitle, systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(model.isScanning || model.isSyncing)
                    .help(model.rescanActionHelp)
                }

                Divider().padding(.leading, 14)

                settingsRow(
                    title: "Sync Skill Sets",
                    subtitle: "Link saved Skill Sets across apps and refresh exports."
                ) {
                    Button {
                        model.syncNow()
                    } label: {
                        Label(model.syncActionTitle, systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(!model.canMutateLibrary || model.isFindingSkills)
                    .help(model.syncActionHelp)
                }
            }
        }
    }

    private var alertsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsGroup {
                settingsRow(
                    title: "Drift & New Skill Alerts",
                    subtitle: "Send macOS notifications for new skills, drift, or broken symlinks."
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { model.notificationsEnabled },
                            set: { model.setNotificationsEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(!model.canMutateLibrary)
                }

                Divider().padding(.leading, 14)

                settingsRow(
                    title: "Flagged Skills",
                    subtitle: model.issues.isEmpty
                        ? "No drift or broken symlinks detected."
                        : "\(model.issues.count) item\(model.issues.count == 1 ? "" : "s") need attention in the Library."
                ) {
                    if !model.issues.isEmpty {
                        Button("Review") {
                            onOpenFlaggedTriage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
            }
        }
    }

    private var appVersionBadge: String? {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? (updates?.installedVersion.isEmpty == false ? updates?.installedVersion : nil)
        guard let short else { return nil }
        return "v\(short)"
    }

    private var footerMetadataText: String {
        let skillsText = "\(model.uniqueSkillCount) skills indexed"
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? (updates?.installedVersion.isEmpty == false ? updates?.installedVersion : nil)
        let build = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
            .flatMap { $0.isEmpty ? nil : $0 }
        guard let short else { return skillsText }
        let versionPart = build.map { "v\(short) (\($0))" } ?? "v\(short)"
        return "\(versionPart) · \(skillsText)"
    }

    private var usageIndexSubtitle: String {
        if model.isIndexingUsage {
            if let p = model.usageIndexProgress, p.totalFiles > 0 {
                return "Indexing transcripts (\(p.scannedFiles)/\(p.totalFiles))…"
            }
            return "Indexing local harness transcripts…"
        }
        let status = model.usageIndexStatus
        if status.totalInvocations == 0 && status.indexedFiles == 0 {
            return "Counts skill runs across local harnesses in ~/.skillemetry/usage.sqlite."
        }
        return "\(status.totalInvocations) runs across \(status.uniqueSkills) skills · \(status.indexedFiles) transcripts indexed."
    }

    private func updatesSubtitle(for updates: AppUpdates) -> String {
        switch updates.status {
        case .idle, .current:
            return "\(updates.hint) · \(updates.channelLabel)"
        case .checking, .available, .installing, .failed:
            return updates.hint
        }
    }

    private func settingsGroup<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func settingsRow<Trailing: View>(
        title: String,
        subtitle: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}
