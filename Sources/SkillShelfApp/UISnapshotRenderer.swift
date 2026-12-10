import AppKit
import SwiftUI
import SkillShelfCore

/// Renders pixel-accurate snapshots of real macOS 26 `NSWindow` + `NSHostingController` / `NSHostingView` hierarchies.
@MainActor
enum UISnapshotRenderer {
    static func renderUsageShowcase(model: AppModel, outputDir: String) async {
        try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
        model.usageTimeRange = .allTime
        // Wait briefly for the startup incremental usage pass (~500ms) so status & counts are settled
        for _ in 0..<25 where model.isIndexingUsage {
            try? await Task.sleep(for: .milliseconds(100))
        }
        model.reloadUsageSummaries()

        let broSkill = model.scanResult.skills.first(where: { $0.slug.lowercased() == "bro" })
            ?? model.scanResult.skills.max(by: { model.usageCount(for: $0) < model.usageCount(for: $1) })

        if let broSkill {
            model.selectedSkillId = broSkill.id
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: model, skill: broSkill),
                size: CGSize(width: 1100, height: 760),
                appearance: .darkAqua,
                to: "\(outputDir)/01-bro-inspector-dark.png"
            )
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: model, skill: broSkill),
                size: CGSize(width: 1100, height: 760),
                appearance: .aqua,
                to: "\(outputDir)/02-bro-inspector-light.png"
            )
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: model, skill: broSkill, initialUsageChartExpanded: true),
                size: CGSize(width: 1100, height: 760),
                appearance: .darkAqua,
                to: "\(outputDir)/03-bro-usage-modal-dark.png"
            )
        }

        model.sidebarSelection = .all
        model.browserLayoutMode = .cards
        model.isInspectorPresented = false
        model.sortOrder = .mostUsed
        await captureDirectSheetSnapshot(
            HeroWindowShowcaseView(model: model),
            size: CGSize(width: 1440, height: 860),
            appearance: .darkAqua,
            to: "\(outputDir)/03-library-most-used-dark.png"
        )

        await captureFloatingPanelSnapshot(
            SettingsWindowView(
                model: model,
                initialTab: .sync,
                onOpenLibrary: {},
                onOpenFlaggedTriage: {}
            ),
            panelSize: CGSize(width: 460, height: 396),
            cornerRadius: 14,
            appearance: .darkAqua,
            to: "\(outputDir)/04-settings-sync-usage-dark.png"
        )
    }

    static func renderAll(model: AppModel, outputDir: String) async {
        try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

        if let sample = model.scanResult.skills.first(where: { $0.store.key == "shared" }) ?? model.scanResult.skills.first {
            model.selectedSkillId = sample.id
        }

        // 1. Cards Gallery View (Dark Mode — Full-Width Apple Shortcuts Grid)
        model.sidebarSelection = .all
        model.browserLayoutMode = .cards
        model.isInspectorPresented = false
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .darkAqua,
            to: "\(outputDir)/01-cards-dark.png"
        )

        // 2. Cards Gallery View (Light Mode — Full-Width Apple Shortcuts Grid)
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .aqua,
            to: "\(outputDir)/02-cards-light.png"
        )

        // 3. 3-Column List Mode (Dark Mode)
        model.browserLayoutMode = .list
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .darkAqua,
            to: "\(outputDir)/03-list-dark.png"
        )

        // 4. 3-Column Flagged Issues Triage (Show the review card and locations for a drift issue)
        model.browserLayoutMode = .list
        model.sidebarSelection = .attention
        model.selectedIssueId = model.issues.first(where: { $0.type == .drift })?.id ?? model.issues.first?.id
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .aqua,
            to: "\(outputDir)/04-flagged-triage.png"
        )

        // 5. Side-by-Side Diff Sheet (Dark Mode)
        if let drift = model.issues.first(where: { $0.type == .drift && $0.locations.count >= 2 }) {
            await model.showDiff(for: drift)?.value
            if let ctx = model.activeDiffContext {
                await captureDirectSheetSnapshot(
                    SkillDiffInspectorSheet(context: ctx, onClose: {}),
                    size: CGSize(width: 960, height: 600),
                    appearance: .darkAqua,
                    to: "\(outputDir)/05-diff-sheet-dark.png"
                )
            }
            model.activeDiffContext = nil
        }

        // 6. Menu Bar Liquid Glass Popover (Compact Light, Compact Dark, Expanded Quick Look Dark, Settings Dark)
        model.menuQuickLookSkillId = nil
        model.isMenuFeedExpanded = false
        await captureFloatingPanelSnapshot(
            MenuBarPopoverView(model: model, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {})
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)),
            panelSize: CGSize(
                width: DesktopShellCoordinator.compactMenuSize.width,
                height: DesktopShellCoordinator.compactMenuSize.height
            ),
            appearance: .aqua,
            to: "\(outputDir)/06-menubar-glass.png"
        )

        await captureFloatingPanelSnapshot(
            MenuBarPopoverView(model: model, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {})
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)),
            panelSize: CGSize(
                width: DesktopShellCoordinator.compactMenuSize.width,
                height: DesktopShellCoordinator.compactMenuSize.height
            ),
            appearance: .darkAqua,
            to: "\(outputDir)/06a-menubar-dark.png"
        )

        if let qlSkill = model.menuFilteredSkills.first {
            model.menuQuickLookSkillId = qlSkill.id
            await captureFloatingPanelSnapshot(
                MenuBarPopoverView(model: model, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {})
                    .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)),
                panelSize: CGSize(
                    width: DesktopShellCoordinator.expandedMenuSize.width,
                    height: DesktopShellCoordinator.expandedMenuSize.height
                ),
                appearance: .darkAqua,
                to: "\(outputDir)/06b-menubar-quicklook-dark.png"
            )
            model.menuQuickLookSkillId = nil
        }

        await captureFloatingPanelSnapshot(
            SettingsWindowView(model: model, onOpenLibrary: {}, onOpenFlaggedTriage: {}),
            panelSize: CGSize(width: 460, height: 344),
            cornerRadius: 14,
            appearance: .darkAqua,
            to: "\(outputDir)/06c-settings-dark.png"
        )

        // 7. Spotlight `⌘⇧S` Liquid Glass Launcher (Dark Mode)
        await captureFloatingPanelSnapshot(
            QuickLauncherView(model: model, onDismiss: {}, onInspectInLibrary: { _ in })
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous)),
            panelSize: CGSize(width: 660, height: 440),
            cornerRadius: 20,
            appearance: .darkAqua,
            to: "\(outputDir)/07-spotlight-launcher.png"
        )

        // 8. Grouped Form Sheets (Add Harness & Skill Set)
        await captureDirectSheetSnapshot(
            AddHarnessModalSheet(model: model),
            size: CGSize(width: 520, height: 500),
            appearance: .aqua,
            to: "\(outputDir)/08-add-harness-sheet.png"
        )

        await captureDirectSheetSnapshot(
            SkillSetModalSheet(model: model, existing: (model.state.skillSets ?? []).first, initialSlugs: []),
            size: CGSize(width: 580, height: 620),
            appearance: .aqua,
            to: "\(outputDir)/09-skill-set-sheet.png"
        )

        // 9. Export Liquid Glass AppIcon preview PNG
        if let iconImage = NSImage(contentsOfFile: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/AppIcon.icns").path),
           let tiff = iconImage.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: "\(outputDir)/10-app-icon.png"))
        }

        // 10. Direct Sidebar Hierarchy Verification (since WindowServer CABackdropLayer sidebar isn't read by CPU cacheDisplay)
        model.sidebarSelection = .all
        await captureDirectSheetSnapshot(
            LibraryWindowView(model: model).sidebarList,
            size: CGSize(width: 250, height: 740),
            appearance: .aqua,
            to: "\(outputDir)/11-sidebar-hierarchy.png"
        )

        // 11. Direct Cards Gallery Grid Verification (Dark & Light, bypassing NavigationSplitView scroll-pocket CABackdropLayer)
        model.browserLayoutMode = .cards
        await captureDirectSheetSnapshot(
            LibraryWindowView(model: model).cardsGalleryColumn
                .frame(width: 1360, height: 840)
                .background(Color(white: 0.115)),
            size: CGSize(width: 1360, height: 840),
            appearance: .darkAqua,
            to: "\(outputDir)/12-cards-gallery-dark.png"
        )

        await captureDirectSheetSnapshot(
            LibraryWindowView(model: model).cardsGalleryColumn
                .frame(width: 1360, height: 840)
                .background(Color(white: 0.955)),
            size: CGSize(width: 1360, height: 840),
            appearance: .aqua,
            to: "\(outputDir)/13-cards-gallery-light.png"
        )

        // 12. 2-Column Card Details Inspector Modal (Dark & Light, matching Web layout)
        if let sampleSkill = model.scanResult.skills.first(where: { $0.slug == "agent-browser" })
            ?? model.scanResult.skills.first(where: { $0.store.key == "shared" })
            ?? model.scanResult.skills.first {
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: model, skill: sampleSkill, onClose: {}),
                size: CGSize(width: 1120, height: 780),
                appearance: .darkAqua,
                to: "\(outputDir)/14-card-details-modal-dark.png"
            )
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: model, skill: sampleSkill, onClose: {}),
                size: CGSize(width: 1120, height: 780),
                appearance: .aqua,
                to: "\(outputDir)/15-card-details-modal-light.png"
            )
        }

        // 13. Full-Window Dark Hero Shot (1440x860: Sidebar + Unified Toolbar + 3-Column Cards Grid)
        model.sidebarSelection = .all
        model.browserLayoutMode = .cards
        model.isInspectorPresented = false
        await captureDirectSheetSnapshot(
            HeroWindowShowcaseView(model: model),
            size: CGSize(width: 1440, height: 860),
            appearance: .darkAqua,
            to: "\(outputDir)/16-hero-window-dark.png"
        )

        model.sidebarSelection = .all
        model.browserLayoutMode = .cards
        model.isInspectorPresented = false
    }

    static func renderVaultShowcase(outputDir: String) async {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vault-showcase-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let blogDir = agentsDir.appendingPathComponent("realie--blog-writer")
        try? fm.createDirectory(at: blogDir, withIntermediateDirectories: true)
        let blogMd = """
        ---
        name: Blog Writer
        description: Drafts Realie launch posts, product updates, and SEO explainers with consistent voice and CTA rules.
        metadata:
          version: "v2"
          vault_id: "realie/blog-writer"
        ---
        # Realie Blog Writer

        1. Lead with one concrete reader takeaway in the first 2 sentences.
        2. Keep paragraphs under 4 lines and pair claims with real numbers.
        3. End with a single clear call to action.
        """
        try? blogMd.write(to: blogDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let store = ShelfStore(userHome: tempHome.path)
        let signedOutModel = AppModel(store: store)
        signedOutModel.vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl
        )
        await signedOutModel.refreshScan()

        // 1. Settings -> SkillVault (Signed Out / Setup)
        await captureFloatingPanelSnapshot(
            SettingsWindowView(
                model: signedOutModel,
                initialTab: .vault,
                onOpenLibrary: {},
                onOpenFlaggedTriage: {}
            ),
            panelSize: CGSize(width: 480, height: 420),
            cornerRadius: 14,
            appearance: .aqua,
            to: "\(outputDir)/vault-01-settings-setup.png"
        )

        // 2. Settings -> SkillVault (Connected + Linked Private Repo + Cloud Harnesses)
        let connectedModel = AppModel(store: store)
        let memTokens = InMemoryVaultTokenStore(initialToken: "sv_showcase_demo_token")
        let connectedVault = VaultAppState(
            store: store,
            client: VaultClient(store: store, tokenStore: memTokens)
        )
        let meJson = """
        {
          "user": { "id": "01JUSER", "handle": "acfranzen", "email": "adam@realie.ai" },
          "githubConnected": true,
          "personalNamespace": {
            "id": "01JNS",
            "slug": "acfranzen",
            "kind": "user",
            "storageMode": "github",
            "githubOwner": "acfranzen",
            "githubRepo": "skillvault",
            "githubBranch": "main",
            "githubVisibility": "private"
          },
          "organizations": [
            { "orgId": "01JORG", "slug": "realie", "name": "Realie", "role": "owner", "teamId": null }
          ],
          "token": { "id": "01JTOK", "name": "SkillShelf.app", "prefix": "sv_showca", "scopes": ["*"] }
        }
        """
        connectedVault.me = try? JSONDecoder().decode(VaultMeResponse.self, from: Data(meJson.utf8))
        connectedVault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "realie",
            activeProfile: "default",
            lockRevision: 4,
            repoLinked: true,
            githubRepo: "acfranzen/skillvault",
            subscribedPacks: [
                VaultSubscribedPackState(
                    vaultId: "realie/marketing",
                    pinnedRelease: "v2",
                    latestRelease: "v3",
                    updateAvailable: true
                ),
                VaultSubscribedPackState(
                    vaultId: "acfranzen/core",
                    pinnedRelease: "v1",
                    latestRelease: "v1",
                    updateAvailable: false
                )
            ],
            syncedSkills: [
                "realie--blog-writer": VaultSyncedSkillState(
                    vaultId: "realie/blog-writer",
                    folderName: "realie--blog-writer",
                    versionNumber: 2,
                    label: "v2",
                    contentHash: String(repeating: "a", count: 64),
                    sourcePack: "realie/marketing"
                )
            ]
        )

        let lockJson = """
        {
          "profile": "default",
          "profileId": "01JPROF",
          "lockRevision": 4,
          "updatedAt": "2026-12-01T18:00:00.000Z",
          "packs": [
            {
              "packId": "01JPACK1",
              "vaultId": "realie/marketing",
              "pinnedReleaseId": "01JREL2",
              "pinnedRelease": "v2",
              "pinnedReleaseNumber": 2,
              "trackChannel": "default",
              "latestRelease": "v3",
              "latestReleaseNumber": 3,
              "updateAvailable": true,
              "subscribedAt": "2026-12-01T17:00:00.000Z"
            },
            {
              "packId": "01JPACK2",
              "vaultId": "acfranzen/core",
              "pinnedReleaseId": "01JREL1",
              "pinnedRelease": "v1",
              "pinnedReleaseNumber": 1,
              "trackChannel": "default",
              "latestRelease": "v1",
              "latestReleaseNumber": 1,
              "updateAvailable": false,
              "subscribedAt": "2026-12-01T16:00:00.000Z"
            }
          ],
          "skills": [
            {
              "vaultId": "realie/blog-writer",
              "namespace": "realie",
              "slug": "blog-writer",
              "folderName": "realie--blog-writer",
              "skillId": "01JSK1",
              "versionId": "01JVER3",
              "versionNumber": 3,
              "label": "v3",
              "contentHash": "\(String(repeating: "b", count: 64))",
              "gitCommitSha": "\(String(repeating: "c", count: 40))",
              "fileCount": 1,
              "sizeBytes": 310,
              "sourcePack": "realie/marketing",
              "downloadUrl": "https://vault.skillemetry.ai/v1/skills/realie/blog-writer/versions/v3/archive"
            }
          ]
        }
        """
        connectedVault.profileLock = try? JSONDecoder().decode(VaultProfileLockResponse.self, from: Data(lockJson.utf8))

        // Copy connected vault state onto connectedModel.vault
        connectedModel.vault.me = connectedVault.me
        connectedModel.vault.localState = connectedVault.localState
        connectedModel.vault.profileLock = connectedVault.profileLock
        try? connectedModel.vault.client.saveLocalState(connectedVault.localState)
        if let credData = try? JSONEncoder().encode(
            VaultCredentialsFile(
                baseUrl: connectedVault.localState.baseUrl,
                token: "sv_showcase_demo_token",
                handle: "acfranzen",
                namespace: "acfranzen"
            )
        ) {
            try? ZipArchiveWriter.writeDataAtomically(credData, to: store.vaultCredentialsPath)
        }
        await connectedModel.refreshScan()

        await captureFloatingPanelSnapshot(
            SettingsWindowView(
                model: connectedModel,
                initialTab: .vault,
                onOpenLibrary: {},
                onOpenFlaggedTriage: {}
            ),
            panelSize: CGSize(width: 480, height: 470),
            cornerRadius: 14,
            appearance: .aqua,
            to: "\(outputDir)/vault-02-settings-connected.png"
        )

        // 3. Sidebar -> Packs (with live Update badge & + button)
        await captureDirectSheetSnapshot(
            LibrarySidebarView(model: connectedModel),
            size: CGSize(width: 280, height: 560),
            appearance: .aqua,
            to: "\(outputDir)/vault-03-sidebar-packs.png"
        )

        // 4. Add SkillVault Pack Sheet
        await captureDirectSheetSnapshot(
            AddVaultPackSheet(vault: connectedModel.vault, onDismiss: {}),
            size: CGSize(width: 440, height: 235),
            appearance: .aqua,
            to: "\(outputDir)/vault-04-add-pack-sheet.png"
        )

        // 5. Skill Inspector with namespace badge (realie) + Pull v3 action
        if let blogSkill = connectedModel.scanResult.skills.first(where: { $0.slug == "realie--blog-writer" }) {
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: connectedModel, skill: blogSkill, onClose: {}),
                size: CGSize(width: 1120, height: 740),
                appearance: .aqua,
                to: "\(outputDir)/vault-05-inspector-vault.png"
            )

            // 6. 3-Way Version Conflict Resolution Sheet (409 Conflict)
            let conflict = VaultPublishConflictState(
                skill: blogSkill,
                namespace: "realie",
                slug: "blog-writer",
                note: "Tighter CTA rules",
                info: VaultConflictInfo(
                    latestVersion: "v3",
                    latestVersionNumber: 3,
                    latestContentHash: String(repeating: "b", count: 64)
                ),
                message: "Latest version is v3"
            )
            await captureDirectSheetSnapshot(
                VaultConflictResolutionSheet(vault: connectedModel.vault, conflict: conflict),
                size: CGSize(width: 420, height: 280),
                appearance: .aqua,
                to: "\(outputDir)/vault-06-conflict-sheet.png"
            )
        }

        // 7a. Guided Setup — Step 1 (Quiet Native)
        await captureDirectSheetSnapshot(
            VaultGuidedSetupSheet(model: signedOutModel, onDismiss: {})
                .background(Color(nsColor: .windowBackgroundColor)),
            size: CGSize(width: 490, height: 270),
            appearance: .darkAqua,
            to: "\(outputDir)/vault-07a-setup-signin.png"
        )

        // 7. Zero-Terminal Guided Setup Sheet — Step 2 (Two Cards: existing /skills vs new skillvault)
        let repoPickerModel = AppModel(store: store)
        repoPickerModel.vault.me = connectedVault.me
        repoPickerModel.vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: false
        )
        repoPickerModel.vault.gitHubRepos = [
            VaultGitHubRepoCandidate(
                owner: "acfranzen",
                repo: "skills",
                fullName: "acfranzen/skills",
                defaultBranch: "main",
                visibility: "public",
                description: "Public agent skills catalog. Install with: npx skills add acfranzen/skills",
                htmlUrl: "https://github.com/acfranzen/skills",
                updatedAt: "2026-12-01T18:00:00Z",
                suggestedSkillsRepo: true
            ),
            VaultGitHubRepoCandidate(
                owner: "acfranzen",
                repo: "skillemetry",
                fullName: "acfranzen/skillemetry",
                defaultBranch: "main",
                visibility: "private",
                description: "Skill hub & SkillVault registry",
                htmlUrl: "https://github.com/acfranzen/skillemetry",
                updatedAt: "2026-12-01T17:20:00Z",
                suggestedSkillsRepo: false
            ),
            VaultGitHubRepoCandidate(
                owner: "acfranzen",
                repo: "skillshelf",
                fullName: "acfranzen/skillshelf",
                defaultBranch: "main",
                visibility: "public",
                description: "Native macOS skill manager",
                htmlUrl: "https://github.com/acfranzen/skillshelf",
                updatedAt: "2026-11-18T09:10:00Z",
                suggestedSkillsRepo: false
            )
        ]
        await captureDirectSheetSnapshot(
            VaultGuidedSetupSheet(model: repoPickerModel, onDismiss: {})
                .background(Color(nsColor: .windowBackgroundColor)),
            size: CGSize(width: 600, height: 340),
            appearance: .darkAqua,
            to: "\(outputDir)/vault-07-setup-repo-picker.png"
        )

        // 8. Zero-Terminal Guided Setup Sheet — Step 3 (2-Card Dry-Run Summary: Download & Upload)
        let localDraft1 = agentsDir.appendingPathComponent("weekly-digest")
        let localDraft2 = agentsDir.appendingPathComponent("pr-reviewer")
        try? fm.createDirectory(at: localDraft1, withIntermediateDirectories: true)
        try? fm.createDirectory(at: localDraft2, withIntermediateDirectories: true)
        try? "---\nname: Weekly Digest\ndescription: Summarizes shipped changes for stakeholders.\n---\n# Weekly Digest\n"
            .write(to: localDraft1.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try? "---\nname: PR Reviewer\ndescription: Reviews pull requests for regressions and edge cases.\n---\n# PR Reviewer\n"
            .write(to: localDraft2.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let syncStepModel = AppModel(store: store)
        syncStepModel.vault.me = connectedVault.me
        syncStepModel.vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skills",
            syncedSkills: connectedVault.localState.syncedSkills
        )
        syncStepModel.vault.lastLinkedRepoVisibility = "public"
        syncStepModel.vault.lastLinkedRepoCreated = false
        syncStepModel.vault.lastImportedSkills = [
            VaultImportedSkillBrief(slug: "release-notes", vaultId: "acfranzen/release-notes", version: "v1", status: "imported"),
            VaultImportedSkillBrief(slug: "blog-writer", vaultId: "acfranzen/blog-writer", version: "v1", status: "imported")
        ]
        syncStepModel.vault.lastImportedSkillCount = 2
        await syncStepModel.refreshScan()

        await captureDirectSheetSnapshot(
            VaultGuidedSetupSheet(model: syncStepModel, onDismiss: {})
                .background(Color(nsColor: .windowBackgroundColor)),
            size: CGSize(width: 580, height: 380),
            appearance: .darkAqua,
            to: "\(outputDir)/vault-08-setup-sync-skills.png"
        )

        // 8b. Stress-test render with 100 authored local skills (shows progressive filter + Clear/Select all bar)
        let manyHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vault-100-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: manyHome) }
        let manyAgentsDir = manyHome.appendingPathComponent(".agents/skills")
        let sampleNames = [
            "API Auditor", "Changelog Writer", "Cold Email", "Copy Editor", "CSS Polish",
            "DB Migrator", "Diff Summarizer", "Docs Linter", "Error Triage", "Incident Postmortem"
        ]
        for idx in 1...100 {
            let base = sampleNames[(idx - 1) % sampleNames.count]
            let slug = String(format: "%03d-%@", idx, base.lowercased().replacingOccurrences(of: " ", with: "-"))
            let dir = manyAgentsDir.appendingPathComponent(slug)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? "---\nname: \(base) \(idx)\ndescription: Focused workflow rules and output checks for \(base.lowercased()) tasks.\n---\n# \(base)\n"
                .write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }
        let manyStore = ShelfStore(userHome: manyHome.path)
        if let credData = try? JSONEncoder().encode(
            VaultCredentialsFile(
                baseUrl: VaultLocalState.defaultServiceBaseUrl,
                token: "sv_showcase_demo_token",
                handle: "acfranzen",
                namespace: "acfranzen"
            )
        ) {
            try? ZipArchiveWriter.writeDataAtomically(credData, to: manyStore.vaultCredentialsPath)
        }
        let manyModel = AppModel(store: manyStore)
        manyModel.vault.me = connectedVault.me
        manyModel.vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skills"
        )
        manyModel.vault.lastLinkedRepoVisibility = "private"
        manyModel.vault.lastLinkedRepoCreated = true
        await manyModel.refreshScan()

        await captureDirectSheetSnapshot(
            VaultGuidedSetupSheet(model: manyModel, onDismiss: {})
                .background(Color(nsColor: .windowBackgroundColor)),
            size: CGSize(width: 580, height: 520),
            appearance: .darkAqua,
            to: "\(outputDir)/vault-08-setup-100-skills.png"
        )

        // 9. In-Place Cloud Harness Connect Card (Grok Bot)
        await captureDirectSheetSnapshot(
            CloudHarnessConnectCard(vault: connectedModel.vault, harnessKey: "grok-bot", harnessLabel: "Grok Bot")
                .frame(width: 680),
            size: CGSize(width: 680, height: 118),
            appearance: .aqua,
            to: "\(outputDir)/vault-09-cloud-harness-card.png"
        )

        // 10. Cloud vs Local Visibility — Full Dark Window (Variant 5: Icon + Pill + Sidebar Locations + Toolbar Pill)
        let visHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vis-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: visHome) }
        let visAgents = visHome.appendingPathComponent(".agents/skills")
        let visClaude = visHome.appendingPathComponent(".claude/skills")
        let visCodex = visHome.appendingPathComponent(".codex/skills")
        let visCursorBuiltins = visHome.appendingPathComponent(".cursor/skills-cursor")
        try? fm.createDirectory(at: visAgents, withIntermediateDirectories: true)
        try? fm.createDirectory(at: visClaude, withIntermediateDirectories: true)
        try? fm.createDirectory(at: visCodex, withIntermediateDirectories: true)
        try? fm.createDirectory(at: visCursorBuiltins, withIntermediateDirectories: true)

        let autopilotDir = visCursorBuiltins.appendingPathComponent("autopilot")
        try? fm.createDirectory(at: autopilotDir, withIntermediateDirectories: true)
        try? "---\nname: Autopilot\ndescription: Keep a PR merge-ready by triaging comments, resolving clear conflicts, and fixing CI in a loop.\n---\n# Autopilot\n"
            .write(to: autopilotDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        func seedSkill(_ folder: String, name: String, desc: String, linkToHarnesses: Bool = true) -> URL {
            let dir = visAgents.appendingPathComponent(folder)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let body = "---\nname: \(name)\ndescription: \(desc)\n---\n# \(name)\n"
            try? body.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            if linkToHarnesses {
                try? fm.createSymbolicLink(atPath: visClaude.appendingPathComponent(folder).path, withDestinationPath: dir.path)
                try? fm.createSymbolicLink(atPath: visCodex.appendingPathComponent(folder).path, withDestinationPath: dir.path)
            }
            return dir
        }

        let dirBlog = seedSkill("acfranzen--blog-writer", name: "Blog Writer", desc: "Drafts Realie launch posts, product updates, and SEO explainers.")
        let dirRelease = seedSkill("acfranzen--release-notes", name: "Release Notes", desc: "Turns merged git commits into customer-ready changelogs.")
        let dirWeekly = seedSkill("acfranzen--weekly-digest", name: "Weekly Digest", desc: "Summarizes shipped PRs and metrics into a 5-bullet Friday note.")
        _ = seedSkill("anatomy", name: "Anatomy", desc: "Interactive isometric SVG technical diagrams with four-tone shading.")
        _ = seedSkill("cloudflare-workers", name: "Cloudflare Workers", desc: "Best practices for Hono, D1, R2, and production Workers.")
        _ = seedSkill("chrome-devtools", name: "Chrome DevTools", desc: "Inspect DOM, console, and network traces via MCP.", linkToHarnesses: false)
        _ = seedSkill("sqlite-debugger", name: "SQLite Debugger", desc: "Quick local schema checks and query plans for scratch projects.")
        _ = seedSkill("meeting-prep", name: "Meeting Prep", desc: "Drafts a 3-point brief before customer calls.")

        let (blogHash, _) = VaultClient.computeCanonicalContentHash(at: dirBlog.path)
        let (releaseHash, _) = VaultClient.computeCanonicalContentHash(at: dirRelease.path)
        let visStore = ShelfStore(userHome: visHome.path)
        if let credData = try? JSONEncoder().encode(
            VaultCredentialsFile(
                baseUrl: VaultLocalState.defaultServiceBaseUrl,
                token: "sv_vis_demo_token",
                handle: "acfranzen",
                namespace: "acfranzen"
            )
        ) {
            try? ZipArchiveWriter.writeDataAtomically(credData, to: visStore.vaultCredentialsPath)
        }

        // Seed provenance for skills.sh (Anatomy) and GitHub (Cloudflare Workers, Chrome DevTools)
        let verStore = SkillVersionStore(store: visStore)
        var verIdx = verStore.loadIndex()
        verIdx.skills["anatomy"] = SkillVersionHistory(
            slug: "anatomy",
            provenance: SkillProvenance(kind: .skillsSh, sourceRef: "vercel-labs/skills", skillPath: "skills/anatomy/SKILL.md", installedHash: "a1b2c3d", upstreamHash: "a1b2c3d")
        )
        verIdx.skills["cloudflare-workers"] = SkillVersionHistory(
            slug: "cloudflare-workers",
            provenance: SkillProvenance(kind: .github, sourceRef: "cloudflare/skills", skillPath: "skills/workers/SKILL.md", installedHash: "b2c3d4e", upstreamHash: "b2c3d4e")
        )
        verIdx.skills["chrome-devtools"] = SkillVersionHistory(
            slug: "chrome-devtools",
            provenance: SkillProvenance(kind: .github, sourceRef: "ChromeDevTools/mcp", skillPath: "skills/devtools/SKILL.md", installedHash: "c3d4e5f", upstreamHash: "c3d4e5f")
        )
        try? verStore.saveIndex(verIdx)

        let visLockJSON = """
        {
          "profile": "default",
          "profileId": "prof_vis",
          "lockRevision": 3,
          "updatedAt": "2026-12-02T18:00:00Z",
          "packs": [],
          "skills": [
            {
              "vaultId": "acfranzen/blog-writer",
              "namespace": "acfranzen",
              "slug": "blog-writer",
              "folderName": "acfranzen--blog-writer",
              "skillId": "sk_1",
              "versionId": "v_2",
              "versionNumber": 2,
              "label": "v2",
              "contentHash": "\(blogHash)",
              "fileCount": 1,
              "sizeBytes": 120,
              "downloadUrl": "https://skillvault.example.com/1"
            },
            {
              "vaultId": "acfranzen/release-notes",
              "namespace": "acfranzen",
              "slug": "release-notes",
              "folderName": "acfranzen--release-notes",
              "skillId": "sk_2",
              "versionId": "v_2",
              "versionNumber": 2,
              "label": "v2",
              "contentHash": "remote-newer-hash",
              "fileCount": 1,
              "sizeBytes": 120,
              "downloadUrl": "https://skillvault.example.com/2"
            },
            {
              "vaultId": "acfranzen/weekly-digest",
              "namespace": "acfranzen",
              "slug": "weekly-digest",
              "folderName": "acfranzen--weekly-digest",
              "skillId": "sk_3",
              "versionId": "v_1",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "older-base-hash",
              "fileCount": 1,
              "sizeBytes": 120,
              "downloadUrl": "https://skillvault.example.com/3"
            },
            {
              "origin": "external",
              "vaultId": "vercel-labs/skills/anatomy",
              "namespace": "vercel-labs",
              "slug": "anatomy",
              "folderName": "anatomy",
              "skillId": "ext_1",
              "versionId": "ev_1",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "ext-hash-1",
              "fileCount": 1,
              "sizeBytes": 120,
              "downloadUrl": "https://skillvault.example.com/ext1",
              "external": {
                "id": "ext_1",
                "sourceKind": "skills_sh",
                "upstreamHost": "github",
                "owner": "vercel-labs",
                "repo": "skills",
                "skillPath": "skills/anatomy",
                "trackMode": "auto",
                "commitSha": "a1b2c3d",
                "latestCommitSha": "a1b2c3d",
                "updateAvailable": false
              }
            }
          ]
        }
        """

        let visModel = AppModel(store: visStore)
        visModel.vault.me = connectedVault.me
        visModel.vault.profileLock = try? JSONDecoder().decode(VaultProfileLockResponse.self, from: Data(visLockJSON.utf8))
        visModel.vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skills",
            syncedSkills: [
                "acfranzen--blog-writer": VaultSyncedSkillState(
                    vaultId: "acfranzen/blog-writer",
                    folderName: "acfranzen--blog-writer",
                    versionNumber: 2,
                    label: "v2",
                    contentHash: blogHash
                ),
                "acfranzen--release-notes": VaultSyncedSkillState(
                    vaultId: "acfranzen/release-notes",
                    folderName: "acfranzen--release-notes",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: releaseHash
                ),
                "acfranzen--weekly-digest": VaultSyncedSkillState(
                    vaultId: "acfranzen/weekly-digest",
                    folderName: "acfranzen--weekly-digest",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: "older-base-hash"
                )
            ]
        )
        _ = dirWeekly
        visModel.sidebarSelection = .all
        visModel.browserLayoutMode = .cards
        await visModel.refreshScan()

        await captureDirectSheetSnapshot(
            HeroWindowShowcaseView(model: visModel),
            size: CGSize(width: 1440, height: 860),
            appearance: .darkAqua,
            to: "\(outputDir)/vault-10-cloud-visibility-cards.png"
        )
    }

    private static func captureUnifiedWindowSnapshot<V: View>(
        _ view: V,
        title: String,
        size: CGSize,
        appearance: NSAppearance.Name,
        to path: String
    ) async {
        let scheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light
        NSApp.appearance = NSAppearance(named: appearance)
        let hostingController = NSHostingController(rootView: view.environment(\.colorScheme, scheme))
        let window = NSWindow(contentViewController: hostingController)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = title
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: 80, y: 80))
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)

        hostingController.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(420))
        hostingController.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let contentView = hostingController.view
        if let themeFrame = window.contentView?.superview,
           let frameRep = themeFrame.bitmapImageRepForCachingDisplay(in: themeFrame.bounds),
           let contentRep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            themeFrame.cacheDisplay(in: themeFrame.bounds, to: frameRep)
            contentView.cacheDisplay(in: contentView.bounds, to: contentRep)

            let outImage = NSImage(size: themeFrame.bounds.size)
            outImage.lockFocus()
            let bgColor = (appearance == .darkAqua) ? NSColor(calibratedWhite: 0.12, alpha: 1.0) : NSColor(calibratedWhite: 0.96, alpha: 1.0)
            bgColor.setFill()
            NSBezierPath.fill(themeFrame.bounds)

            let contentRectInFrame = contentView.convert(contentView.bounds, to: themeFrame)
            contentRep.draw(in: contentRectInFrame)

            let toolbarHeight: CGFloat = 52
            let toolbarSrcRect = NSRect(x: 0, y: themeFrame.bounds.height - toolbarHeight, width: themeFrame.bounds.width, height: toolbarHeight)
            frameRep.draw(
                in: toolbarSrcRect,
                from: toolbarSrcRect,
                operation: .sourceOver,
                fraction: 1.0,
                respectFlipped: true,
                hints: nil
            )
            outImage.unlockFocus()

            if let tiff = outImage.tiffRepresentation,
               let outRep = NSBitmapImageRep(data: tiff),
               let png = outRep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }

        window.orderOut(nil)
        NSApp.appearance = nil
    }

    private static func captureDirectSheetSnapshot<V: View>(
        _ view: V,
        size: CGSize,
        appearance: NSAppearance.Name,
        to path: String
    ) async {
        let scheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)

        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(340))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }

        window.orderOut(nil)
        NSApp.appearance = nil
    }

    private static func captureFloatingPanelSnapshot<V: View>(
        _ view: V,
        panelSize: CGSize,
        cornerRadius: CGFloat = 18,
        appearance: NSAppearance.Name,
        to path: String
    ) async {
        let pad: CGFloat = 24
        let canvasSize = NSSize(width: panelSize.width + pad * 2, height: panelSize.height + pad * 2)
        let scheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light

        let composite = ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.08, green: 0.14, blue: 0.28), Color(red: 0.16, green: 0.11, blue: 0.26), Color(red: 0.06, green: 0.18, blue: 0.24)]
                    : [Color(red: 0.72, green: 0.85, blue: 0.98), Color(red: 0.86, green: 0.82, blue: 0.96), Color(red: 0.78, green: 0.91, blue: 0.94)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            view
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .environment(\.colorScheme, scheme)

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: canvasSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: composite)
        hosting.frame = NSRect(origin: .zero, size: canvasSize)
        window.contentView = hosting
        window.orderFrontRegardless()

        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }

        window.orderOut(nil)
        NSApp.appearance = nil
    }
}

/// Full-window showcase composition for crisp Retina screenshots (bypasses WindowServer CABackdropLayer limitations in CPU cacheDisplay).
private struct HeroWindowShowcaseView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack {
            Color(red: 0.11, green: 0.115, blue: 0.125)

            HStack(spacing: 0) {
                // Floating Liquid Glass Sidebar Column
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 0.99, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 12, height: 12)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                    LibraryWindowView(model: model).sidebarList
                        .scrollContentBackground(.hidden)
                }
                .frame(width: 244)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(white: 0.155))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        )
                )
                .padding(.vertical, 10)
                .padding(.leading, 10)

                // Main Unified Toolbar + 3-Column Cards Grid
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.navigationHeadline.title)
                                .font(.system(size: 15, weight: .semibold))
                            Text(model.navigationHeadline.subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        // View Mode Segmented Pill
                        HStack(spacing: 2) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                            Image(systemName: "list.bullet")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                            Image(systemName: "tablecells")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))

                        // Options & Add
                        toolbarPill {
                            HStack(spacing: 10) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Image(systemName: "plus")
                            }
                            .font(.system(size: 13.5))
                        }

                        toolbarPill {
                            VaultToolbarStatusButton(model: model, isPresented: .constant(false))
                                .buttonStyle(.plain)
                        }

                        // Search icon
                        toolbarPill {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13))
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                    .padding(.bottom, 8)

                    LibraryWindowView(model: model).cardsGalleryColumn
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 1440, height: 860)
    }

    private func toolbarPill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75))
    }
}
