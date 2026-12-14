import AppKit
import Foundation
import SkillShelfCore
import SwiftUI
import Testing
@testable import SkillShelfApp

@MainActor
@Suite("UI State Smoke Tests (All Surfaces & SkillVault States)", .serialized)
struct UIStateSmokeTests {

    // MARK: - Offscreen SwiftUI Render Verification Helper

    private func assertRenders<V: View>(
        _ view: V,
        size: CGSize,
        appearance: NSAppearance.Name = .aqua,
        label: String
    ) async {
        await Task.yield()
        let scheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000), size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds)
        #expect(bitmap != nil, "Failed to allocate bitmap for \(label)")
        if let bitmap {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            let png = bitmap.representation(using: .png, properties: [:])
            #expect(bitmap.pixelsWide > 0 && bitmap.pixelsHigh > 0, "Zero-size render for \(label)")
            #expect((png?.count ?? 0) > 200, "Empty PNG output for \(label)")
        }

        window.orderOut(nil)
        await Task.yield()
    }

    // MARK: - Rich Fixture Builder

    private struct SmokeFixture {
        let tempHome: URL
        let store: ShelfStore
        let signedOutModel: AppModel
        let connectedModel: AppModel
        let emptyModel: AppModel
        let syncedSkill: Skill
        let draftSkill: Skill
        let updateSkill: Skill
        let legacySkill: Skill
        let driftedSkill: Skill
        let invalidSkill: Skill
    }

    private func makeFixture() async throws -> SmokeFixture {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-ui-smoke-\(UUID().uuidString)")
        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let claudeDir = tempHome.appendingPathComponent(".claude/skills")
        try fm.createDirectory(at: agentsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)

        func writeSkill(in root: URL, folder: String, content: String) throws -> URL {
            let dir = root.appendingPathComponent(folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try content.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            return dir
        }

        // 1. Vault synced clean skill
        let syncedDir = try writeSkill(
            in: agentsDir,
            folder: "realie--blog-writer",
            content: """
            ---
            name: Blog Writer
            description: Drafts launch posts and product updates.
            metadata:
              version: "v2"
              vault_id: "realie/blog-writer"
            ---
            # Blog Writer
            Keep intros sharp and concrete.
            """
        )
        let (syncedHash, _) = VaultClient.computeCanonicalContentHash(at: syncedDir.path)

        // 2. Vault local draft skill (edited on disk after v1)
        let draftDir = try writeSkill(
            in: agentsDir,
            folder: "acfranzen--release-notes",
            content: """
            ---
            name: Release Notes
            description: Generates macOS release notes from git history.
            metadata:
              version: "v1"
              vault_id: "acfranzen/release-notes"
            ---
            # Release Notes (Local Draft Edit)
            Added new changelog rules.
            """
        )

        // 3. Vault remote update available skill (local v1, remote lock has v2)
        let updateDir = try writeSkill(
            in: agentsDir,
            folder: "realie--sales-deck",
            content: """
            ---
            name: Sales Deck
            description: Builds structured outbound decks.
            metadata:
              version: "v1"
              vault_id: "realie/sales-deck"
            ---
            # Sales Deck v1
            """
        )
        let (updateLocalHash, _) = VaultClient.computeCanonicalContentHash(at: updateDir.path)

        // 4. Legacy un-namespaced authored skill
        _ = try writeSkill(
            in: agentsDir,
            folder: "weekly-digest",
            content: """
            ---
            name: Weekly Digest
            description: Summarizes shipped changes for stakeholders.
            ---
            # Weekly Digest
            """
        )

        // 5. Tracked external GitHub skill
        _ = try writeSkill(
            in: agentsDir,
            folder: "anatomy",
            content: """
            ---
            name: Anatomy
            description: Isometric technical SVG diagrams.
            ---
            # Anatomy
            """
        )

        // 6. Drifted multi-copy skill (shared vault vs diverged Claude copy)
        _ = try writeSkill(
            in: agentsDir,
            folder: "drifted-skill",
            content: "---\nname: Drifted Skill\ndescription: Shared vault version.\n---\n# Version A\n"
        )
        _ = try writeSkill(
            in: claudeDir,
            folder: "drifted-skill",
            content: "---\nname: Drifted Skill\ndescription: Diverged Claude copy.\n---\n# Version B (Modified)\n"
        )

        // 7. Broken symlink in Claude skills
        try? fm.createSymbolicLink(
            atPath: claudeDir.appendingPathComponent("broken-link").path,
            withDestinationPath: agentsDir.appendingPathComponent("does-not-exist").path
        )

        // 8. Invalid skill (empty SKILL.md without frontmatter)
        _ = try writeSkill(
            in: agentsDir,
            folder: "invalid-skill",
            content: ""
        )

        let store = ShelfStore(userHome: tempHome.path)

        // Empty model (zero skills)
        let emptyHome = tempHome.appendingPathComponent("empty-home")
        try fm.createDirectory(at: emptyHome, withIntermediateDirectories: true)
        let emptyStore = ShelfStore(userHome: emptyHome.path)
        let emptyModel = AppModel(store: emptyStore)
        await emptyModel.refreshScan()

        // Signed-out model
        let signedOutModel = AppModel(store: store)
        signedOutModel.vault.localState = VaultLocalState(baseUrl: VaultLocalState.defaultServiceBaseUrl)
        signedOutModel.vault.setupBannerDismissed = false
        await signedOutModel.refreshScan()

        // Connected SkillVault model
        let memTokens = InMemoryVaultTokenStore(initialToken: "sv_ui_smoke_token")
        let connectedModel = AppModel(store: store)
        let connectedClient = VaultClient(store: store, tokenStore: memTokens)
        let connectedVault = VaultAppState(store: store, client: connectedClient)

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
          "token": { "id": "01JTOK", "name": "SkillShelf.app", "prefix": "sv_ui_smo", "scopes": ["*"] }
        }
        """
        connectedVault.me = try JSONDecoder().decode(VaultMeResponse.self, from: Data(meJson.utf8))

        let extEntryJson = """
        {
          "origin": "external",
          "vaultId": "vercel-labs/skills/anatomy",
          "namespace": "vercel-labs",
          "slug": "anatomy",
          "folderName": "anatomy",
          "skillId": "ext_1",
          "versionId": "ver_1",
          "versionNumber": 1,
          "label": "v1",
          "contentHash": "ext-hash-1",
          "fileCount": 1,
          "sizeBytes": 40,
          "downloadUrl": "https://vault.skillemetry.ai/v1/external/ext_1",
          "external": {
            "id": "ext_1",
            "sourceKind": "skills_sh",
            "upstreamHost": "github",
            "owner": "vercel-labs",
            "repo": "skills",
            "skillPath": "skills/anatomy",
            "trackMode": "auto",
            "commitSha": "abc1234",
            "latestCommitSha": "def5678",
            "updateAvailable": true
          }
        }
        """
        let extEntry = try JSONDecoder().decode(VaultLockSkillEntry.self, from: Data(extEntryJson.utf8))

        let lockJson = """
        {
          "profile": "default",
          "profileId": "01JPROF",
          "lockRevision": 6,
          "updatedAt": "2026-12-02T18:00:00.000Z",
          "packs": [
            {
              "packId": "01JPACK1",
              "vaultId": "realie/marketing",
              "pinnedReleaseId": "01JREL1",
              "pinnedRelease": "v1",
              "pinnedReleaseNumber": 1,
              "trackChannel": "default",
              "latestRelease": "v2",
              "latestReleaseNumber": 2,
              "updateAvailable": true,
              "subscribedAt": "2026-12-01T17:00:00.000Z"
            },
            {
              "packId": "01JPACK2",
              "vaultId": "acfranzen/core",
              "pinnedReleaseId": "01JREL2",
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
              "versionId": "01JVER2",
              "versionNumber": 2,
              "label": "v2",
              "contentHash": "\(syncedHash)",
              "gitCommitSha": "\(String(repeating: "a", count: 40))",
              "fileCount": 1,
              "sizeBytes": 160,
              "sourcePack": "realie/marketing",
              "downloadUrl": "https://vault.skillemetry.ai/v1/skills/realie/blog-writer/versions/v2/archive"
            },
            {
              "vaultId": "acfranzen/release-notes",
              "namespace": "acfranzen",
              "slug": "release-notes",
              "folderName": "acfranzen--release-notes",
              "skillId": "01JSK2",
              "versionId": "01JVER1",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "\(String(repeating: "1", count: 64))",
              "gitCommitSha": "\(String(repeating: "b", count: 40))",
              "fileCount": 1,
              "sizeBytes": 120,
              "sourcePack": "acfranzen/core",
              "downloadUrl": "https://vault.skillemetry.ai/v1/skills/acfranzen/release-notes/versions/v1/archive"
            },
            {
              "vaultId": "realie/sales-deck",
              "namespace": "realie",
              "slug": "sales-deck",
              "folderName": "realie--sales-deck",
              "skillId": "01JSK3",
              "versionId": "01JVER2B",
              "versionNumber": 2,
              "label": "v2",
              "contentHash": "\(String(repeating: "9", count: 64))",
              "gitCommitSha": "\(String(repeating: "c", count: 40))",
              "fileCount": 1,
              "sizeBytes": 140,
              "sourcePack": "realie/marketing",
              "downloadUrl": "https://vault.skillemetry.ai/v1/skills/realie/sales-deck/versions/v2/archive"
            }
          ]
        }
        """
        var decodedLock = try JSONDecoder().decode(VaultProfileLockResponse.self, from: Data(lockJson.utf8))
        decodedLock.skills.append(extEntry)

        connectedModel.vault.me = connectedVault.me
        connectedModel.vault.profileLock = decodedLock
        connectedModel.vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            activeProfile: "default",
            lockRevision: 6,
            repoLinked: true,
            githubRepo: "acfranzen/skillvault",
            subscribedPacks: [
                VaultSubscribedPackState(vaultId: "realie/marketing", pinnedRelease: "v1", latestRelease: "v2", updateAvailable: true),
                VaultSubscribedPackState(vaultId: "acfranzen/core", pinnedRelease: "v1", latestRelease: "v1", updateAvailable: false)
            ],
            syncedSkills: [
                "realie--blog-writer": VaultSyncedSkillState(
                    vaultId: "realie/blog-writer",
                    folderName: "realie--blog-writer",
                    versionNumber: 2,
                    label: "v2",
                    contentHash: syncedHash,
                    sourcePack: "realie/marketing"
                ),
                "acfranzen--release-notes": VaultSyncedSkillState(
                    vaultId: "acfranzen/release-notes",
                    folderName: "acfranzen--release-notes",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: String(repeating: "1", count: 64),
                    sourcePack: "acfranzen/core"
                ),
                "realie--sales-deck": VaultSyncedSkillState(
                    vaultId: "realie/sales-deck",
                    folderName: "realie--sales-deck",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: updateLocalHash,
                    sourcePack: "realie/marketing"
                )
            ],
            externalSkills: [extEntry]
        )

        // Seed credentials file so connectedModel.vault.isSignedIn is true
        let credData = try JSONEncoder().encode(
            VaultCredentialsFile(
                baseUrl: VaultLocalState.defaultServiceBaseUrl,
                token: "sv_ui_smoke_token",
                handle: "acfranzen",
                namespace: "acfranzen"
            )
        )
        try ZipArchiveWriter.writeDataAtomically(credData, to: store.vaultCredentialsPath)
        try connectedModel.vault.client.saveLocalState(connectedModel.vault.localState)

        // Add one saved Skill Set for set filtering + editing modal
        var shelfState = store.loadState()
        shelfState.skillSets = [
            SkillSet(
                id: "core-set",
                name: "Core",
                skillSlugs: ["realie--blog-writer", "weekly-digest"],
                targetHarnesses: ["claude", "grok-bot"],
                updatedAt: PathUtils.isoTimestamp()
            )
        ]
        try store.saveState(shelfState)

        await connectedModel.refreshScan()

        let skills = connectedModel.scanResult.skills
        let syncedSkill = try #require(skills.first(where: { $0.slug == "realie--blog-writer" }))
        let draftSkill = try #require(skills.first(where: { $0.slug == "acfranzen--release-notes" }))
        let updateSkill = try #require(skills.first(where: { $0.slug == "realie--sales-deck" }))
        let legacySkill = try #require(skills.first(where: { $0.slug == "weekly-digest" }))
        let driftedSkill = try #require(skills.first(where: { $0.slug == "drifted-skill" }))
        let invalidSkill = try #require(skills.first(where: { $0.slug == "invalid-skill" }))

        _ = draftDir // suppress unused warning

        return SmokeFixture(
            tempHome: tempHome,
            store: store,
            signedOutModel: signedOutModel,
            connectedModel: connectedModel,
            emptyModel: emptyModel,
            syncedSkill: syncedSkill,
            draftSkill: draftSkill,
            updateSkill: updateSkill,
            legacySkill: legacySkill,
            driftedSkill: driftedSkill,
            invalidSkill: invalidSkill
        )
    }

    // MARK: - 1. Default Production URL Contract

    @Test("Default SkillVault URL points to the live SkillVault Worker endpoint")
    func defaultVaultProductionURL() {
        #expect(VaultLocalState.defaultServiceBaseUrl == "https://skillvault.tiny-field-6a0f.workers.dev")
        #expect(VaultLocalState().baseUrl == "https://skillvault.tiny-field-6a0f.workers.dev")
        #expect(VaultLocalState.defaultServiceBaseUrl.hasPrefix("https://"))
    }

    // MARK: - 2. Main Library Window & All Sidebar Selections

    @Test("Renders Library window across empty, cards, list, cloud, packs, triage, discover, and cloud harness states")
    func libraryAndSidebarAllStates() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        // Empty state
        fx.emptyModel.sidebarSelection = .all
        fx.emptyModel.browserLayoutMode = .cards
        await assertRenders(LibraryWindowView(model: fx.emptyModel), size: CGSize(width: 1100, height: 700), label: "Library empty state")

        // Signed-out banner visible vs dismissed
        fx.signedOutModel.sidebarSelection = .all
        fx.signedOutModel.browserLayoutMode = .cards
        await assertRenders(LibraryWindowView(model: fx.signedOutModel), size: CGSize(width: 1100, height: 700), appearance: .darkAqua, label: "Library signed-out banner dark")

        fx.signedOutModel.vault.setupBannerDismissed = true
        await assertRenders(LibraryWindowView(model: fx.signedOutModel), size: CGSize(width: 1100, height: 700), appearance: .aqua, label: "Library signed-out banner dismissed light")

        // Connected: Cards (Light & Dark), List, SkillVault Cloud, Packs, Triage, Discover, Sets, Local & Cloud Harnesses
        let selections: [(SidebarSelection, BrowserLayoutMode, String)] = [
            (.all, .cards, "Library all cards"),
            (.all, .list, "Library all list"),
            (.vaultCloud, .cards, "Sidebar SkillVault cloud"),
            (.vaultPack("realie/marketing"), .cards, "Sidebar pack with update"),
            (.vaultPack("acfranzen/core"), .list, "Sidebar pack up-to-date"),
            (.attention, .list, "Sidebar flagged triage"),
            (.discover, .cards, "Sidebar discover catalog"),
            (.set("core-set"), .cards, "Sidebar skill set"),
            (.app("claude"), .cards, "Sidebar local harness claude"),
            (.app("grok-bot"), .cards, "Sidebar cloud harness grok-bot"),
            (.app("dot"), .cards, "Sidebar cloud harness dot"),
            (.store("shared"), .cards, "Sidebar shared store")
        ]

        for (selection, layout, name) in selections {
            fx.connectedModel.sidebarSelection = selection
            fx.connectedModel.browserLayoutMode = layout
            await assertRenders(LibraryWindowView(model: fx.connectedModel), size: CGSize(width: 1100, height: 700), label: name)
        }

        // Verify sidebar filtering logic returns exact expected sets
        fx.connectedModel.sidebarSelection = .vaultPack("realie/marketing")
        let marketingSlugs = Set(fx.connectedModel.flatCollapsedSkills.map(\.skill.slug))
        #expect(marketingSlugs.contains("realie--blog-writer"))
        #expect(marketingSlugs.contains("realie--sales-deck"))

        fx.connectedModel.sidebarSelection = .vaultCloud
        let cloudSlugs = Set(fx.connectedModel.flatCollapsedSkills.map(\.skill.slug))
        #expect(cloudSlugs.contains("realie--blog-writer"))
        #expect(cloudSlugs.contains("anatomy"))
        #expect(!cloudSlugs.contains("weekly-digest"))

        // Standalone Sidebar + Banners + Cloud Harness Cards (signed-out & signed-in)
        await assertRenders(LibrarySidebarView(model: fx.connectedModel), size: CGSize(width: 260, height: 640), label: "Sidebar connected")
        await assertRenders(VaultSetupBanner(vault: fx.signedOutModel.vault), size: CGSize(width: 720, height: 72), label: "Vault setup banner")
        await assertRenders(CloudHarnessConnectCard(vault: fx.signedOutModel.vault, harnessKey: "grok-bot", harnessLabel: "Grok Bot"), size: CGSize(width: 680, height: 120), label: "Cloud harness card signed-out")
        await assertRenders(CloudHarnessConnectCard(vault: fx.connectedModel.vault, harnessKey: "dot", harnessLabel: "Dot"), size: CGSize(width: 680, height: 120), label: "Cloud harness card signed-in")
    }

    // MARK: - 3. SkillVault Toolbar Popover & Sync State Accounting

    @Test("Renders Vault toolbar button and cloud popover across signed-out and all 4 synced/pending row states")
    func vaultToolbarAndPopoverStates() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        // Summary math check: synced=4 (3 vault + 1 external), pending=3 (1 pullRemote + 1 pushDraft + 1 updateExternal)
        let summary = VaultCloudPopoverView.computeSummary(model: fx.connectedModel)
        #expect(summary.synced == 4)
        #expect(summary.pending == 3)

        // Toolbar button: signed-out, signed-in, and busy
        await assertRenders(VaultToolbarStatusButton(model: fx.signedOutModel, isPresented: .constant(false)), size: CGSize(width: 140, height: 32), label: "Toolbar button signed-out")
        await assertRenders(VaultToolbarStatusButton(model: fx.connectedModel, isPresented: .constant(false)), size: CGSize(width: 180, height: 32), label: "Toolbar button signed-in pending")

        fx.connectedModel.vault.isBusy = true
        await assertRenders(VaultToolbarStatusButton(model: fx.connectedModel, isPresented: .constant(false)), size: CGSize(width: 180, height: 32), label: "Toolbar button busy")
        fx.connectedModel.vault.isBusy = false

        // Popover: signed-out and signed-in (Light & Dark)
        await assertRenders(VaultCloudPopoverView(model: fx.signedOutModel, onDismiss: {}), size: CGSize(width: 320, height: 180), label: "Cloud popover signed-out")
        await assertRenders(VaultCloudPopoverView(model: fx.connectedModel, onDismiss: {}), size: CGSize(width: 380, height: 480), appearance: .aqua, label: "Cloud popover signed-in light")
        await assertRenders(VaultCloudPopoverView(model: fx.connectedModel, onDismiss: {}), size: CGSize(width: 380, height: 480), appearance: .darkAqua, label: "Cloud popover signed-in dark")
    }

    // MARK: - 4. SkillVault Guided Setup Sheet (Steps 1, 2, 3)

    @Test("Renders SkillVault Guided Setup wizard across sign-in, repo picker, and sync steps")
    func vaultGuidedSetupAllSteps() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        // Step 1: Signed out + error banner
        fx.signedOutModel.vault.lastError = "GitHub authorization cancelled."
        await assertRenders(VaultGuidedSetupSheet(model: fx.signedOutModel, onDismiss: {}), size: CGSize(width: 490, height: 290), appearance: .darkAqua, label: "Setup step 1 sign-in with error")
        fx.signedOutModel.vault.lastError = nil

        // Step 2: Signed in, repo not linked, with repo candidates
        let step2Model = AppModel(store: fx.store)
        step2Model.vault.me = fx.connectedModel.vault.me
        step2Model.vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: false
        )
        step2Model.vault.gitHubRepos = [
            VaultGitHubRepoCandidate(
                owner: "acfranzen",
                repo: "skills",
                fullName: "acfranzen/skills",
                defaultBranch: "main",
                visibility: "public",
                description: "Agent skills repo",
                htmlUrl: "https://github.com/acfranzen/skills",
                updatedAt: "2026-12-01T18:00:00Z",
                suggestedSkillsRepo: true
            )
        ]
        await assertRenders(VaultGuidedSetupSheet(model: step2Model, onDismiss: {}), size: CGSize(width: 600, height: 350), appearance: .darkAqua, label: "Setup step 2 repo picker")

        // Step 3: Repo linked, imported downloads + authored uploads
        fx.connectedModel.vault.lastLinkedRepoVisibility = "private"
        fx.connectedModel.vault.lastLinkedRepoCreated = false
        fx.connectedModel.vault.lastImportedSkills = [
            VaultImportedSkillBrief(slug: "blog-writer", vaultId: "acfranzen/blog-writer", version: "v1", status: "imported")
        ]
        fx.connectedModel.vault.lastImportedSkillCount = 1
        await assertRenders(VaultGuidedSetupSheet(model: fx.connectedModel, onDismiss: {}), size: CGSize(width: 580, height: 420), appearance: .darkAqua, label: "Setup step 3 sync skills")
    }

    // MARK: - 5. Skill Inspector (All Cloud, Drift, & Invalid States)

    @Test("Renders Skill Inspector across synced, draft, update-available, unsynced, drifted, and invalid skills")
    func skillInspectorAllStates() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        let cases: [(Skill, String)] = [
            (fx.syncedSkill, "Inspector vault synced"),
            (fx.draftSkill, "Inspector vault local draft"),
            (fx.updateSkill, "Inspector vault remote update"),
            (fx.legacySkill, "Inspector legacy unsynced"),
            (fx.driftedSkill, "Inspector drifted multi-copy"),
            (fx.invalidSkill, "Inspector invalid skill")
        ]

        for (skill, name) in cases {
            await assertRenders(SkillDetailPane(model: fx.connectedModel, skill: skill, onClose: {}), size: CGSize(width: 1120, height: 740), label: name)
        }
    }

    // MARK: - 6. SkillVault Sheets (Add Pack & 3-Way Conflict Resolution)

    @Test("Renders Add Pack sheet (empty, pre-filled invite, error) and 3-way Version Conflict sheet")
    func vaultSheetsAllStates() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        await assertRenders(AddVaultPackSheet(vault: fx.connectedModel.vault, onDismiss: {}), size: CGSize(width: 440, height: 240), label: "Add pack sheet empty")

        fx.connectedModel.vault.pendingPackInviteInput = "svi_team_invite_123"
        fx.connectedModel.vault.lastError = "Pack not found"
        await assertRenders(AddVaultPackSheet(vault: fx.connectedModel.vault, onDismiss: {}), size: CGSize(width: 440, height: 260), label: "Add pack sheet invite + error")
        fx.connectedModel.vault.pendingPackInviteInput = ""
        fx.connectedModel.vault.lastError = nil

        let conflict = VaultPublishConflictState(
            skill: fx.draftSkill,
            namespace: "acfranzen",
            slug: "release-notes",
            note: "Updated checklist",
            info: VaultConflictInfo(
                latestVersion: "v2",
                latestVersionNumber: 2,
                latestContentHash: String(repeating: "f", count: 64)
            ),
            message: "Latest version is v2"
        )
        await assertRenders(VaultConflictResolutionSheet(vault: fx.connectedModel.vault, conflict: conflict), size: CGSize(width: 430, height: 290), label: "3-way conflict sheet")
    }

    // MARK: - 7. Settings Window (All 4 Tabs + Vault Signed-Out / Unlinked / Connected)

    @Test("Renders Settings window across General, Sync, SkillVault (all states), and Alerts tabs")
    func settingsAllTabsAndVaultStates() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        for tab in SettingsWindowView.SettingsTab.allCases {
            await assertRenders(
                SettingsWindowView(model: fx.connectedModel, initialTab: tab, onOpenLibrary: {}, onOpenFlaggedTriage: {}),
                size: CGSize(width: 480, height: 440),
                label: "Settings tab \(tab.rawValue) connected"
            )
        }

        // SkillVault Settings: signed-out + notice/error
        fx.signedOutModel.vault.lastError = "Unable to reach vault.skillemetry.ai"
        await assertRenders(
            SettingsWindowView(model: fx.signedOutModel, initialTab: .vault, onOpenLibrary: {}, onOpenFlaggedTriage: {}),
            size: CGSize(width: 480, height: 420),
            appearance: .darkAqua,
            label: "Settings vault signed-out with error"
        )

        // SkillVault Settings: signed-in with unlinked repo + notice
        fx.connectedModel.vault.localState.repoLinked = false
        fx.connectedModel.vault.localState.githubRepo = nil
        fx.connectedModel.vault.lastNotice = "Signed in as acfranzen"
        await assertRenders(
            SettingsWindowView(model: fx.connectedModel, initialTab: .vault, onOpenLibrary: {}, onOpenFlaggedTriage: {}),
            size: CGSize(width: 480, height: 460),
            label: "Settings vault signed-in unlinked repo"
        )
    }

    // MARK: - 8. Menu Bar Popover, Command Palette & Quick Launcher

    @Test("Renders Menu Bar popover (compact, quick look, command palette, empty search) and Quick Launcher")
    func menuBarAndLauncherStates() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        // Compact light & dark
        fx.connectedModel.menuQuickLookSkillId = nil
        await assertRenders(
            MenuBarPopoverView(model: fx.connectedModel, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {}),
            size: DesktopShellCoordinator.compactMenuSize,
            appearance: .aqua,
            label: "MenuBar compact light"
        )
        await assertRenders(
            MenuBarPopoverView(model: fx.connectedModel, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {}),
            size: DesktopShellCoordinator.compactMenuSize,
            appearance: .darkAqua,
            label: "MenuBar compact dark"
        )

        // Expanded Quick Look
        fx.connectedModel.menuQuickLookSkillId = fx.syncedSkill.id
        await assertRenders(
            MenuBarPopoverView(model: fx.connectedModel, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {}),
            size: DesktopShellCoordinator.expandedMenuSize,
            appearance: .darkAqua,
            label: "MenuBar expanded quick look"
        )
        fx.connectedModel.menuQuickLookSkillId = nil

        // Command Palette mode
        await assertRenders(
            MenuBarPopoverView(model: fx.connectedModel, presentation: .commandPalette, onClosePopover: {}, onOpenLibrary: {}),
            size: DesktopShellCoordinator.compactMenuSize,
            appearance: .darkAqua,
            label: "Command Palette ⌘K"
        )

        // Zero-match search
        fx.connectedModel.menuSearchText = "zzzz-no-such-skill"
        await assertRenders(
            MenuBarPopoverView(model: fx.connectedModel, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {}),
            size: DesktopShellCoordinator.compactMenuSize,
            label: "MenuBar zero-match search"
        )
        fx.connectedModel.menuSearchText = ""

        // Spotlight Quick Launcher (populated & empty library)
        await assertRenders(
            QuickLauncherView(model: fx.connectedModel, onDismiss: {}, onInspectInLibrary: { _ in }),
            size: CGSize(width: 660, height: 440),
            appearance: .darkAqua,
            label: "Spotlight Quick Launcher populated"
        )
        await assertRenders(
            QuickLauncherView(model: fx.emptyModel, onDismiss: {}, onInspectInLibrary: { _ in }),
            size: CGSize(width: 660, height: 440),
            appearance: .darkAqua,
            label: "Spotlight Quick Launcher empty"
        )
    }

    // MARK: - 9. Modals, Diff Inspector & Notch Toasts

    @Test("Renders Harness, Skill Set, Watch Folders, Disable Confirmation, Diff Inspector, and Notch Toast views")
    func modalsDiffsAndToasts() async throws {
        let fx = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.tempHome) }

        await assertRenders(AddHarnessModalSheet(model: fx.connectedModel), size: CGSize(width: 520, height: 500), label: "Add Harness sheet")
        await assertRenders(SkillSetModalSheet(model: fx.connectedModel, existing: nil, initialSlugs: ["weekly-digest"]), size: CGSize(width: 580, height: 620), label: "New Skill Set sheet")
        await assertRenders(SkillSetModalSheet(model: fx.connectedModel, existing: fx.connectedModel.state.skillSets?.first, initialSlugs: []), size: CGSize(width: 580, height: 620), label: "Edit Skill Set sheet")
        await assertRenders(WatchFoldersSheet(model: fx.connectedModel), size: CGSize(width: 500, height: 400), label: "Watch Folders sheet")

        let confirmation = PendingConfirmation(
            kind: .deleteSkill(skill: fx.legacySkill),
            title: "Delete Weekly Digest?",
            headerBadge: "1 folder",
            description: "Moves the shared skill folder to Trash.",
            confirmButtonTitle: "Delete Skill",
            isDestructiveDelete: true,
            operations: [
                ConfirmationOperationRow(label: "Shared Vault", badge: "Move to Trash", path: fx.legacySkill.realPath)
            ]
        )
        await assertRenders(
            DisableConfirmationSheet(confirmation: confirmation, onConfirm: {}, onCancel: {}),
            size: CGSize(width: 480, height: 340),
            label: "Destructive confirmation sheet"
        )

        if let driftIssue = fx.connectedModel.issues.first(where: { $0.type == .drift && $0.locations.count >= 2 }) {
            await fx.connectedModel.showDiff(for: driftIssue)?.value
            if let ctx = fx.connectedModel.activeDiffContext {
                await assertRenders(
                    SkillDiffInspectorSheet(context: ctx, onClose: {}),
                    size: CGSize(width: 960, height: 600),
                    appearance: .darkAqua,
                    label: "Diff inspector sheet"
                )
            }
            fx.connectedModel.activeDiffContext = nil
        }

        // Notch toasts: success, warning, loading
        let toastVM = NotchToastViewModel()
        toastVM.isPresented = true
        toastVM.payload = NotchToastPayload(title: "Synced 4 skills", subtitle: "vault.skillemetry.ai", symbol: "checkmark.circle.fill")
        await assertRenders(NotchToastView(viewModel: toastVM), size: CGSize(width: 340, height: 96), appearance: .darkAqua, label: "Notch toast success")

        toastVM.payload = NotchToastPayload(title: "Sync conflict", subtitle: "Resolve version conflict", symbol: "exclamationmark.triangle.fill", isWarning: true)
        await assertRenders(NotchToastView(viewModel: toastVM), size: CGSize(width: 340, height: 96), appearance: .darkAqua, label: "Notch toast warning")

        toastVM.payload = NotchToastPayload(title: "Publishing v3…", subtitle: "realie/blog-writer", symbol: "arrow.triangle.2.circlepath", isLoading: true, progress: 0.6)
        await assertRenders(NotchToastView(viewModel: toastVM), size: CGSize(width: 340, height: 96), appearance: .darkAqua, label: "Notch toast progress")

        toastVM.payload = NotchToastPayload(title: "Installing brag…", subtitle: "Running skills CLI…", symbol: "arrow.down.circle.fill", isLoading: true, progress: nil)
        await assertRenders(NotchToastView(viewModel: toastVM), size: CGSize(width: 340, height: 96), appearance: .darkAqua, label: "Notch toast indeterminate")
    }
}
